import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'main_app_scaffold.dart' show MainAppScaffold;
import 'member_home_screen.dart' show UnavailabilityTab;
import '../models/appointment_model.dart';
import '../models/team_member_model.dart';
import '../models/salon_model.dart';
import '../providers/owner_providers.dart';
import '../providers/team_providers.dart';
import '../services/app_localizations.dart';
import 'package:image_picker/image_picker.dart';
import 'package:firebase_storage/firebase_storage.dart';
import '../services/database_service.dart';
import '../services/plan_config.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import 'owner_subscription_screen.dart';
import '../utils/media_compressor.dart';
import '../utils/timezone_helper.dart';
import '../widgets/country_phone_field.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import '../widgets/employee_code_widget.dart';
import '../widgets/member_avatar.dart';
import '../widgets/team_member_detail_sheet.dart';

// Agenda palette — kept in sync with `_memberColors` in owner_agenda_screen.dart.
// All light pastels for readability.
const _agendaPalette = [
  Color(0xFFFDE68A), // amber
  Color(0xFFA7F3D0), // emerald
  Color(0xFFBFDBFE), // blue
  Color(0xFFD9F99D), // lime
  Color(0xFFC4B5FD), // violet
  Color(0xFFFED7AA), // orange
  Color(0xFF99F6E4), // teal
  Color(0xFFFECDD3), // rose
  Color(0xFFFBCFE8), // pink
  Color(0xFFBAE6FD), // sky
  Color(0xFFC7D2FE), // indigo
  Color(0xFFF5D0FE), // fuchsia
  Color(0xFFE2E8F0), // slate
];

/// Lays [children] out in [cols] columns (rows of equal-width cells).
Widget _grid(List<Widget> children, int cols, {double gap = 14}) {
  if (cols <= 1) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final c in children)
          Padding(
            padding: EdgeInsets.only(bottom: gap),
            child: c,
          ),
      ],
    );
  }
  final rows = <Widget>[];
  for (var i = 0; i < children.length; i += cols) {
    rows.add(
      Padding(
        padding: EdgeInsets.only(bottom: gap),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var j = 0; j < cols; j++) ...[
              if (j > 0) SizedBox(width: gap),
              Expanded(
                child: i + j < children.length
                    ? children[i + j]
                    : const SizedBox(),
              ),
            ],
          ],
        ),
      ),
    );
  }
  return Column(children: rows);
}

/// Blocking spinner shown while a Firestore read/write is in flight.
void _showBlockingSpinner(BuildContext context) {
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        const Center(child: CircularProgressIndicator(color: AppColors.green)),
  );
}

/// Centered dialog shell matching `showConfirm` (icon disc + title + body +
/// stacked actions), for the delete flows that need custom content.
Widget _toneDialog({
  required IconData icon,
  required Color tone,
  required Color toneBg,
  required String title,
  required Widget body,
  required List<Widget> actions,
}) {
  return Dialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(color: toneBg, shape: BoxShape.circle),
              child: Icon(icon, color: tone),
            ),
            const SizedBox(height: 12),
            Text(title, textAlign: TextAlign.center, style: AppText.title(21)),
            const SizedBox(height: 8),
            body,
            const SizedBox(height: 18),
            for (var i = 0; i < actions.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              actions[i],
            ],
          ],
        ),
      ),
    ),
  );
}

class OwnerTeamScreen extends ConsumerStatefulWidget {
  const OwnerTeamScreen({super.key, this.initialShowByService = false});

  final bool initialShowByService;

  @override
  ConsumerState<OwnerTeamScreen> createState() => _OwnerTeamScreenState();
}

class _OwnerTeamScreenState extends ConsumerState<OwnerTeamScreen> {
  late bool _showByService = widget.initialShowByService;
  final _scrollController = ScrollController();

  /// Large-screen layout: member whose fiche is open in the side panel.
  String? _selectedMemberId;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tablet = isTablet(context);
    final wide = isWideLayout(context);
    final teamAsync = ref.watch(ownerTeamProvider);
    final salonAsync = ref.watch(ownerSalonProvider);
    final activeMember = ref.watch(activeTeamMemberProvider);
    final isGerant = activeMember?.role == 'gerant';
    // Embedded in the tablet sidebar shell → no route to pop. When pushed
    // (phone menu, setup card) the screen is not a descendant of the shell.
    final embedded =
        context.findAncestorWidgetOfExactType<MainAppScaffold>() != null;

    final headerActions = <Widget>[
        if (!isGerant)
          Tooltip(
            message: l?.tr('team_add_member') ?? 'Ajouter un membre',
            child: RoundIconButton(
              icon: Icons.person_add_alt_1_rounded,
              bg: AppColors.green,
              fg: Colors.white,
              onTap: teamAsync.hasValue
                  ? () => _showAddMemberSheet(
                      context,
                      ref,
                      salonAsync.valueOrNull,
                      salonAsync.valueOrNull?.services ?? [],
                      teamAsync.valueOrNull!.length,
                    )
                  : null,
            ),
          ),
    ];
    final onBack = embedded ? null : () => Navigator.maybePop(context);
    final Widget header = wide
        ? DeskHeader(l?.tr('team_title') ?? 'Mon Équipe', onBack: onBack, actions: headerActions)
        : ScreenTitle(
            l?.tr('team_title') ?? 'Mon Équipe',
            onBack: onBack,
            actions: headerActions,
          );

    final Widget body = teamAsync.when(
      loading: () => const SizedBox(
        height: 200,
        child: Center(child: CircularProgressIndicator(color: AppColors.green)),
      ),
      error: (e, _) => Padding(
        padding: const EdgeInsets.only(top: 24),
        child: InfoBox(
          icon: Icons.error_outline_rounded,
          bg: AppColors.redBg,
          fg: AppColors.redFg,
          text: '${l?.tr('common_error_short') ?? 'Erreur'}: $e',
        ),
      ),
      data: (members) {
        // "Available today" = active and not off today (recurring weekday
        // or specific date), evaluated on the salon's wall-clock date.
        final now = TimezoneHelper.salonWallClockNow(
          salonAsync.valueOrNull?.timezone,
        );
        final today = DateTime.utc(now.year, now.month, now.day);
        final availableToday = members
            .where((m) => m.isActive && !m.isUnavailableOnDate(today))
            .length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Stats
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: tablet ? 460 : double.infinity,
                ),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: StatTile(
                          icon: Icons.groups_outlined,
                          value: '${members.length}',
                          label: l?.tr('team_members_tab') ?? 'Membres',
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: StatTile(
                          icon: Icons.event_available_outlined,
                          iconBg: AppColors.greenLight,
                          iconFg: AppColors.greenOk,
                          valueColor: AppColors.greenOk,
                          value: '$availableToday',
                          label:
                              l?.tr('team_available_today_stat') ??
                              'Disponibles aujourd\'hui',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),

            // Toggle + Team/Service list
            _TeamServiceToggle(
              members: members,
              salon: salonAsync.valueOrNull,
              isGerant: isGerant,
              showByService: _showByService,
              onToggle: (v) => setState(() => _showByService = v),
              onAddMember: () => _showAddMemberSheet(
                context,
                ref,
                salonAsync.valueOrNull,
                salonAsync.valueOrNull?.services ?? [],
                members.length,
              ),
              onEditMember: (m) => _showEditMemberSheet(
                context,
                ref,
                m,
                salonAsync.valueOrNull?.id,
                salonAsync.valueOrNull?.services ?? [],
              ),
              onDeleteMember: (m) =>
                  _confirmDelete(context, ref, m, salonAsync.valueOrNull?.id),
              // Large screens: the fiche opens in the side panel.
              wide: wide,
              selectedMemberId: _selectedMemberId,
              onSelectMember: wide
                  ? (m) => setState(() => _selectedMemberId = m.id)
                  : null,
            ),
            const SizedBox(height: 8),
          ],
        );
      },
    );

    if (wide) {
      final salon = salonAsync.valueOrNull;
      final selected = (teamAsync.valueOrNull ?? const <TeamMemberModel>[])
          .where((m) => m.id == _selectedMemberId)
          .firstOrNull;
      void closePanel() => setState(() => _selectedMemberId = null);
      return Scaffold(
        backgroundColor: AppColors.cream,
        body: SafeArea(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: DeskPage(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [header, const SizedBox(height: 16), body],
                  ),
                ),
              ),
              if (selected != null && salon != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 20, 28, 24),
                  child: DeskPanel(
                    width: 480,
                    onClose: closePanel,
                    // Room for the close button above the header card.
                    padding: const EdgeInsets.fromLTRB(22, 58, 22, 28),
                    child: TeamMemberDetailSheet(
                      key: ValueKey('member_panel_${selected.id}'),
                      member: selected,
                      salon: salon,
                      embedded: true,
                      onEdit: () => _showEditMemberSheet(
                        context,
                        ref,
                        selected,
                        salon.id,
                        salon.services,
                      ),
                      onDelete: () =>
                          _confirmDelete(context, ref, selected, salon.id),
                      onManageUnavailability: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => Scaffold(
                            appBar: AppBar(title: Text(selected.name)),
                            body: UnavailabilityTab(
                              salonId: salon.id,
                              member: selected,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        child: SingleChildScrollView(
          controller: _scrollController,
          padding: EdgeInsets.fromLTRB(
            tablet ? 28 : 20,
            tablet ? 24 : 12,
            tablet ? 28 : 20,
            32,
          ),
          child: MaxWidth(
            width: tablet ? 1100 : 720,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [header, const SizedBox(height: 16), body],
            ),
          ),
        ),
      ),
    );
  }

  void _showAddMemberSheet(
    BuildContext context,
    WidgetRef ref,
    SalonModel? salon,
    List<Map<String, dynamic>> services,
    int currentCount,
  ) {
    if (salon == null) return;
    // Free plan team cap: block at `freeTeamMemberCap` members, redirect
    // to the subscription screen so owner can upgrade.
    if (salon.isFree && currentCount >= PlanConfig.freeTeamMemberCap) {
      _showTeamCapDialog(context);
      return;
    }
    final l = AppLocalizations.of(context);
    showAdaptiveSheet(
      context,
      title: l?.tr('team_add_title') ?? 'Ajouter un membre',
      builder: (_) => _MemberFormSheet(salonId: salon.id, services: services),
    );
  }

  Future<void> _showTeamCapDialog(BuildContext context) async {
    final l = AppLocalizations.of(context);
    final ok = await showConfirm(
      context,
      icon: Icons.workspace_premium_outlined,
      tone: AppColors.green,
      toneBg: AppColors.goldBg,
      title: l?.tr('team_cap_title') ?? 'Limite du plan Free',
      text:
          l?.tr('team_cap_body') ??
          'Le plan Free autorise jusqu\'à 5 employés. Passez au plan Essentiel pour une équipe illimitée (1 mois offert).',
      confirm: l?.tr('team_cap_upgrade_cta') ?? 'Passer en Essentiel',
      cancel: l?.tr('common_cancel') ?? 'Annuler',
    );
    if (ok && context.mounted) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const OwnerSubscriptionScreen()),
      );
    }
  }

  void _showEditMemberSheet(
    BuildContext context,
    WidgetRef ref,
    TeamMemberModel member,
    String? salonId,
    List<Map<String, dynamic>> services,
  ) {
    if (salonId == null) return;
    final l = AppLocalizations.of(context);
    showAdaptiveSheet(
      context,
      title: l?.tr('team_edit_title') ?? 'Modifier le membre',
      builder: (_) => _MemberFormSheet(
        salonId: salonId,
        existing: member,
        services: services,
      ),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    TeamMemberModel member,
    String? salonId,
  ) async {
    if (salonId == null) return;
    final l = AppLocalizations.of(context);

    // Show loading dialog while we check for active appointments
    _showBlockingSpinner(context);

    final List<AppointmentModel> upcoming;
    try {
      upcoming = await DatabaseService().getUpcomingAppointmentsForMember(
        salonId,
        member.id,
      );
    } catch (_) {
      // Don't leave the blocking spinner up forever on a failed read.
      if (context.mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              l?.tr('common_load_error') ??
                  'Impossible de charger les données. Vérifiez votre connexion.',
            ),
            backgroundColor: AppColors.redFg,
          ),
        );
      }
      return;
    }
    final allMembers = ref.read(ownerTeamProvider).valueOrNull ?? [];
    final otherMembers = allMembers
        .where((m) => m.id != member.id && m.isActive)
        .toList();

    if (!context.mounted) return;
    Navigator.pop(context); // close loading

    // No active appointments → simple delete confirm
    if (upcoming.isEmpty) {
      _showSimpleDeleteConfirm(context, member, salonId, l);
      return;
    }

    // Check for services this member is the only one assigned to (among RDV services)
    final blockedAppointments = <AppointmentModel>[];
    final blockedServices = <String>{};

    for (final appt in upcoming) {
      final eligible = otherMembers
          .where((m) => (m.assignedServiceNames).contains(appt.serviceName))
          .toList();
      if (eligible.isEmpty) {
        blockedAppointments.add(appt);
        blockedServices.add(appt.serviceName);
      }
    }

    if (blockedAppointments.isNotEmpty) {
      _showBlockedDialog(
        context,
        member,
        blockedServices,
        blockedAppointments.length,
        l,
      );
      return;
    }

    _showReassignChoiceDialog(
      context,
      ref,
      member,
      salonId,
      upcoming,
      otherMembers,
      l,
    );
  }

  Future<void> _showSimpleDeleteConfirm(
    BuildContext context,
    TeamMemberModel member,
    String salonId,
    AppLocalizations? l,
  ) async {
    final ok = await showConfirm(
      context,
      icon: Icons.delete_outline_rounded,
      title: (l?.tr('team_delete_title') ?? 'Supprimer {name} ?').replaceAll(
        '{name}',
        member.name,
      ),
      text:
          l?.tr('team_delete_message_alt') ??
          'Cette action est irréversible. Le membre sera supprimé définitivement.',
      confirm: l?.tr('common_delete') ?? 'Supprimer',
      cancel: l?.tr('common_cancel') ?? 'Annuler',
    );
    if (!ok) return;
    try {
      await DatabaseService().deleteTeamMember(salonId, member.id);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              (l?.tr('team_deleted') ?? '{name} supprimé').replaceAll(
                '{name}',
                member.name,
              ),
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              l?.tr('common_error_retry') ??
                  'Une erreur est survenue. Réessayez.',
            ),
            backgroundColor: AppColors.redFg,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  void _showBlockedDialog(
    BuildContext context,
    TeamMemberModel member,
    Set<String> blockedServices,
    int blockedCount,
    AppLocalizations? l,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => _toneDialog(
        icon: Icons.warning_amber_rounded,
        tone: AppColors.redFg,
        toneBg: AppColors.redBg,
        title: l?.tr('team_delete_blocked_title') ?? 'Suppression impossible',
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              (l?.tr('team_delete_blocked_message') ??
                      '{name} a {count} rendez-vous pour des prestations dont il/elle est le/la seul·e à les pratiquer. Attribuez d\'abord ces prestations à un·e autre employé·e, puis revenez supprimer.')
                  .replaceAll('{name}', member.name)
                  .replaceAll('{count}', '$blockedCount'),
              textAlign: TextAlign.center,
              style: AppText.body(14, c: AppColors.textMuted, h: 1.5),
            ),
            const SizedBox(height: 14),
            Text(
              l?.tr('team_delete_blocked_services') ??
                  'Prestations concernées :',
              textAlign: TextAlign.center,
              style: AppText.body(13, w: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final s in blockedServices)
                  Pill(s, bg: AppColors.redBg, fg: AppColors.redFg, height: 26),
              ],
            ),
          ],
        ),
        actions: [
          PrimaryButton(
            l?.tr('common_understood') ?? 'Compris',
            height: 50,
            onTap: () => Navigator.pop(ctx),
          ),
        ],
      ),
    );
  }

  void _showReassignChoiceDialog(
    BuildContext context,
    WidgetRef ref,
    TeamMemberModel member,
    String salonId,
    List<AppointmentModel> upcoming,
    List<TeamMemberModel> otherMembers,
    AppLocalizations? l,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => _toneDialog(
        icon: Icons.event_busy_outlined,
        tone: AppColors.orangeFg,
        toneBg: AppColors.orangeBg,
        title: l?.tr('team_delete_reassign_title') ?? 'Rendez-vous actifs',
        body: Text(
          (l?.tr('team_delete_reassign_message') ??
                  '{name} a {count} rendez-vous à venir. Comment souhaitez-vous les réassigner avant la suppression ?')
              .replaceAll('{name}', member.name)
              .replaceAll('{count}', '${upcoming.length}'),
          textAlign: TextAlign.center,
          style: AppText.body(14, c: AppColors.textMuted, h: 1.5),
        ),
        actions: [
          PrimaryButton(
            l?.tr('team_delete_reassign_auto') ?? 'Réassigner automatiquement',
            icon: Icons.auto_awesome_rounded,
            height: 50,
            onTap: () async {
              Navigator.pop(ctx);
              await _performAutoReassignAndDelete(
                context,
                ref,
                member,
                salonId,
                upcoming,
                otherMembers,
                l,
              );
            },
          ),
          OutlineButton(
            l?.tr('team_delete_reassign_manual') ?? 'Réassigner manuellement',
            icon: Icons.edit_calendar_outlined,
            // Manual path: explain how instead of silently closing.
            onTap: () {
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  duration: const Duration(seconds: 6),
                  content: Text(
                    l?.tr('team_delete_reassign_manual_hint') ??
                        'Onglet RDV → filtrez sur ce membre → ouvrez chaque RDV → « Assigner ». Supprimez ensuite le membre.',
                  ),
                ),
              );
            },
          ),
          SoftButton(
            l?.tr('common_cancel') ?? 'Annuler',
            onTap: () => Navigator.pop(ctx),
          ),
        ],
      ),
    );
  }

  Future<void> _performAutoReassignAndDelete(
    BuildContext context,
    WidgetRef ref,
    TeamMemberModel member,
    String salonId,
    List<AppointmentModel> upcoming,
    List<TeamMemberModel> otherMembers,
    AppLocalizations? l,
  ) async {
    _showBlockingSpinner(context);

    try {
      // Salon services (needed to read memberPriority per service)
      final salon = ref.read(ownerSalonProvider).valueOrNull;
      final services = salon?.services ?? const <Map<String, dynamic>>[];

      // All upcoming RDV for the salon, minus the ones being reassigned.
      // Tracked as (start, end) ranges per member for conflict detection.
      final allUpcoming = await DatabaseService()
          .getUpcomingAppointmentsForSalon(salonId);
      final reassigningIds = upcoming.map((a) => a.id).toSet();
      final busyRanges = <String, List<List<DateTime>>>{};
      for (final a in allUpcoming) {
        if (reassigningIds.contains(a.id)) continue;
        final mid = a.assignedMemberId;
        if (mid == null || mid.isEmpty) continue;
        final end = a.dateTime.add(Duration(minutes: a.durationMinutes));
        busyRanges.putIfAbsent(mid, () => []).add([a.dateTime, end]);
      }

      bool conflicts(String memberId, DateTime start, int duration) {
        final end = start.add(Duration(minutes: duration));
        final list = busyRanges[memberId] ?? const [];
        return list.any((r) => start.isBefore(r[1]) && end.isAfter(r[0]));
      }

      final Map<String, Map<String, String?>> assignments = {};
      // Process RDV in chronological order so earlier RDV get priority on busy slots.
      upcoming.sort((a, b) => a.dateTime.compareTo(b.dateTime));

      for (final appt in upcoming) {
        // Candidates = other members who can perform this service
        var candidates = otherMembers
            .where(
              (m) =>
                  m.isActive &&
                  m.assignedServiceNames.contains(appt.serviceName) &&
                  !m.isUnavailableOnDate(appt.dateTime),
            )
            .toList();
        if (candidates.isEmpty) continue; // blocker — already filtered earlier

        // Sort by memberPriority defined on the service
        final svcData = services.firstWhere(
          (s) => (s['name'] ?? s['title']) == appt.serviceName,
          orElse: () => <String, dynamic>{},
        );
        final priority = List<String>.from(svcData['memberPriority'] ?? []);
        if (priority.isNotEmpty) {
          candidates.sort((a, b) {
            final ai = priority.indexOf(a.id);
            final bi = priority.indexOf(b.id);
            if (ai >= 0 && bi >= 0) return ai.compareTo(bi);
            if (ai >= 0) return -1;
            if (bi >= 0) return 1;
            return 0;
          });
        }

        final duration = appt.durationMinutes;

        // First candidate free at that time. If everyone is busy the RDV is
        // left UNASSIGNED (visible in the agenda's "Non assigné" column) —
        // it used to be forced onto the top-priority member = silent
        // double booking.
        TeamMemberModel? picked;
        for (final m in candidates) {
          if (!conflicts(m.id, appt.dateTime, duration)) {
            picked = m;
            break;
          }
        }
        if (picked == null) {
          assignments[appt.id] = {'memberId': null, 'memberName': null};
          continue;
        }

        // Track this assignment so the next RDV sees it as a conflict source
        busyRanges.putIfAbsent(picked.id, () => []).add([
          appt.dateTime,
          appt.dateTime.add(Duration(minutes: duration)),
        ]);

        assignments[appt.id] = {
          'memberId': picked.id,
          'memberName': picked.name,
        };
      }

      if (assignments.isNotEmpty) {
        await DatabaseService().reassignAppointments(assignments);
      }

      await DatabaseService().deleteTeamMember(salonId, member.id);

      if (!context.mounted) return;
      Navigator.pop(context); // close loading

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            (l?.tr('team_delete_reassign_success') ??
                    '{name} supprimé·e. {count} rendez-vous réassignés.')
                .replaceAll('{name}', member.name)
                .replaceAll('{count}', '${assignments.length}'),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      Navigator.pop(context); // close loading
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            (l?.tr('team_delete_reassign_error') ?? 'Erreur : {error}')
                .replaceAll('{error}', '$e'),
          ),
          backgroundColor: AppColors.redFg,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }
}

// ─── Member Card ─────────────────────────────────────────────────────────────

class _MemberCard extends StatelessWidget {
  const _MemberCard({
    required this.member,
    required this.isGerant,
    required this.salonId,
    required this.onEdit,
    required this.onDelete,
    this.onTap,
  });

  final TeamMemberModel member;
  final bool isGerant;
  final String salonId;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback? onTap;

  Future<void> _pickMemberPhoto(BuildContext context) async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (picked == null || !context.mounted) return;

    final overlay = MediaCompressor.showCompressionOverlay(
      context,
      isVideo: false,
    );
    final result = await MediaCompressor.compressImage(picked);
    overlay.remove();
    if (!context.mounted) return;
    if (result == null) {
      await MediaCompressor.showSizeErrorDialog(
        context,
        isVideo: false,
        afterCompression: false,
      );
      return;
    }

    try {
      final ref = FirebaseStorage.instance.ref().child(
        'salons/$salonId/team/${member.id}_${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
      await MediaCompressor.upload(
        ref,
        result.file,
        SettableMetadata(cacheControl: 'public, max-age=604800'),
      );
      final url = await ref.getDownloadURL();

      // Delete old photo if exists
      if (member.photoUrl != null && member.photoUrl!.isNotEmpty) {
        try {
          await FirebaseStorage.instance.refFromURL(member.photoUrl!).delete();
        } catch (_) {}
      }

      await DatabaseService().updateTeamMember(salonId, member.id, {
        'photoUrl': url,
      });
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)?.tr('team_photo_updated') ??
                  'Photo mise à jour',
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)?.tr('common_error_retry') ??
                  'Une erreur est survenue. Réessayez.',
            ),
            backgroundColor: AppColors.redFg,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final isCapDeactivated = member.isDeactivatedByCap;
    final isManager = member.role == 'gerant';
    final roleLabel = isManager
        ? (l?.tr('team_role_manager') ?? 'Gérant(e)')
        : (l?.tr('team_role_member') ?? 'Employé(e)');
    final tone = AppColors.toneFor(member.name);
    final hasPhone = member.phone != null && member.phone!.isNotEmpty;
    final services = member.assignedServiceNames;
    final canTap = !isCapDeactivated && onTap != null;

    return Opacity(
      opacity: isCapDeactivated ? 0.6 : 1.0,
      child: AppCard(
        padding: const EdgeInsets.all(14),
        color: isCapDeactivated ? AppColors.beige : AppColors.white,
        onTap: canTap ? onTap : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                // Avatar with photo support (disabled when cap-deactivated)
                GestureDetector(
                  onTap: isCapDeactivated
                      ? null
                      : () => _pickMemberPhoto(context),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      MemberAvatar(
                        name: member.name,
                        photoUrl: member.photoUrl,
                        radius: 23,
                        backgroundColor: tone.$1,
                      ),
                      if (!isCapDeactivated)
                        Positioned(
                          bottom: -1,
                          right: -1,
                          child: Container(
                            width: 18,
                            height: 18,
                            decoration: BoxDecoration(
                              color: AppColors.green,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white,
                                width: 1.5,
                              ),
                            ),
                            child: const Icon(
                              Icons.camera_alt,
                              size: 10,
                              color: Colors.white,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            member.name,
                            style: AppText.body(15, w: FontWeight.w700),
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (isCapDeactivated)
                            Pill(
                              l?.tr('team_member_deactivated_badge') ??
                                  'Désactivé · Free',
                              bg: AppColors.redBg,
                              fg: AppColors.redFg,
                              height: 20,
                            ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          Pill(
                            roleLabel,
                            bg: isManager
                                ? AppColors.orangeBg
                                : AppColors.greenLight,
                            fg: isManager
                                ? AppColors.orangeFg
                                : AppColors.greenOk,
                            height: 22,
                          ),
                          if (hasPhone) ...[
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                member.phone!,
                                style: AppText.muted(12.5),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                if (canTap)
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: AppColors.textMuted,
                  ),
              ],
            ),
            if (services.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final s in services.take(3)) Pill(s),
                  if (services.length > 3) Pill('+${services.length - 3}'),
                ],
              ),
            ],
            if (!isGerant) ...[
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Divider(height: 1, color: AppColors.divider),
              ),
              Row(
                children: [
                  Expanded(
                    child: SoftButton(
                      l?.tr('common_edit') ?? 'Modifier',
                      icon: Icons.edit_outlined,
                      height: 44,
                      onTap: onEdit,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DangerButton(
                      l?.tr('common_delete') ?? 'Supprimer',
                      icon: Icons.delete_outline,
                      height: 44,
                      onTap: onDelete,
                    ),
                  ),
                ],
              ),
              // Share login code — owner-only action (hidden for gérant
              // viewers and cap-deactivated members), surfaced directly on
              // the card so it's more discoverable than only on the profile
              // selector.
              if (!isCapDeactivated) ...[
                const SizedBox(height: 8),
                OutlineButton(
                  l?.tr('selector_share_code') ??
                      'Partager le code de connexion',
                  icon: Icons.key_rounded,
                  height: 44,
                  onTap: () => showEmployeeCodeSheet(
                    context: context,
                    salonId: salonId,
                    memberId: member.id,
                    memberName: member.name,
                    initialCode: member.loginCode,
                    employeeWhatsapp: member.phone,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

// ─── Empty State ──────────────────────────────────────────────────────────────

class _EmptyTeam extends StatelessWidget {
  const _EmptyTeam({required this.isGerant, required this.onAdd});
  final bool isGerant;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AppCard(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      child: Column(
        children: [
          EmptyState(
            icon: Icons.groups_outlined,
            boxed: false,
            title: l?.tr('team_empty_title') ?? 'Aucun membre pour l\'instant',
            text:
                l?.tr('team_empty_subtitle_alt') ??
                'Ajoutez les membres de votre équipe pour\ngérer leurs horaires et leurs services.',
          ),
          if (!isGerant)
            PrimaryButton(
              l?.tr('team_add_member') ?? 'Ajouter un membre',
              icon: Icons.person_add_alt_1_rounded,
              height: 50,
              expand: false,
              onTap: onAdd,
            ),
        ],
      ),
    );
  }
}

// ─── Add / Edit Member form (adaptive sheet / centered dialog) ──────────────

class _MemberFormSheet extends StatefulWidget {
  const _MemberFormSheet({
    required this.salonId,
    required this.services,
    this.existing,
  });
  final String salonId;
  final List<Map<String, dynamic>> services;
  final TeamMemberModel? existing;

  @override
  State<_MemberFormSheet> createState() => _MemberFormSheetState();
}

class _MemberFormSheetState extends State<_MemberFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;

  /// E.164 phone emitted by [CountryPhoneField] (e.g. "+212612345678").
  /// `null` when the local part is empty — saved as null on the doc.
  String? _phoneE164;
  String _role = 'member';
  bool _saving = false;
  late Set<String> _selectedServices;
  bool _servicesError = false;
  int? _agendaColorIndex;
  String? _serviceCategoryFilter; // null = all categories

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final m = widget.existing;
    _nameCtrl = TextEditingController(text: m?.name ?? '');
    _phoneE164 = (m?.phone != null && m!.phone!.trim().isNotEmpty)
        ? m.phone!.trim()
        : null;
    _role = m?.role ?? 'member';
    _selectedServices = Set<String>.from(m?.assignedServiceNames ?? []);
    _agendaColorIndex = m?.agendaColorIndex;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    // Validate services separately (not in Form validator)
    if (widget.services.isNotEmpty && _selectedServices.isEmpty) {
      setState(() => _servicesError = true);
      return;
    }
    // WhatsApp number is mandatory when CREATING a member (so we can
    // send them their login code via wa.me on the spot). Editing keeps
    // the field optional — legacy members may not have one yet, and
    // forcing it would block name/role updates for them.
    if (!_isEditing && (_phoneE164 == null || _phoneE164!.length < 6)) {
      final l = AppLocalizations.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            l?.tr('team_phone_required') ??
                'Le numéro WhatsApp est obligatoire pour envoyer le code de connexion à l\'employé.',
          ),
          backgroundColor: AppColors.redFg,
        ),
      );
      return;
    }
    setState(() => _saving = true);

    try {
      final db = DatabaseService();

      if (_isEditing) {
        final updates = <String, dynamic>{
          'name': _nameCtrl.text.trim(),
          'role': _role,
          'phone': _phoneE164 ?? '',
          'assignedServiceNames': _selectedServices.toList(),
          'agendaColorIndex': _agendaColorIndex,
        };
        // Both gérant and member now authenticate via WhatsApp login
        // code; no PIN is collected at edit time. An existing (legacy)
        // profile PIN is left untouched — wiping it on every edit silently
        // removed the shared-device lock.
        await db.updateTeamMember(widget.salonId, widget.existing!.id, updates);
      } else {
        final member = TeamMemberModel(
          id: '',
          salonId: widget.salonId,
          name: _nameCtrl.text.trim(),
          role: _role,
          pinHash: '', // both roles authenticate via the WhatsApp login code
          phone: _phoneE164,
          isActive: true,
          createdAt: DateTime.now(),
          assignedServiceNames: _selectedServices.toList(),
          agendaColorIndex: _agendaColorIndex,
        );
        final created = await db.addTeamMember(member);

        // Show the login code sheet so the owner can share it immediately.
        // The employee's WhatsApp is now mandatory at creation, so we
        // also auto-launch wa.me with the code pre-filled — owner just
        // hits Send.
        if (mounted) {
          Navigator.pop(context);
          await showEmployeeCodeSheet(
            context: context,
            salonId: widget.salonId,
            memberId: created.id,
            memberName: created.name,
            employeeWhatsapp: _phoneE164,
          );
          return;
        }
      }

      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        final l = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${l?.tr('common_error_short') ?? 'Erreur'}: $e'),
            backgroundColor: AppColors.redFg,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Name
          FieldLabel(l?.tr('team_name_label') ?? 'Nom complet *'),
          TextFormField(
            controller: _nameCtrl,
            style: AppText.body(14.5, w: FontWeight.w600),
            decoration: const InputDecoration(hintText: 'Ex: Sophie Martin'),
            validator: (v) => v == null || v.trim().isEmpty
                ? (l?.tr('team_required') ?? 'Requis')
                : null,
          ),
          const SizedBox(height: 16),

          // Role
          FieldLabel(l?.tr('team_role_label') ?? 'Rôle *'),
          Segmented(
            items: [
              l?.tr('team_role_manager') ?? 'Gérant(e)',
              l?.tr('team_role_member') ?? 'Employé(e)',
            ],
            selected: _role == 'gerant' ? 0 : 1,
            bg: AppColors.beige,
            onSelect: (i) =>
                setState(() => _role = i == 0 ? 'gerant' : 'member'),
          ),
          const SizedBox(height: 16),

          // Phone — uses the same country-code picker widget as the
          // owner's WhatsApp signup so the saved value is always
          // E.164 ("+212612345678"), regardless of how the owner
          // typed it. Required at creation (used to wa.me the
          // login code), optional on edit.
          FieldLabel(
            _isEditing
                ? (l?.tr('team_phone_label_edit') ??
                      'Téléphone WhatsApp (optionnel)')
                : (l?.tr('team_phone_label_create') ?? 'Téléphone WhatsApp *'),
          ),
          CountryPhoneField(
            initialE164: _phoneE164,
            hintText: '612345678',
            onChanged: (e164) => setState(() => _phoneE164 = e164),
          ),
          if (!_isEditing)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  const Icon(
                    Icons.chat_outlined,
                    size: 14,
                    color: AppColors.whatsapp,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      l?.tr('team_phone_helper_create') ??
                          'On enverra automatiquement le code de connexion par WhatsApp.',
                      style: AppText.muted(12),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 18),

          // PIN removed — gérants now authenticate on their own device
          // via the WhatsApp login code (same flow as members). The
          // legacy PIN-on-owner-device flow is kept backward-compatible
          // in the profile selector (PIN dialog still shows for old
          // gérants whose `pinHash` is non-empty), but new accounts no
          // longer need one.

          // Services maîtrisés
          if (widget.services.isNotEmpty) ...[
            FieldLabel(
              l?.tr('team_services_label') ?? 'Services maîtrisés *',
              trailing: _servicesError
                  ? Text(
                      l?.tr('team_services_hint') ??
                          'Sélectionnez au moins un service',
                      style: AppText.body(
                        11.5,
                        w: FontWeight.w700,
                        c: AppColors.redFg,
                      ),
                    )
                  : null,
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                l?.tr('team_services_description') ??
                    'Sélectionnez les services que ce membre peut réaliser. Ils lui seront automatiquement attribués lors des réservations clients.',
                style: AppText.body(12.5, c: AppColors.textMuted, h: 1.4),
              ),
            ),
            Builder(
              builder: (ctx) {
                final categories =
                    widget.services
                        .map((s) => (s['category'] as String? ?? '').trim())
                        .where((c) => c.isNotEmpty)
                        .toSet()
                        .toList()
                      ..sort();
                final visibleServices = widget.services.where((s) {
                  if (_serviceCategoryFilter == null) return true;
                  final cat = (s['category'] as String? ?? '').trim();
                  return cat == _serviceCategoryFilter;
                }).toList();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (categories.length > 1) ...[
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _categoryChip(
                              l?.tr('common_all') ?? 'Tous',
                              _serviceCategoryFilter == null,
                              () =>
                                  setState(() => _serviceCategoryFilter = null),
                            ),
                            ...categories.map(
                              (c) => _categoryChip(
                                c,
                                _serviceCategoryFilter == c,
                                () =>
                                    setState(() => _serviceCategoryFilter = c),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.cream,
                        borderRadius: BorderRadius.circular(AppRadius.field),
                        border: Border.all(
                          color: _servicesError
                              ? AppColors.redFg
                              : AppColors.border,
                          width: _servicesError ? 1.5 : 1,
                        ),
                      ),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: visibleServices.map((s) {
                          final name = s['name'] as String? ?? '';
                          final selected = _selectedServices.contains(name);
                          return AppChip(
                            name,
                            active: selected,
                            leading: selected
                                ? const Padding(
                                    padding: EdgeInsets.only(left: 6),
                                    child: Icon(
                                      Icons.check_rounded,
                                      size: 16,
                                      color: AppColors.cream,
                                    ),
                                  )
                                : null,
                            onTap: () {
                              setState(() {
                                if (selected) {
                                  _selectedServices.remove(name);
                                } else {
                                  _selectedServices.add(name);
                                }
                                _servicesError = false;
                              });
                            },
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 18),
          ],

          // Agenda color — horizontal scrollable palette
          FieldLabel(l?.tr('team_agenda_color_label') ?? 'Couleur agenda'),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.cream,
              borderRadius: BorderRadius.circular(AppRadius.field),
              border: Border.all(color: AppColors.border),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => setState(() => _agendaColorIndex = null),
                    child: Container(
                      width: 36,
                      height: 36,
                      margin: const EdgeInsets.only(right: 10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _agendaColorIndex == null
                              ? AppColors.greenDark
                              : AppColors.border,
                          width: _agendaColorIndex == null ? 3 : 1,
                        ),
                      ),
                      child: const Icon(
                        Icons.auto_awesome_rounded,
                        size: 16,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ),
                  for (int i = 0; i < _agendaPalette.length; i++)
                    GestureDetector(
                      onTap: () => setState(() => _agendaColorIndex = i),
                      child: Container(
                        width: 36,
                        height: 36,
                        margin: const EdgeInsets.only(right: 10),
                        decoration: BoxDecoration(
                          color: _agendaPalette[i],
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _agendaColorIndex == i
                                ? AppColors.greenDark
                                : Colors.transparent,
                            width: 3,
                          ),
                        ),
                        child: _agendaColorIndex == i
                            ? const Icon(
                                Icons.check_rounded,
                                size: 18,
                                color: Colors.black54,
                              )
                            : null,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 22),

          if (_saving)
            Container(
              height: 54,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.green.withValues(alpha: 0.75),
                borderRadius: BorderRadius.circular(27),
              ),
              child: const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 2,
                ),
              ),
            )
          else
            PrimaryButton(
              _isEditing
                  ? (l?.tr('team_save') ?? 'Enregistrer')
                  : (l?.tr('team_add_button') ?? 'Ajouter le membre'),
              icon: _isEditing
                  ? Icons.check_rounded
                  : Icons.person_add_alt_1_rounded,
              onTap: _save,
            ),
        ],
      ),
    );
  }

  Widget _categoryChip(String label, bool selected, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: AppChip(label, active: selected, onTap: onTap),
    );
  }
}

// ─── Toggle: Members view / Service priority view ─────────────────────────────

class _TeamServiceToggle extends StatefulWidget {
  const _TeamServiceToggle({
    required this.members,
    required this.salon,
    required this.isGerant,
    required this.showByService,
    required this.onToggle,
    required this.onAddMember,
    required this.onEditMember,
    required this.onDeleteMember,
    this.wide = false,
    this.selectedMemberId,
    this.onSelectMember,
  });
  final List<TeamMemberModel> members;
  /// Large-screen (web dashboard) layout.
  final bool wide;
  final String? selectedMemberId;
  /// When set, tapping a card selects it (side panel) instead of opening
  /// the detail dialog / sheet.
  final void Function(TeamMemberModel)? onSelectMember;
  final SalonModel? salon;
  final bool isGerant;
  final bool showByService;
  final void Function(bool) onToggle;
  final VoidCallback onAddMember;
  final void Function(TeamMemberModel) onEditMember;
  final void Function(TeamMemberModel) onDeleteMember;

  @override
  State<_TeamServiceToggle> createState() => _TeamServiceToggleState();
}

class _TeamServiceToggleState extends State<_TeamServiceToggle> {
  List<Map<String, dynamic>>? _localServices;
  bool _hasPendingChanges = false;
  // serviceName → ordered member ids. Only these are written back, merged
  // into a fresh read of the services array: saving the whole local copy
  // used to drop every private (visibleTo) service and clobber concurrent
  // edits.
  final Map<String, List<String>> _pendingPriorities = {};

  bool get _showByService => widget.showByService;

  List<Map<String, dynamic>> get _services {
    if (_localServices != null)
      return _localServices!.where((s) => s['visibleTo'] == null).toList();
    return (widget.salon?.services ?? [])
        .cast<Map<String, dynamic>>()
        .where((s) => s['visibleTo'] == null)
        .toList();
  }

  @override
  void didUpdateWidget(covariant _TeamServiceToggle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.salon?.id != oldWidget.salon?.id) {
      _localServices = null;
    }
    // Save when toggling away from service view
    if (oldWidget.showByService && !widget.showByService) {
      _savePendingChanges();
    }
  }

  @override
  void dispose() {
    _savePendingChanges();
    super.dispose();
  }

  void _savePendingChanges() {
    if (!_hasPendingChanges || _pendingPriorities.isEmpty) return;
    final salonId = widget.salon?.id;
    if (salonId != null) {
      DatabaseService().updateServicePriorities(
        salonId,
        Map<String, List<String>>.from(_pendingPriorities),
      );
    }
    _pendingPriorities.clear();
    _hasPendingChanges = false;
  }

  void _openDetail(BuildContext context, TeamMemberModel m) {
    if (widget.onSelectMember != null) {
      widget.onSelectMember!(m);
      return;
    }
    showTeamMemberDetailSheet(
      context,
      member: m,
      salon: widget.salon!,
      onEdit: () => widget.onEditMember(m),
      onDelete: () => widget.onDeleteMember(m),
      // Owner manages a member's days off / blocked
      // slots too (only the member could before).
      onManageUnavailability: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => Scaffold(
            appBar: AppBar(title: Text(m.name)),
            body: UnavailabilityTab(salonId: widget.salon!.id, member: m),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tablet = isTablet(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Toggle
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: tablet ? 460 : double.infinity,
            ),
            child: Segmented(
              items: [
                l?.tr('team_by_member') ?? 'Par membre',
                l?.tr('team_by_service') ?? 'Par service',
              ],
              selected: _showByService ? 1 : 0,
              onSelect: (i) => widget.onToggle(i == 1),
            ),
          ),
        ),
        const SizedBox(height: 18),

        if (!_showByService) ...[
          // Members view
          SectionLabel(
            l?.tr('team_section_title') ?? 'Membres de l\'équipe',
            count: widget.members.isEmpty ? null : widget.members.length,
          ),
          const SizedBox(height: 8),
          if (widget.members.isEmpty)
            _EmptyTeam(isGerant: widget.isGerant, onAdd: widget.onAddMember)
          else
            LayoutBuilder(
              builder: (context, c) {
                final cols = widget.wide
                    // Narrower when the 480 px fiche panel is open.
                    ? (c.maxWidth >= 1300 ? 4 : (c.maxWidth >= 760 ? 3 : 2))
                    : (!tablet ? 1 : (c.maxWidth >= 860 ? 3 : 2));
                return _grid([
                  for (final m in widget.members)
                    _selectedFrame(
                      widget.wide && m.id == widget.selectedMemberId,
                      _MemberCard(
                        member: m,
                        isGerant: widget.isGerant,
                        salonId: widget.salon?.id ?? '',
                        onEdit: () => widget.onEditMember(m),
                        onDelete: () => widget.onDeleteMember(m),
                        onTap: widget.salon == null || widget.isGerant
                            ? null
                            : () => _openDetail(context, m),
                      ),
                    ),
                ], cols);
              },
            ),
        ] else ...[
          // Service priority view
          SectionLabel(l?.tr('team_priority_title') ?? 'Priorité par service'),
          Text(
            l?.tr('team_priority_hint') ??
                'Classez les employés par ordre de priorité pour l\'auto-assignation.',
            style: AppText.muted(13),
          ),
          const SizedBox(height: 14),
          _grid(
            _buildServicePriorityList(l),
            widget.wide ? 3 : (tablet ? 2 : 1),
            gap: widget.wide ? 16 : 12,
          ),
        ],
      ],
    );
  }

  /// Green outline on the member whose fiche is open (large screens).
  Widget _selectedFrame(bool on, Widget card) {
    if (!on) return card;
    return Container(
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: AppColors.green, width: 2),
      ),
      child: card,
    );
  }

  List<Widget> _buildServicePriorityList(AppLocalizations? l) {
    final services = _services;
    if (services.isEmpty) {
      return [
        EmptyState(
          icon: Icons.content_cut,
          title: l?.tr('team_no_services') ?? 'Aucun service',
        ),
      ];
    }

    final cards = <Widget>[];
    for (final svc in services.cast<Map<String, dynamic>>()) {
      final svcName = (svc['name'] ?? svc['title'] ?? '') as String;
      final duration = svc['duration'] ?? 30;
      final category = svc['category'] ?? '';

      // Get members assigned to this service
      final assignedMembers = widget.members
          .where(
            (m) => m.isActive && (m.assignedServiceNames).contains(svcName),
          )
          .toList();

      if (assignedMembers.isEmpty) continue;

      // Get priority order from Firestore (stored in service map)
      final priorityList = List<String>.from(svc['memberPriority'] ?? []);

      // Sort members by priority: those in priorityList first (in order), then the rest
      final sortedMembers = List<TeamMemberModel>.from(assignedMembers);
      sortedMembers.sort((a, b) {
        final aIdx = priorityList.indexOf(a.id);
        final bIdx = priorityList.indexOf(b.id);
        if (aIdx >= 0 && bIdx >= 0) return aIdx.compareTo(bIdx);
        if (aIdx >= 0) return -1;
        if (bIdx >= 0) return 1;
        return 0;
      });

      cards.add(
        AppCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Service header
              Row(
                children: [
                  const IconTile(
                    Icons.content_cut,
                    bg: AppColors.greenSoft,
                    fg: AppColors.green,
                    size: 36,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          svcName,
                          style: AppText.body(15, w: FontWeight.w700),
                        ),
                        Text(
                          '$category · $duration min',
                          style: AppText.muted(12.5),
                        ),
                      ],
                    ),
                  ),
                  CountBadge(
                    sortedMembers.length,
                    bg: AppColors.greenLight,
                    fg: AppColors.greenOk,
                  ),
                ],
              ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Divider(height: 1, color: AppColors.divider),
              ),

              // Members with priority arrows
              ...sortedMembers.asMap().entries.map((entry) {
                final idx = entry.key;
                final member = entry.value;
                final isFirst = idx == 0;
                final isLast = idx == sortedMembers.length - 1;

                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      // Priority number
                      Container(
                        width: 26,
                        height: 26,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: isFirst
                              ? AppColors.greenDark
                              : AppColors.beige,
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          '${idx + 1}',
                          style: AppText.body(
                            12,
                            w: FontWeight.w800,
                            c: isFirst ? AppColors.cream : AppColors.textMuted,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      // Member name
                      Expanded(
                        child: Text(
                          member.name,
                          style: AppText.body(
                            14,
                            w: isFirst ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                      ),
                      // Up arrow
                      if (!isFirst)
                        _arrowButton(
                          Icons.keyboard_arrow_up_rounded,
                          () => _moveMember(svcName, sortedMembers, idx, -1),
                        )
                      else
                        const SizedBox(width: 36),
                      const SizedBox(width: 4),
                      // Down arrow
                      if (!isLast)
                        _arrowButton(
                          Icons.keyboard_arrow_down_rounded,
                          () => _moveMember(svcName, sortedMembers, idx, 1),
                        )
                      else
                        const SizedBox(width: 36),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
      );
    }
    return cards;
  }

  Widget _arrowButton(IconData icon, VoidCallback onTap) {
    return Material(
      color: AppColors.beige,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 36,
          height: 36,
          child: Icon(icon, size: 22, color: AppColors.greenDeep),
        ),
      ),
    );
  }

  Future<void> _moveMember(
    String serviceName,
    List<TeamMemberModel> currentOrder,
    int fromIdx,
    int direction,
  ) async {
    final toIdx = fromIdx + direction;
    if (toIdx < 0 || toIdx >= currentOrder.length) return;

    // Swap
    final temp = currentOrder[fromIdx];
    currentOrder[fromIdx] = currentOrder[toIdx];
    currentOrder[toIdx] = temp;

    final newPriority = currentOrder.map((m) => m.id).toList();

    // Update local state immediately
    final services = List<Map<String, dynamic>>.from(
      _services.map((s) => Map<String, dynamic>.from(s)),
    );

    for (final svc in services) {
      final name = (svc['name'] ?? svc['title'] ?? '') as String;
      if (name == serviceName) {
        svc['memberPriority'] = newPriority;
        break;
      }
    }

    setState(() => _localServices = services);
    _pendingPriorities[serviceName] = newPriority;

    // Don't save to Firestore here — save when leaving the view
    // to avoid stream rebuild that resets scroll position
    _hasPendingChanges = true;
  }
}
