import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../models/appointment_model.dart';
import '../models/salon_model.dart';
import '../models/team_member_model.dart';
import '../providers/auth_providers.dart';
import '../providers/owner_providers.dart';
import '../providers/team_providers.dart';
import '../services/app_localizations.dart';
import '../services/database_service.dart';
import '../models/notification_model.dart';
import 'notifications_screen.dart';
import '../widgets/country_phone_field.dart';
import '../widgets/member_avatar.dart';
import '../widgets/reschedule_appointment_sheet.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import '../widgets/free_limit.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../utils/currency_helper.dart';
import '../utils/timezone_helper.dart';

/// Light grey used for rest / past cells (maquette « Indispo »).
const Color _kRestGrey = Color(0xFFEFECE6);
const Color _kFaded = Color(0xFFB9B3A8);
const Color _kSlotDot = Color(0xFFC98A2B);

class MemberHomeScreen extends ConsumerStatefulWidget {
  const MemberHomeScreen({super.key});

  @override
  ConsumerState<MemberHomeScreen> createState() => _MemberHomeScreenState();
}

class _MemberHomeScreenState extends ConsumerState<MemberHomeScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  /// Tablet only: which appointments list the left column shows
  /// (0 = mine, 1 = whole salon). Unavailability is always on the right.
  int _tabletApptTab = 0;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(_onTabChanged);
  }

  void _onTabChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    super.dispose();
  }

  void _switchProfile() {
    // Reset providers — main.dart reacts and shows TeamProfileSelectorScreen
    ref.read(activeTeamMemberProvider.notifier).state = null;
    ref.read(profileSelectedProvider.notifier).state = false;
  }

  Future<void> _signOut() async {
    final l = AppLocalizations.of(context);
    final confirm = await showConfirm(
      context,
      icon: Icons.logout_rounded,
      title: l?.tr('home_logout_title') ?? 'Déconnexion',
      text: l?.tr('home_logout_message') ??
          'Êtes-vous sûr de vouloir vous déconnecter ?',
      confirm: l?.tr('common_disconnect') ?? 'Déconnecter',
      cancel: l?.tr('common_cancel') ?? 'Annuler',
    );
    if (confirm != true) return;
    await signOutAll(ref);
  }

  /// Web dashboard (window >= 1100, no sidebar for a member): white top
  /// bar, then appointments (left) | unavailability (right).
  Widget _buildWide({
    required TeamMemberModel member,
    required AsyncValue<SalonModel?> salonAsync,
    required bool canSwitchProfile,
    required Widget bell,
    required AppLocalizations? l,
  }) {
    final isGerant = member.role == 'gerant';

    final topBar = Container(
      height: 72,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          MouseRegion(
            cursor: canSwitchProfile
                ? SystemMouseCursors.click
                : MouseCursor.defer,
            child: GestureDetector(
              onTap: canSwitchProfile ? _switchProfile : null,
              child: MemberAvatar(
                name: member.name,
                photoUrl: member.photoUrl,
                radius: 22,
              ),
            ),
          ),
          const SizedBox(width: 14),
          // Name + role take all the free space so the actions sit at the end.
          Expanded(
            child: Row(children: [
              Flexible(
                child: Text(
                  member.name,
                  style: AppText.body(16, w: FontWeight.w800),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 12),
              Pill(
                isGerant
                    ? (l?.tr('selector_manager') ?? 'Gérant(e)')
                    : (l?.tr('selector_employee') ?? 'Employé(e)'),
                bg: isGerant ? AppColors.orangeBg : AppColors.greenLight,
                fg: isGerant ? AppColors.orangeFg : AppColors.greenOk,
              ),
              const SizedBox(width: 12),
            ]),
          ),
          if (canSwitchProfile) ...[
            OutlinedButton.icon(
              onPressed: _switchProfile,
              icon: const Icon(Icons.people_alt_outlined, size: 19),
              label: Text(l?.tr('member_profiles') ?? 'Profils'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.greenDeep,
                backgroundColor: Colors.white,
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                side: const BorderSide(color: AppColors.border),
                shape: const StadiumBorder(),
                textStyle: AppText.body(14, w: FontWeight.w700),
              ),
            ),
            const SizedBox(width: 8),
          ],
          bell,
          const SizedBox(width: 8),
          RoundIconButton(
            icon: Icons.logout_rounded,
            bg: AppColors.redBg,
            fg: AppColors.redFg,
            onTap: _signOut,
          ),
        ],
      ),
    );

    final Widget body = salonAsync.when(
      loading: () => const Center(
        child: CircularProgressIndicator(color: AppColors.green),
      ),
      error: (e, _) => Center(
        child: Text(
          (l?.tr('gerant_conges_error') ?? 'Erreur: {error}')
              .replaceAll('{error}', '$e'),
          style: AppText.muted(14),
        ),
      ),
      data: (salon) {
        if (salon == null) {
          return Center(
            child: Text(
              l?.tr('member_salon_not_found') ?? 'Salon introuvable',
              style: AppText.muted(14),
            ),
          );
        }
        final segmented = SizedBox(
          width: 300,
          child: Segmented(
            items: [
              l?.tr('member_my_appointments_tab') ?? 'Mes RDV',
              l?.tr('member_all_appointments_tab') ?? 'Tous les RDV',
            ],
            selected: _tabletApptTab,
            onSelect: (i) => setState(() => _tabletApptTab = i),
          ),
        );
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1280),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(28, 24, 28, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: 14,
                    child: _tabletApptTab == 0
                        ? _MyAppointmentsTab(
                            salon: salon,
                            member: member,
                            hPad: 0,
                            leading: segmented)
                        : _AllAppointmentsTab(
                            salonId: salon.id,
                            member: member,
                            hPad: 0,
                            leading: segmented),
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    flex: 10,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          l?.tr('unavailability_title') ??
                              'Mes Indisponibilités',
                          style: AppText.title(22),
                        ),
                        Text(
                          l?.tr('unavailability_subtitle') ??
                              'Vos jours et créneaux indisponibles',
                          style: AppText.body(13,
                              w: FontWeight.w600, c: AppColors.textMuted),
                        ),
                        const SizedBox(height: 4),
                        Expanded(
                          child: UnavailabilityTab(
                            salonId: salon.id,
                            member: member,
                            padding:
                                const EdgeInsets.only(top: 12, bottom: 32),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          topBar,
          Expanded(child: body),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Offre gratuite épuisée : bandeau rouge (sans bouton pour l'employé).
    return FreeLimitBlockedFrame(
      salon: ref.watch(ownerSalonProvider).valueOrNull,
      owner: false,
      child: _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final member = ref.watch(activeTeamMemberProvider);
    // If member is null, main.dart will have already swapped the screen.
    if (member == null) return const SizedBox.shrink();

    final salonAsync = ref.watch(ownerSalonProvider);

    // Member's synthetic notif id (same key the CF writes assignment notifs to).
    // Used instead of currentUserId, which equals the OWNER's uid in
    // profile-selector mode.
    final memberNotifId =
        'emp_${salonAsync.valueOrNull?.id ?? ''}_${member.id}';

    final l = AppLocalizations.of(context);
    final tablet = isTablet(context);
    final hPad = tablet ? 28.0 : AppSpace.screen;

    // Hide the profile switcher when the user is logged in via an
    // employee code — they have no other profile to switch to.
    final canSwitchProfile = ref.watch(employeeSessionProvider).valueOrNull == null;

    // Notifications bell with unread badge.
    // Keyed by the member's synthetic notif id (`emp_<salonId>_<memberId>`,
    // what the CF writes) — NOT currentUserId, which equals the OWNER's
    // uid when the member is in profile-selector mode. This way the member
    // sees only THEIR assignment notifs in both login modes.
    final bell = Builder(
      builder: (context) {
        // Flux mémorisé par le provider (plus recréé à chaque build).
        final unreadCount = ref
                .watch(_memberNotificationsProvider(memberNotifId))
                .valueOrNull
                ?.where((n) => !n.isRead)
                .length ??
            0;
        return RoundIconButton(
          icon: Icons.notifications_none_rounded,
          badge: unreadCount,
          onTap: () {
            Navigator.push(context, MaterialPageRoute(
              builder: (_) => NotificationsScreen(userId: memberNotifId),
            ));
          },
        );
      },
    );

    if (isWideLayout(context)) {
      return _buildWide(
        member: member,
        salonAsync: salonAsync,
        canSwitchProfile: canSwitchProfile,
        bell: bell,
        l: l,
      );
    }

    final header = _MemberHeader(
      member: member,
      onAvatarTap: canSwitchProfile ? _switchProfile : null,
      actions: [
        if (canSwitchProfile)
          Tooltip(
            message: l?.tr('member_profiles') ?? 'Profils',
            child: RoundIconButton(
              icon: Icons.people_alt_outlined,
              onTap: _switchProfile,
            ),
          ),
        bell,
        RoundIconButton(
          icon: Icons.logout_rounded,
          fg: AppColors.redFg,
          onTap: _signOut,
        ),
      ],
    );

    Widget centered(Widget child) => Center(child: child);

    final Widget body = salonAsync.when(
      loading: () => centered(
        const CircularProgressIndicator(color: AppColors.green),
      ),
      error: (e, _) => centered(Text(
        (l?.tr('gerant_conges_error') ?? 'Erreur: {error}')
            .replaceAll('{error}', '$e'),
        style: AppText.muted(14),
      )),
      data: (salon) {
        if (salon == null) {
          return centered(Text(
            l?.tr('member_salon_not_found') ?? 'Salon introuvable',
            style: AppText.muted(14),
          ));
        }
        if (tablet) {
          // Two columns: appointments (mine / salon) | unavailability.
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(hPad, 0, 0, 14),
                      child: Segmented(
                        items: [
                          l?.tr('member_my_appointments_tab') ?? 'Mes RDV',
                          l?.tr('member_all_appointments_tab') ??
                              'Tous les RDV',
                        ],
                        selected: _tabletApptTab,
                        onSelect: (i) => setState(() => _tabletApptTab = i),
                      ),
                    ),
                    Expanded(
                      child: _tabletApptTab == 0
                          ? _MyAppointmentsTab(
                              salon: salon, member: member, hPad: 0,
                              leftPad: hPad)
                          : _AllAppointmentsTab(
                              salonId: salon.id, member: member, hPad: 0,
                              leftPad: hPad),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 6,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                      child: Text(
                        l?.tr('unavailability_title') ??
                            'Mes Indisponibilités',
                        style: AppText.title(22),
                      ),
                    ),
                    Expanded(
                      child: UnavailabilityTab(
                          salonId: salon.id, member: member),
                    ),
                  ],
                ),
              ),
            ],
          );
        }
        return TabBarView(
          controller: _tabController,
          children: [
            _MyAppointmentsTab(salon: salon, member: member),
            _AllAppointmentsTab(salonId: salon.id, member: member),
            UnavailabilityTab(salonId: salon.id, member: member),
          ],
        );
      },
    );

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(hPad, tablet ? 20 : 12, hPad, 14),
              child: header,
            ),
            if (!tablet)
              Padding(
                padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 14),
                child: Segmented(
                  items: [
                    l?.tr('member_my_appointments_tab') ?? 'Mes RDV',
                    l?.tr('member_all_appointments_tab') ?? 'Tous les RDV',
                    l?.tr('member_unavailability_tab') ?? 'Indispo',
                  ],
                  selected: _tabController.index,
                  onSelect: (i) => _tabController.animateTo(i),
                ),
              ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

// ─── Member Header ────────────────────────────────────────────────────────────

class _MemberHeader extends StatelessWidget {
  const _MemberHeader({
    required this.member,
    required this.actions,
    this.onAvatarTap,
  });
  final TeamMemberModel member;
  final List<Widget> actions;
  final VoidCallback? onAvatarTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final isGerant = member.role == 'gerant';
    return Row(
      children: [
        GestureDetector(
          onTap: onAvatarTap,
          child: Container(
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppColors.cream,
              border: Border.all(color: AppColors.green, width: 1.5),
            ),
            child: MemberAvatar(
              name: member.name,
              photoUrl: member.photoUrl,
              radius: 24,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                member.name,
                style: AppText.title(23),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              Pill(
                isGerant
                    ? (l?.tr('selector_manager') ?? 'Gérant(e)')
                    : (l?.tr('selector_employee') ?? 'Employé(e)'),
                bg: isGerant ? AppColors.orangeBg : AppColors.greenLight,
                fg: isGerant ? AppColors.orangeFg : AppColors.greenOk,
                height: 22,
              ),
            ],
          ),
        ),
        for (final a in actions)
          Padding(padding: const EdgeInsets.only(left: 8), child: a),
      ],
    );
  }
}

/// Notifications du membre (`emp_<salonId>_<memberId>`), mémorisées par id.
final _memberNotificationsProvider = StreamProvider.autoDispose
    .family<List<NotificationModel>, String>(
        (ref, notifId) => DatabaseService().getNotifications(notifId));

// ─── Section split (display only) ─────────────────────────────────────────────

/// Flattens a `_chronological` list into list items with section headers:
/// "today & upcoming" then "history". Same `today` criterion as
/// `_chronological`, so the order is unchanged — only labels are inserted.
List<Object> _withSections(
    List<AppointmentModel> chronological, AppLocalizations? l, String? tz) {
  // Minuit murale du salon (dateTime = heure murale stockée en UTC).
  final today = TimezoneHelper.salonWallClockTodayStart(tz);
  final upcoming =
      chronological.where((a) => !a.dateTime.isBefore(today)).toList();
  final past = chronological.where((a) => a.dateTime.isBefore(today)).toList();
  return [
    if (upcoming.isNotEmpty) ...[
      _SectionHeader(
          l?.tr('member_section_upcoming') ?? "Aujourd'hui et à venir",
          upcoming.length),
      ...upcoming,
    ],
    if (past.isNotEmpty) ...[
      _SectionHeader(
          l?.tr('team_detail_past_rdv') ?? 'Historique', past.length),
      ...past,
    ],
  ];
}

class _SectionHeader {
  const _SectionHeader(this.label, this.count);
  final String label;
  final int count;
}

// ─── My Appointments Tab ──────────────────────────────────────────────────────

class _MyAppointmentsTab extends ConsumerWidget {
  const _MyAppointmentsTab({
    required this.salon,
    required this.member,
    this.hPad = AppSpace.screen,
    this.leftPad,
    this.leading,
  });
  final SalonModel salon;
  final TeamMemberModel member;
  final double hPad;
  final double? leftPad;

  /// Web dashboard: widget shown at the start of the toolbar row (the
  /// Mes RDV | Tous les RDV switch). Non-null = large-screen layout.
  final Widget? leading;

  void _showAddSheet(BuildContext context, WidgetRef ref) {
    if (!guardFreeLimit(context, salon)) return;
    // Web dashboard: centered dialog instead of a bottom sheet.
    if (isWideLayout(context)) {
      showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          backgroundColor: AppColors.cream,
          insetPadding: const EdgeInsets.all(24),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24)),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 600,
              maxHeight: MediaQuery.of(context).size.height * 0.9,
            ),
            child: _MemberAddAppointmentSheet(
              salon: salon,
              member: member,
              dialog: true,
              // Flux temps réel : rien à relancer.
              onCreated: () {},
            ),
          ),
        ),
      );
      return;
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.9,
        ),
        child: _MemberAddAppointmentSheet(
          salon: salon,
          member: member,
          onCreated: () {},
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appointmentsAsync = ref.watch(ownerAppointmentsRangeProvider);
    final l = AppLocalizations.of(context);
    final pad = EdgeInsets.fromLTRB(leftPad ?? hPad, 0, hPad, 0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Period selector + add button
        if (leading != null)
          Padding(
            padding: pad.copyWith(bottom: 14),
            child: Row(
              children: [
                leading!,
                const Spacer(),
                SizedBox(
                  width: 220,
                  child: _MemberPeriodChips(
                    selected: ref.watch(appointmentsPeriodProvider),
                    onSelect: (p) => ref
                        .read(appointmentsPeriodProvider.notifier)
                        .state = p,
                  ),
                ),
                const SizedBox(width: 8),
                Tooltip(
                  message: l?.tr('appointments_new_title') ??
                      'Nouveau rendez-vous',
                  child: RoundIconButton(
                    icon: Icons.add_rounded,
                    bg: AppColors.green,
                    fg: Colors.white,
                    onTap: () => _showAddSheet(context, ref),
                  ),
                ),
              ],
            ),
          )
        else
        Padding(
          padding: pad.copyWith(bottom: 12),
          child: Row(
            children: [
              Expanded(
                child: _MemberPeriodChips(
                  selected: ref.watch(appointmentsPeriodProvider),
                  onSelect: (p) =>
                      ref.read(appointmentsPeriodProvider.notifier).state = p,
                ),
              ),
              const SizedBox(width: 8),
              RoundIconButton(
                icon: Icons.add_rounded,
                bg: AppColors.green,
                fg: Colors.white,
                size: 52,
                onTap: () => _showAddSheet(context, ref),
              ),
            ],
          ),
        ),
        // Appointments list (filtered to this member)
        Expanded(
          child: appointmentsAsync.when(
            loading: () => const Center(
              child: CircularProgressIndicator(color: AppColors.green),
            ),
            error: (e, _) => Center(
                child: Text(
                    (l?.tr('gerant_conges_error') ?? 'Erreur: {error}')
                        .replaceAll('{error}', '$e'),
                    style: AppText.muted(14))),
            data: (all) {
              final tz = ref.watch(ownerSalonTimezoneProvider);
              final appointments = _chronological(
                  all.where((a) => a.assignedMemberId == member.id).toList(),
                  tz);
              if (appointments.isEmpty) {
                return _EmptyAppointments(
                  message: l?.tr('member_no_appointments_assigned') ??
                      'Aucun rendez-vous vous est assigné',
                );
              }
              final items = _withSections(appointments, l, tz);
              return ListView.builder(
                padding: pad.copyWith(bottom: 32),
                itemCount: items.length,
                itemBuilder: (ctx, i) {
                  final it = items[i];
                  if (it is _SectionHeader) {
                    return Padding(
                      padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
                      child: SectionLabel(it.label, count: it.count),
                    );
                  }
                  final a = it as AppointmentModel;
                  return _MemberAppointmentCard(
                      key: ValueKey(a.id), appointment: a, member: member);
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

// ─── All Appointments Tab ─────────────────────────────────────────────────────

class _AllAppointmentsTab extends ConsumerWidget {
  const _AllAppointmentsTab({
    required this.salonId,
    required this.member,
    this.hPad = AppSpace.screen,
    this.leftPad,
    this.leading,
  });
  final String salonId;
  final TeamMemberModel member;
  final double hPad;
  final double? leftPad;

  /// Web dashboard: widget shown at the start of the toolbar row (the
  /// Mes RDV | Tous les RDV switch). Non-null = large-screen layout.
  final Widget? leading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appointmentsAsync = ref.watch(ownerAppointmentsRangeProvider);
    final l = AppLocalizations.of(context);
    final pad = EdgeInsets.fromLTRB(leftPad ?? hPad, 0, hPad, 0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Period selector
        if (leading != null)
          Padding(
            padding: pad.copyWith(bottom: 14),
            child: Row(
              children: [
                leading!,
                const Spacer(),
                SizedBox(
                  width: 220,
                  child: _MemberPeriodChips(
                    selected: ref.watch(appointmentsPeriodProvider),
                    onSelect: (p) => ref
                        .read(appointmentsPeriodProvider.notifier)
                        .state = p,
                  ),
                ),
              ],
            ),
          )
        else
        Padding(
          padding: pad.copyWith(bottom: 12),
          child: _MemberPeriodChips(
            selected: ref.watch(appointmentsPeriodProvider),
            onSelect: (p) =>
                ref.read(appointmentsPeriodProvider.notifier).state = p,
          ),
        ),
        Expanded(
          child: appointmentsAsync.when(
            loading: () => const Center(
              child: CircularProgressIndicator(color: AppColors.green),
            ),
            error: (e, _) => Center(
                child: Text(
                    (l?.tr('gerant_conges_error') ?? 'Erreur: {error}')
                        .replaceAll('{error}', '$e'),
                    style: AppText.muted(14))),
            data: (raw) {
              final tz = ref.watch(ownerSalonTimezoneProvider);
              final appointments = _chronological(raw, tz);
              if (appointments.isEmpty) {
                return _EmptyAppointments(
                  message: l?.tr('member_no_appointments_salon') ??
                      'Aucun rendez-vous dans le salon',
                );
              }
              final items = _withSections(appointments, l, tz);
              return ListView.builder(
                padding: pad.copyWith(bottom: 32),
                itemCount: items.length,
                itemBuilder: (ctx, i) {
                  final it = items[i];
                  if (it is _SectionHeader) {
                    return Padding(
                      padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
                      child: SectionLabel(it.label, count: it.count),
                    );
                  }
                  final a = it as AppointmentModel;
                  return _MemberAppointmentCard(
                    key: ValueKey(a.id),
                    appointment: a,
                    member: member,
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

// ─── Appointment Card ─────────────────────────────────────────────────────────

class _MemberAppointmentCard extends ConsumerStatefulWidget {
  const _MemberAppointmentCard({
    super.key,
    required this.appointment,
    this.member,
  });
  final AppointmentModel appointment;
  final TeamMemberModel? member;

  @override
  ConsumerState<_MemberAppointmentCard> createState() =>
      _MemberAppointmentCardState();
}

class _MemberAppointmentCardState extends ConsumerState<_MemberAppointmentCard> {
  String _clientName = '…';
  bool _assigning = false;

  @override
  void initState() {
    super.initState();
    final a = widget.appointment;
    final storedName = a.clientName?.trim();
    if (storedName != null && storedName.isNotEmpty) {
      _clientName = storedName;
      return;
    }
    if (a.clientId == 'walk-in') {
      _clientName = ''; // libellé traduit dans build
      return;
    }
    DatabaseService().getClientName(a.clientId).then((name) {
      if (mounted) setState(() => _clientName = name);
    });
  }

  Future<void> _reschedule() async {
    final salon = ref.read(ownerSalonProvider).valueOrNull;
    final members = ref.read(ownerTeamProvider).valueOrNull ?? [];
    if (salon == null) return;
    await showRescheduleAppointmentSheet(
      context: context,
      appointment: widget.appointment,
      salon: salon,
      teamMembers: members,
    );
  }

  void _openActionSheet() {
    // Web dashboard: the sheet's only action ("Modifier l'horaire") opens
    // directly — no bottom sheet with a mouse.
    if (isWideLayout(context)) {
      _reschedule();
      return;
    }
    final l = AppLocalizations.of(context);
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (sheetCtx) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.appointment.serviceName,
                    style: AppText.title(23),
                  ),
                ),
                RoundIconButton(
                  icon: Icons.close_rounded,
                  bg: AppColors.beige,
                  size: 40,
                  onTap: () => Navigator.pop(sheetCtx),
                ),
              ],
            ),
            const SizedBox(height: 14),
            DividedList(
              children: [
                ListRow(
                  leading: const IconTile(Icons.schedule_rounded,
                      bg: AppColors.greenSoft, fg: AppColors.green),
                  title: l?.tr('appointments_reschedule') ??
                      'Modifier l\'horaire',
                  chevron: true,
                  onTap: () async {
                    Navigator.pop(sheetCtx);
                    await _reschedule();
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _selfAssign() async {
    final m = widget.member;
    if (m == null) return;
    setState(() => _assigning = true);
    try {
      await DatabaseService()
          .assignAppointment(widget.appointment.id, m.id, m.name);
      // Liste en temps réel : l'assignation remonte toute seule.
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(AppLocalizations.of(context)?.tr('common_error_retry') ?? 'Une erreur est survenue. Réessayez.'),
              backgroundColor: AppColors.redFg,
              behavior: SnackBarBehavior.floating),
        );
      }
    } finally {
      if (mounted) setState(() => _assigning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final a = widget.appointment;
    final timeStr = DateFormat('HH:mm').format(a.dateTime);
    final dateStr = DateFormat('EEE d MMM', Localizations.localeOf(context).languageCode).format(a.dateTime);
    final currency =
        ref.watch(ownerSalonProvider).valueOrNull?.currency ?? 'MAD';

    final (statusLabel, statusBg, statusFg) = switch (a.status) {
      'completed' => (
          l?.tr('appointments_status_completed') ?? 'Terminé',
          AppColors.greenLight,
          AppColors.greenOk
        ),
      'cancelled' => (
          l?.tr('appointments_status_cancelled') ?? 'Annulé',
          AppColors.redBg,
          AppColors.redFg
        ),
      'no_show' => (
          l?.tr('appointments_status_no_show') ?? 'Absent',
          AppColors.orangeBg,
          AppColors.orangeFg
        ),
      _ => (
          l?.tr('appointments_status_upcoming') ?? 'À venir',
          AppColors.blueBg,
          AppColors.blueFg
        ),
    };

    // Payment badge (from the appointment's own Stripe status).
    final pay = switch (a.paymentStatus) {
      'paid' => (
          l?.tr('appt_paid_badge') ?? 'Payé',
          AppColors.greenLight,
          AppColors.greenOk
        ),
      'deposit_paid' => (
          l?.tr('appt_deposit_badge') ?? 'Acompte',
          AppColors.amberBg,
          AppColors.amberFg
        ),
      _ => null,
    };

    final canAssign = widget.member != null &&
        a.status == 'upcoming' &&
        a.assignedMemberId == null;
    // A member only moves their OWN bookings (or unassigned ones) — not a
    // colleague's from the "all appointments" tab.
    final canReschedule = a.status == 'upcoming' &&
        (a.assignedMemberId == null ||
            a.assignedMemberId == widget.member?.id);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        onTap: canReschedule ? _openActionSheet : null,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(timeStr, style: AppText.body(17, w: FontWeight.w800)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    dateStr,
                    style: AppText.body(12.5,
                        w: FontWeight.w600, c: AppColors.textMuted),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Pill(statusLabel, bg: statusBg, fg: statusFg, dot: true),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              a.serviceName,
              style: AppText.body(15, w: FontWeight.w700),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (a.selectedOptions != null && a.selectedOptions!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  a.selectedOptions!.join(' · '),
                  style: AppText.body(12,
                      w: FontWeight.w600, c: AppColors.plumFg),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            if (a.selectedDesignUrl != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.network(
                        a.selectedDesignThumbnail ?? a.selectedDesignUrl!,
                        height: 44,
                        width: 64,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox.shrink()),
                  ),
                ),
              ),
            const SizedBox(height: 2),
            Text(
                _clientName.isNotEmpty
                    ? _clientName
                    : widget.appointment.clientId == 'walk-in'
                        ? (l?.tr('appointments_walk_in_client') ??
                            'Client sans compte')
                        : (l?.tr('agenda_client') ?? 'Client'),
                style: AppText.muted(13)),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Divider(height: 1, color: AppColors.divider),
            ),
            Row(
              children: [
                if (a.assignedMemberName != null) ...[
                  Avatar(a.assignedMemberName!, size: 26),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      a.assignedMemberName!,
                      style: AppText.body(13, w: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ] else
                  Expanded(
                    child: Text(
                      l?.tr('agenda_unassigned') ?? 'Non assigné',
                      style: AppText.body(13,
                          w: FontWeight.w600, c: AppColors.orangeFg),
                    ),
                  ),
                if (canAssign) ...[
                  _assigning
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              color: AppColors.green, strokeWidth: 2),
                        )
                      // Bounded width: the button's inner Row uses a
                      // Flexible label, which needs a finite max width.
                      : ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 150),
                          child: PrimaryButton(
                            l?.tr('member_self_assign') ?? 'S\'assigner',
                            height: 34,
                            expand: false,
                            onTap: _selfAssign,
                          ),
                        ),
                  const SizedBox(width: 8),
                ],
                if (pay != null) ...[
                  Pill(pay.$1, bg: pay.$2, fg: pay.$3),
                  const SizedBox(width: 8),
                ],
                Text(CurrencyHelper.format(a.price, currency),
                    style: AppText.display(17)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Empty state ──────────────────────────────────────────────────────────────

class _EmptyAppointments extends StatelessWidget {
  const _EmptyAppointments({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.calendar_month_outlined,
      title: message,
      boxed: false,
    );
  }
}

// ─── Unavailability / Indisponibilités Tab ───────────────────────────────────

class UnavailabilityTab extends ConsumerStatefulWidget {
  const UnavailabilityTab(
      {super.key, required this.salonId, required this.member, this.padding});
  final String salonId;
  final TeamMemberModel member;

  /// Overrides the default outer padding (web dashboard frames the tab
  /// itself and wants no horizontal gutter).
  final EdgeInsetsGeometry? padding;

  @override
  ConsumerState<UnavailabilityTab> createState() => _UnavailabilityTabState();
}

class _UnavailabilityTabState extends ConsumerState<UnavailabilityTab>
    with AutomaticKeepAliveClientMixin {
  late DateTime _focusedMonth;
  late Set<String> _unavailable; // ISO date strings "yyyy-MM-dd"
  late Map<String, List<String>> _unavailableSlots; // {"2026-03-10": ["09:00-10:00"]}
  bool _saving = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    // Initial focused month uses device TZ — the salon doc isn't loaded
    // yet in initState. The post-frame callback re-anchors to the
    // salon's wall-clock month once Riverpod has the data, which is the
    // convention the web booking.js + Cloud Functions use when reading
    // these ISO date keys. Cheap no-op when device TZ == salon TZ.
    final now = DateTime.now();
    _focusedMonth = DateTime(now.year, now.month);
    _unavailable = Set<String>.from(widget.member.unavailableDates);
    _unavailableSlots = Map<String, List<String>>.from(
      widget.member.unavailableSlots.map((k, v) => MapEntry(k, List<String>.from(v))),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final tz = ref.read(ownerSalonProvider).valueOrNull?.timezone;
      if (tz == null) return;
      final tzNow = TimezoneHelper.salonWallClockNow(tz);
      if (tzNow.year != _focusedMonth.year || tzNow.month != _focusedMonth.month) {
        setState(() => _focusedMonth = DateTime(tzNow.year, tzNow.month));
      }
    });
  }

  String _isoDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Salon-TZ "now" — keys written here must match what the web/CF side
  /// reads via `getUTCDate()` / `toISOString().slice(0,10)` on the
  /// wall-clock-UTC appointment.dateTime. Falls back to device TZ only
  /// when the salon document hasn't loaded yet (very brief startup).
  DateTime _salonNow() {
    final tz = ref.read(ownerSalonProvider).valueOrNull?.timezone;
    return tz == null ? DateTime.now() : TimezoneHelper.salonWallClockNow(tz);
  }

  String _todayKey() => _isoDate(_salonNow());

  bool get _isTodayFullyUnavailable => _unavailable.contains(_todayKey());

  late List<int> _recurringDaysOff = List<int>.from(widget.member.recurringDaysOff);

  Future<void> _toggleRecurringDay(int weekday, bool isOff) async {
    // Turning a weekday OFF: refuse if upcoming RDV already
    // fall on that weekday (they would silently stay booked).
    if (!isOff) {
      try {
        final upcoming = await DatabaseService()
            .getUpcomingAppointmentsForMember(
                widget.salonId, widget.member.id);
        final clash = upcoming
            .where((a) => a.dateTime.weekday == weekday)
            .length;
        if (clash > 0) {
          if (!mounted) return;
          final l = AppLocalizations.of(context);
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text((l?.tr('appointments_error_appointments_on_day') ??
                    'Impossible : vous avez {count} rendez-vous ce jour')
                .replaceAll('{count}', '$clash')),
            backgroundColor: AppColors.redFg,
            behavior: SnackBarBehavior.floating,
          ));
          return;
        }
      } catch (_) {}
    }
    final previous = List<int>.from(_recurringDaysOff);
    setState(() {
      if (isOff) {
        _recurringDaysOff.remove(weekday);
      } else {
        _recurringDaysOff.add(weekday);
      }
    });
    // Save to Firestore
    try {
      await FirebaseFirestore.instance
          .collection('salons')
          .doc(widget.salonId)
          .collection('teamMembers')
          .doc(widget.member.id)
          .update({'recurringDaysOff': _recurringDaysOff});
      _syncProvider(null, null, recurringDaysOff: List<int>.from(_recurringDaysOff));
    } catch (e) {
      debugPrint('Error saving recurring days off: $e');
      // Roll the UI back — it showed a day off that wasn't saved.
      if (mounted) setState(() => _recurringDaysOff = previous);
    }
  }

  Widget _cardHeader({
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? trailing,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        IconTile(icon,
            bg: AppColors.greenSoft, fg: AppColors.green, size: 34, radius: 11),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: AppText.body(15, w: FontWeight.w700)),
              if (subtitle != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(subtitle, style: AppText.muted(12.5)),
                ),
            ],
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 8), trailing],
      ],
    );
  }

  Widget _buildRecurringDaysOff() {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final dayLabels = locale == 'fr'
        ? ['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim']
        : ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardHeader(
            icon: Icons.event_repeat_rounded,
            title: l?.tr('unavailability_recurring_days') ??
                'Jours de repos hebdomadaires',
            subtitle: l?.tr('unavailability_recurring_subtitle') ??
                'Sélectionnez vos jours de repos fixes chaque semaine',
          ),
          const SizedBox(height: 14),
          Row(
            children: List.generate(7, (i) {
              final weekday = i + 1; // 1=Mon ... 7=Sun
              final isOff = _recurringDaysOff.contains(weekday);
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2.5),
                  child: Material(
                    color: isOff ? AppColors.greenDark : AppColors.beige,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: _saving
                          ? null
                          : () => _toggleRecurringDay(weekday, isOff),
                      child: SizedBox(
                        height: 44,
                        child: Center(
                          child: Text(
                            dayLabels[i],
                            maxLines: 1,
                            overflow: TextOverflow.clip,
                            style: AppText.body(12.5,
                                w: FontWeight.w700,
                                c: isOff
                                    ? AppColors.cream
                                    : AppColors.greenDeep),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  /// Generate hour labels from 8h to 22h
  List<int> get _morningHours => [8, 9, 10, 11, 12];
  List<int> get _afternoonHours => [13, 14, 15, 16, 17, 18, 19, 20, 21];

  bool _isHourUnavailable(int hour) {
    final key = _todayKey();
    final slots = _unavailableSlots[key] ?? [];
    final hStr = '${hour.toString().padLeft(2, '0')}:00-${(hour + 1).toString().padLeft(2, '0')}:00';
    return slots.contains(hStr);
  }

  Future<void> _toggleHour(int hour) async {
    final key = _todayKey();
    final hStr = '${hour.toString().padLeft(2, '0')}:00-${(hour + 1).toString().padLeft(2, '0')}:00';
    final updatedSlots = Map<String, List<String>>.from(_unavailableSlots);
    final list = List<String>.from(updatedSlots[key] ?? []);

    if (list.contains(hStr)) {
      list.remove(hStr);
    } else {
      // Check for appointments in this hour
      final now = _salonNow();
      final slotStart = DateTime.utc(now.year, now.month, now.day, hour, 0);
      final slotEnd = DateTime.utc(now.year, now.month, now.day, hour + 1, 0);
      final appointments = await DatabaseService()
          .getAppointmentsForMemberOnDate(
              widget.salonId, widget.member.id, slotStart, slotEnd);
      if (appointments.isNotEmpty && mounted) {
        final l = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              (l?.tr('appointments_error_appointment_at_hour') ?? 'Impossible : vous avez un rendez-vous à {hour}h').replaceAll('{hour}', '$hour'),
              style: AppText.body(14, w: FontWeight.w600, c: Colors.white),
            ),
            backgroundColor: AppColors.redFg,
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
      list.add(hStr);
      list.sort();
    }

    if (list.isEmpty) {
      updatedSlots.remove(key);
    } else {
      updatedSlots[key] = list;
    }

    setState(() {
      _unavailableSlots = updatedSlots;
      _saving = true;
    });
    try {
      await DatabaseService()
          .setUnavailableSlots(widget.salonId, widget.member.id, updatedSlots);
      _syncProvider(null, updatedSlots);
    } catch (_) {
      _revertState();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggleDay(DateTime day) async {
    final key = _isoDate(day);
    final updated = Set<String>.from(_unavailable);
    if (updated.contains(key)) {
      updated.remove(key);
    } else {
      // Check if member has appointments on this day before marking unavailable
      final dayStart = DateTime.utc(day.year, day.month, day.day);
      final dayEnd = dayStart.add(const Duration(days: 1));
      final appointments = await DatabaseService()
          .getAppointmentsForMemberOnDate(
              widget.salonId, widget.member.id, dayStart, dayEnd);
      if (appointments.isNotEmpty && mounted) {
        final l = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              (l?.tr('appointments_error_appointments_on_day') ?? 'Impossible : vous avez {count} rendez-vous ce jour').replaceAll('{count}', '${appointments.length}'),
              style: AppText.body(14, w: FontWeight.w600, c: Colors.white),
            ),
            backgroundColor: AppColors.redFg,
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
      updated.add(key);
    }
    // Clear hourly slots for this day when toggling full day
    final updatedSlots = Map<String, List<String>>.from(_unavailableSlots);
    updatedSlots.remove(key);
    setState(() {
      _unavailable = updated;
      _unavailableSlots = updatedSlots;
      _saving = true;
    });
    try {
      await Future.wait([
        DatabaseService().setUnavailableDates(
            widget.salonId, widget.member.id, updated.toList()),
        DatabaseService().setUnavailableSlots(
            widget.salonId, widget.member.id, updatedSlots),
      ]);
      _syncProvider(updated, updatedSlots);
    } catch (_) {
      _revertState();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _syncProvider(Set<String>? dates, Map<String, List<String>>? slots, {List<int>? recurringDaysOff}) {
    if (!mounted) return;
    final current = ref.read(activeTeamMemberProvider);
    // Only mirror into the active-profile cache when editing ONESELF (the
    // owner can now edit any member's unavailability from the team sheet).
    if (current != null && current.id == widget.member.id) {
      ref.read(activeTeamMemberProvider.notifier).state = current.copyWith(
        unavailableDates: dates?.toList() ?? current.unavailableDates,
        unavailableSlots: slots ?? current.unavailableSlots,
        recurringDaysOff: recurringDaysOff ?? current.recurringDaysOff,
      );
    }
  }

  void _revertState() {
    if (mounted) {
      setState(() {
        _unavailable = Set<String>.from(widget.member.unavailableDates);
        _unavailableSlots = Map<String, List<String>>.from(
          widget.member.unavailableSlots.map((k, v) => MapEntry(k, List<String>.from(v))),
        );
      });
    }
  }

  void _prevMonth() => setState(() {
        _focusedMonth =
            DateTime(_focusedMonth.year, _focusedMonth.month - 1);
      });

  void _nextMonth() => setState(() {
        _focusedMonth =
            DateTime(_focusedMonth.year, _focusedMonth.month + 1);
      });

  Widget _buildHourChip(int hour) {
    final isUnavail = _isHourUnavailable(hour);
    final now = DateTime.now();
    final isPast = hour <= now.hour;
    final fg = isUnavail
        ? AppColors.redFg
        : isPast
            ? _kFaded
            : AppColors.greenDeep;
    return GestureDetector(
      onTap: (isPast || _isTodayFullyUnavailable) ? null : () => _toggleHour(hour),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isUnavail
              ? AppColors.redBg
              : isPast
                  ? _kRestGrey
                  : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: isUnavail || isPast
              ? null
              : Border.all(color: AppColors.border),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (isUnavail)
              const Padding(
                padding: EdgeInsets.only(right: 4),
                child: Icon(Icons.lock_outline, size: 11, color: AppColors.redFg),
              ),
            Text(
              '${hour.toString().padLeft(2, '0')}:00',
              style: AppText.body(13.5, w: FontWeight.w700, c: fg),
            ),
          ],
        ),
      ),
    );
  }

  Widget _hourGrid(List<int> hours, int columns) => GridView.count(
        crossAxisCount: columns,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 1.9,
        children: hours.map(_buildHourChip).toList(),
      );

  Widget _buildTodayCard(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tablet = isTablet(context);
    final cols = tablet ? 5 : 4;
    final tzNow = _salonNow();
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardHeader(
            icon: Icons.schedule_rounded,
            title: (l?.tr('unavailability_today') ?? "Aujourd'hui — {date}")
                .replaceAll(
                    '{date}',
                    DateFormat('d MMMM',
                            Localizations.localeOf(context).languageCode)
                        .format(DateTime.now())),
            subtitle: l?.tr('unavailability_today_subtitle') ??
                'Touchez une heure pour vous marquer indisponible (créneaux du jour)',
            trailing: _saving
                ? const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: AppColors.green),
                    ),
                  )
                : null,
          ),
          const SizedBox(height: 12),
          // Full-day shortcut for today — same action as tapping today in
          // the calendar below (`_toggleDay`, with its conflict check).
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.beige,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    l?.tr('unavailability_full_day_toggle') ??
                        'Journée entière',
                    style: AppText.body(13.5, w: FontWeight.w700),
                  ),
                ),
                AppToggle(
                  value: _isTodayFullyUnavailable,
                  activeColor: AppColors.redFg,
                  onChanged: (_) {
                    if (_saving) return;
                    _toggleDay(DateTime(tzNow.year, tzNow.month, tzNow.day));
                  },
                ),
              ],
            ),
          ),
          if (_isTodayFullyUnavailable) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.redBg,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  const Icon(Icons.block_rounded,
                      size: 16, color: AppColors.redFg),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l?.tr('unavailability_full_day') ??
                          'Journée entière indisponible',
                      style: AppText.body(13,
                          w: FontWeight.w700, c: AppColors.redFg),
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            const SizedBox(height: 14),
            Text(
              (l?.tr('unavailability_morning') ?? 'Matin').toUpperCase(),
              style: AppText.label(c: AppColors.textMuted),
            ),
            const SizedBox(height: 8),
            _hourGrid(_morningHours, cols),
            const SizedBox(height: 14),
            Text(
              (l?.tr('unavailability_afternoon') ?? 'Après-midi')
                  .toUpperCase(),
              style: AppText.label(c: AppColors.textMuted),
            ),
            const SizedBox(height: 8),
            _hourGrid(_afternoonHours, cols),
          ],
        ],
      ),
    );
  }

  Widget _buildCalendarCard(BuildContext context) {
    final l = AppLocalizations.of(context);
    final loc = Localizations.localeOf(context).languageCode;
    final rawMonth = DateFormat('MMMM yyyy', loc).format(_focusedMonth);
    final monthLabel = rawMonth.isEmpty
        ? rawMonth
        : rawMonth[0].toUpperCase() + rawMonth.substring(1);

    // Build grid of days
    final firstDay = DateTime(_focusedMonth.year, _focusedMonth.month, 1);
    final startOffset = (firstDay.weekday - 1) % 7;
    final daysInMonth =
        DateTime(_focusedMonth.year, _focusedMonth.month + 1, 0).day;
    final tzNow = _salonNow();
    final todayKey = _todayKey();
    final todayStart = DateTime(tzNow.year, tzNow.month, tzNow.day);

    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardHeader(
            icon: Icons.calendar_month_rounded,
            title: l?.tr('unavailability_calendar_title') ??
                'Indisponibilités par jour',
            subtitle: l?.tr('unavailability_calendar_subtitle') ??
                'Touchez un jour pour le marquer indisponible (journée entière)',
          ),
          const SizedBox(height: 14),
          // Month navigation
          Row(
            children: [
              Expanded(
                child: Text(monthLabel,
                    style: AppText.body(16, w: FontWeight.w700)),
              ),
              RoundIconButton(
                icon: Icons.chevron_left_rounded,
                bg: AppColors.beige,
                size: 40,
                onTap: _prevMonth,
              ),
              const SizedBox(width: 6),
              RoundIconButton(
                icon: Icons.chevron_right_rounded,
                bg: AppColors.beige,
                size: 40,
                onTap: _nextMonth,
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Weekday headers
          Row(
            children: (loc == 'fr'
                    ? ['L', 'M', 'M', 'J', 'V', 'S', 'D']
                    : ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
                .map((d) => Expanded(
                      child: Center(
                        child: Text(
                          d,
                          style: AppText.body(11.5,
                              w: FontWeight.w700, c: AppColors.textMuted),
                        ),
                      ),
                    ))
                .toList(),
          ),
          const SizedBox(height: 6),

          // Days grid
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              mainAxisSpacing: 2,
              crossAxisSpacing: 2,
              childAspectRatio: 1,
            ),
            itemCount: startOffset + daysInMonth,
            itemBuilder: (ctx, index) {
              if (index < startOffset) return const SizedBox();
              final day = index - startOffset + 1;
              final date =
                  DateTime(_focusedMonth.year, _focusedMonth.month, day);
              final key = _isoDate(date);
              final isUnavailable = _unavailable.contains(key);
              final isToday = todayKey == key;
              final isPast = date.isBefore(todayStart);
              // Display only: weekly rest day / day with blocked hours.
              final isRest = _recurringDaysOff.contains(date.weekday);
              final hasSlots =
                  !isUnavailable && (_unavailableSlots[key]?.isNotEmpty ?? false);

              final Color? bg = isUnavailable
                  ? AppColors.redBg
                  : (isRest && !isPast)
                      ? _kRestGrey
                      : null;
              final Color fg = isUnavailable
                  ? AppColors.redFg
                  : isPast
                      ? _kFaded
                      : isRest
                          ? const Color(0xFF8C887F)
                          : AppColors.greenDeep;

              return GestureDetector(
                onTap: isPast ? null : () => _toggleDay(date),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  margin: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: bg,
                    shape: BoxShape.circle,
                    border: isToday && !isUnavailable
                        ? Border.all(color: AppColors.green, width: 2)
                        : null,
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Text(
                        '$day',
                        style: AppText.body(13.5,
                            w: isToday || isUnavailable
                                ? FontWeight.w700
                                : FontWeight.w500,
                            c: fg),
                      ),
                      if (hasSlots)
                        Positioned(
                          bottom: 4,
                          child: Container(
                            width: 5,
                            height: 5,
                            decoration: const BoxDecoration(
                                color: _kSlotDot, shape: BoxShape.circle),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Divider(height: 1, color: AppColors.divider),
          ),
          // Legend
          Wrap(
            spacing: 14,
            runSpacing: 8,
            children: [
              _LegendDot(
                  color: AppColors.redBg,
                  label: l?.tr('unavailability_legend_unavailable') ??
                      'Indisponible'),
              _LegendDot(
                  color: Colors.white,
                  border: AppColors.border,
                  dot: true,
                  label: l?.tr('unavailability_legend_blocked_slots') ??
                      'Créneaux bloqués'),
              _LegendDot(
                  color: _kRestGrey,
                  label: l?.tr('unavailability_legend_rest') ?? 'Repos'),
              _LegendDot(
                  color: Colors.white,
                  border: AppColors.green,
                  label: l?.tr('unavailability_legend_today') ??
                      "Aujourd'hui"),
              _LegendDot(
                  color: Colors.white,
                  border: AppColors.border,
                  faded: true,
                  label: l?.tr('unavailability_legend_past') ?? 'Passé'),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // required by AutomaticKeepAliveClientMixin
    final l = AppLocalizations.of(context);
    final unavailableThisMonth = _unavailable
        .where((d) {
          final dt = DateTime.parse(d);
          return dt.year == _focusedMonth.year &&
              dt.month == _focusedMonth.month;
        })
        .length;

    final info = InfoBox(
      text: l?.tr('unavailability_info') ??
          'Marquez vos indisponibilités par heure (aujourd\'hui) ou par jour entier (calendrier).',
      bg: AppColors.amberBg,
      fg: AppColors.amberFg,
    );

    final summary = unavailableThisMonth > 0
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.redBg,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                const Icon(Icons.event_busy_outlined,
                    size: 18, color: AppColors.redFg),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    (l?.tr('unavailability_days_count') ??
                            '{count} jour{plural} indisponible{plural} ce mois-ci')
                        .replaceAll('{count}', '$unavailableThisMonth')
                        .replaceAll(
                            '{plural}', unavailableThisMonth > 1 ? 's' : ''),
                    style: AppText.body(13.5,
                        w: FontWeight.w700, c: AppColors.redFg),
                  ),
                ),
              ],
            ),
          )
        : null;

    const gap = SizedBox(height: 16);

    return ColoredBox(
      color: AppColors.cream,
      child: LayoutBuilder(builder: (context, constraints) {
        final wide = constraints.maxWidth >= 760;
        final hPad = isTablet(context) ? 24.0 : AppSpace.screen;
        if (wide) {
          // Tablet / wide pane: two columns.
          return SingleChildScrollView(
            padding: widget.padding ?? EdgeInsets.fromLTRB(hPad, 16, hPad, 40),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      info,
                      gap,
                      _buildRecurringDaysOff(),
                      gap,
                      _buildTodayCard(context),
                    ],
                  ),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildCalendarCard(context),
                      if (summary != null) ...[gap, summary],
                    ],
                  ),
                ),
              ],
            ),
          );
        }
        return SingleChildScrollView(
          padding: widget.padding ?? EdgeInsets.fromLTRB(hPad, 12, hPad, 40),
          child: MaxWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                info,
                gap,
                _buildRecurringDaysOff(),
                gap,
                _buildTodayCard(context),
                gap,
                _buildCalendarCard(context),
                if (summary != null) ...[gap, summary],
              ],
            ),
          ),
        );
      }),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({
    required this.color,
    required this.label,
    this.border,
    this.dot = false,
    this.faded = false,
  });
  final Color color;
  final String label;
  final Color? border;
  final bool dot;
  final bool faded;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: border != null
                ? Border.all(color: border!, width: 1.5)
                : null,
          ),
          child: dot
              ? Center(
                  child: Container(
                    width: 5,
                    height: 5,
                    decoration: const BoxDecoration(
                        color: _kSlotDot, shape: BoxShape.circle),
                  ),
                )
              : faded
                  ? Center(
                      child: Text('1',
                          style: AppText.body(7, w: FontWeight.w700, c: _kFaded)),
                    )
                  : null,
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: AppText.body(11.5,
              w: FontWeight.w600, c: const Color(0xFF5E6B57)),
        ),
      ],
    );
  }
}

// ─── Member Add Appointment Sheet ────────────────────────────────────────────

class _MemberAddAppointmentSheet extends StatefulWidget {
  const _MemberAddAppointmentSheet({
    required this.salon,
    required this.member,
    required this.onCreated,
    this.dialog = false,
  });
  final SalonModel salon;
  final TeamMemberModel member;
  final VoidCallback onCreated;

  /// Shown in a centered dialog (web dashboard): no drag handle, a close
  /// button next to the title, slot / category rows wrap.
  final bool dialog;

  @override
  State<_MemberAddAppointmentSheet> createState() =>
      _MemberAddAppointmentSheetState();
}

class _MemberAddAppointmentSheetState
    extends State<_MemberAddAppointmentSheet> {
  static const _dayKeys = [
    'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche',
  ];

  final _clientNameCtrl = TextEditingController();
  /// E.164 phone for the client — fed to the appointment so the CF
  /// `onNewAppointment` can WhatsApp the booking confirmation (same
  /// flow as owner-created appointments).
  String? _clientWhatsappE164;
  final List<Map<String, dynamic>> _selectedServices = [];
  Map<String, dynamic>? _selectedService;
  Map<String, dynamic>? _selectedPack;
  // Anchored to salon TZ in `initState` so the date picker and the
  // member's unavailability lookup agree on what "today" means.
  late DateTime _selectedDate;
  TimeOfDay _selectedTime = TimeOfDay.now();
  bool _loading = false;
  List<AppointmentModel> _existingAppointments = [];
  String? _activeServiceCategory;
  bool _showAllServices = false;

  bool get _isMultiService => _selectedServices.length > 1;

  /// Services assigned to this member only.
  List<Map<String, dynamic>> get _memberServices {
    final assigned = widget.member.assignedServiceNames;
    return widget.salon.services
        .where((s) => s['visibleTo'] == null && assigned.contains(s['name'] as String? ?? ''))
        .cast<Map<String, dynamic>>()
        .toList();
  }

  List<String> get _serviceCategories {
    final seen = <String>{};
    final cats = <String>[];
    for (final s in _memberServices) {
      final cat = s['category'] as String?;
      if (cat != null && cat.isNotEmpty && seen.add(cat)) cats.add(cat);
    }
    return cats;
  }

  List<Map<String, dynamic>> get _filteredServices {
    final all = _activeServiceCategory == null
        ? _memberServices
        : _memberServices.where((s) => s['category'] == _activeServiceCategory).toList();
    if (_selectedServices.isNotEmpty) {
      all.sort((a, b) {
        final aName = a['name'] ?? a['title'] ?? '';
        final bName = b['name'] ?? b['title'] ?? '';
        final aSelected = _selectedServices.any((s) => (s['name'] ?? s['title'] ?? '') == aName) ? 0 : 1;
        final bSelected = _selectedServices.any((s) => (s['name'] ?? s['title'] ?? '') == bName) ? 0 : 1;
        return aSelected.compareTo(bSelected);
      });
    }
    return all;
  }

  int get _totalDuration => _selectedServices.fold<int>(
    0, (acc, s) => acc + ((s['duration'] as int?) ?? 30),
  );

  double get _totalPrice => _selectedServices.fold<double>(
    0.0, (acc, s) => acc + ((s['price'] as num?)?.toDouble() ?? 0.0),
  );

  void _toggleService(Map<String, dynamic> service) {
    final svcName = service['name'] ?? service['title'] ?? '';
    final isSelected = _selectedServices.any(
      (s) => (s['name'] ?? s['title'] ?? '') == svcName,
    );
    if (!isSelected && _selectedServices.length >= 5) {
      final l = AppLocalizations.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l?.tr('booking_max_services') ??
              'Maximum 5 prestations par réservation. Merci de créer une seconde réservation pour plus.'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }
    setState(() {
      if (isSelected) {
        _selectedServices.removeWhere((s) => (s['name'] ?? s['title'] ?? '') == svcName);
      } else {
        _selectedServices.add(service);
        _selectedPack = null;
      }
      _selectedService = _selectedServices.isNotEmpty ? _selectedServices.first : null;
    });
  }

  /// Packs where ALL services are assigned to this member.
  List<Map<String, dynamic>> get _memberPacks {
    final assigned = widget.member.assignedServiceNames;
    return widget.salon.servicePacks.where((pack) {
      final packServices = List<String>.from(pack['services'] ?? []);
      return packServices.isNotEmpty && packServices.every((s) => assigned.contains(s));
    }).toList();
  }

  @override
  void initState() {
    super.initState();
    _selectedDate = TimezoneHelper.salonWallClockNow(widget.salon.timezone);
    _snapTimeToOpenHours();
    _loadAppointments();
  }

  Future<void> _loadAppointments() async {
    try {
      final appts = await DatabaseService()
          .getSalonAppointmentsForDate(widget.salon.id, _selectedDate);
      if (mounted) setState(() => _existingAppointments = appts);
    } catch (_) {}
  }

  int get _effectiveDuration {
    if (_selectedPack != null) {
      final packSvcNames = List<String>.from(_selectedPack!['services'] ?? []);
      int total = 0;
      for (final sName in packSvcNames) {
        final svc = widget.salon.services.cast<Map<String, dynamic>>().firstWhere(
          (s) => (s['name'] ?? s['title']) == sName,
          orElse: () => <String, dynamic>{},
        );
        total += ((svc['duration'] ?? 30) as int);
      }
      return total;
    }
    if (_selectedServices.length >= 2) return _totalDuration;
    return (_selectedService?['duration'] as int?) ?? 30;
  }

  bool _isSlotBlocked(String timeStr) {
    if (_selectedService == null && _selectedServices.isEmpty) return false;
    final parts = timeStr.split(':');
    final h = int.parse(parts[0]);
    final m = int.parse(parts[1]);
    final duration = _effectiveDuration;
    // Wall-clock-UTC to match `appt.dateTime` storage convention.
    final slotStart = DateTime.utc(_selectedDate.year, _selectedDate.month, _selectedDate.day, h, m);
    final slotEnd = slotStart.add(Duration(minutes: duration));

    // Member unavailable (full day)
    if (_isMemberUnavailable(_selectedDate)) return true;

    // Member unavailable (time slot)
    if (_isMemberUnavailableAtTime(_selectedDate, TimeOfDay(hour: h, minute: m), duration)) return true;

    // Existing appointments — all operands wall-clock-UTC.
    for (final appt in _existingAppointments) {
      if (appt.assignedMemberId != widget.member.id) continue;
      final apptStart = appt.dateTime;
      final apptEnd = apptStart.add(Duration(minutes: appt.durationMinutes));
      if (slotStart.isBefore(apptEnd) && slotEnd.isAfter(apptStart)) return true;
    }
    return false;
  }

  @override
  void dispose() {
    _clientNameCtrl.dispose();
    super.dispose();
  }

  Map<String, dynamic>? _getHoursForDate(DateTime date) {
    // Salon-wide closure overrides weekly hours (no slots, unselectable).
    if (widget.salon.isClosedOnDate(date)) return null;
    final dayKey = _dayKeys[date.weekday - 1];
    return widget.salon.workingHours[dayKey] as Map<String, dynamic>?;
  }

  bool _isDayOpen(DateTime date) {
    final data = _getHoursForDate(date);
    return data?['isOpen'] == true;
  }

  String _isoDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  bool _isMemberUnavailable(DateTime date) {
    return widget.member.unavailableDates.contains(_isoDate(date));
  }

  bool _isMemberUnavailableAtTime(DateTime date, TimeOfDay time, int durationMin) {
    final iso = _isoDate(date);
    final slots = widget.member.unavailableSlots[iso] ?? [];
    if (slots.isEmpty) return false;
    final startMin = time.hour * 60 + time.minute;
    final endMin = startMin + durationMin;
    for (final slot in slots) {
      final parts = slot.split('-');
      if (parts.length != 2) continue;
      final sMin = _timeStrToMin(parts[0]);
      final eMin = _timeStrToMin(parts[1]);
      if (startMin < eMin && endMin > sMin) return true;
    }
    return false;
  }

  int _timeStrToMin(String t) {
    final p = t.split(':');
    return int.parse(p[0]) * 60 + int.parse(p[1]);
  }

  TimeOfDay _parseTime(String time) {
    final parts = time.split(':');
    return TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1]));
  }

  void _snapTimeToOpenHours() {
    final data = _getHoursForDate(_selectedDate);
    if (data == null || data['isOpen'] != true) return;
    final open = _parseTime(data['open'] as String);
    final close = _parseTime(data['close'] as String);
    final t = _selectedTime;
    final tMin = t.hour * 60 + t.minute;
    final openMin = open.hour * 60 + open.minute;
    final closeMin = close.hour * 60 + close.minute;
    if (tMin < openMin || tMin >= closeMin) {
      _selectedTime = open;
    }
  }

  /// Same TZ caveat as OwnerAddAppointmentSheet — filter past slots
  /// against the SALON's wall clock, not the device's, so an emulator/
  /// traveler whose TZ lags the salon doesn't see past slots offered
  /// as bookable. See `reference_wall_clock_utc_convention.md`.
  List<String> _generateTimeSlots() {
    final data = _getHoursForDate(_selectedDate);
    if (data == null || data['isOpen'] != true) return [];
    final open = _parseTime(data['open'] as String);
    final close = _parseTime(data['close'] as String);
    final openMin = open.hour * 60 + open.minute;
    final closeMin = close.hour * 60 + close.minute;
    final slots = <String>[];
    final salonNow = TimezoneHelper.salonWallClockNow(widget.salon.timezone);
    final isToday = _selectedDate.year == salonNow.year &&
        _selectedDate.month == salonNow.month &&
        _selectedDate.day == salonNow.day;
    final nowMin = salonNow.hour * 60 + salonNow.minute;
    for (int m = openMin; m < closeMin; m += 30) {
      if (isToday && m <= nowMin) continue;
      final h = m ~/ 60;
      final mm = m % 60;
      slots.add(
          '${h.toString().padLeft(2, '0')}:${mm.toString().padLeft(2, '0')}');
    }
    return slots;
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      selectableDayPredicate: (date) {
        if (!_isDayOpen(date)) return false;
        if (_isMemberUnavailable(date)) return false;
        return true;
      },
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(
            primary: AppColors.brand600,
            onPrimary: Colors.white,
            surface: Colors.white,
          ),
        ),
        child: child!,
      ),
    );
    if (picked != null) {
      setState(() {
        _selectedDate = picked;
        _snapTimeToOpenHours();
      });
      _loadAppointments();
    }
  }

  Future<void> _submit() async {
    final clientName = _clientNameCtrl.text.trim();
    final l = AppLocalizations.of(context);
    if (clientName.isEmpty) {
      _showError(l?.tr('appointments_error_client_name') ?? 'Veuillez entrer le nom du client');
      return;
    }
    if (_selectedService == null && _selectedServices.isEmpty) {
      _showError(l?.tr('appointments_error_service') ?? 'Veuillez sélectionner un service');
      return;
    }
    if (_isMemberUnavailable(_selectedDate)) {
      _showError(l?.tr('member_add_unavailable_day') ?? 'Vous êtes indisponible ce jour-là');
      return;
    }
    if (!_isDayOpen(_selectedDate)) {
      _showError(l?.tr('appointments_error_closed') ?? 'Le salon est fermé ce jour-là');
      return;
    }

    // Check if the selected time falls within an unavailable slot
    final duration = _effectiveDuration;
    if (_isMemberUnavailableAtTime(_selectedDate, _selectedTime, duration)) {
      _showError(l?.tr('member_add_unavailable_slot') ?? 'Vous êtes indisponible sur ce créneau horaire');
      return;
    }

    setState(() => _loading = true);
    try {
      final dateTime = DateTime.utc(
        _selectedDate.year,
        _selectedDate.month,
        _selectedDate.day,
        _selectedTime.hour,
        _selectedTime.minute,
      );
      // Double-booking check
      final existing = await DatabaseService()
          .getSalonAppointmentsForDate(widget.salon.id, _selectedDate);
      final newStart = dateTime;
      final newEnd = dateTime.add(Duration(minutes: duration));
      final conflict = existing.where((a) {
        if (a.assignedMemberId != widget.member.id) return false;
        final aEnd = a.dateTime.add(Duration(minutes: a.durationMinutes));
        return newStart.isBefore(aEnd) && newEnd.isAfter(a.dateTime);
      }).firstOrNull;
      if (conflict != null) {
        final conflictTime =
            '${conflict.dateTime.hour.toString().padLeft(2, '0')}:${conflict.dateTime.minute.toString().padLeft(2, '0')}';
        if (mounted) {
          _showError((l?.tr('member_add_conflict') ?? 'Vous avez déjà un RDV à {time}').replaceAll('{time}', conflictTime));
          setState(() => _loading = false);
        }
        return;
      }

      // Pack mode OR multi-service mode: create one appointment per service, chained.
      // All chained appointments assigned to the logged-in member.
      if (_selectedPack != null || _isMultiService) {
        final List<Map<String, dynamic>> chain;
        if (_selectedPack != null) {
          final packSvcNames = List<String>.from(_selectedPack!['services'] ?? []);
          chain = packSvcNames.map((sName) {
            return widget.salon.services.cast<Map<String, dynamic>>().firstWhere(
              (s) => (s['name'] ?? s['title']) == sName,
              orElse: () => <String, dynamic>{'name': sName, 'duration': 30, 'price': 0},
            );
          }).toList();
        } else {
          chain = _selectedServices;
        }
        var cursor = dateTime;
        // Pack: spread the pack price pro rata of unit prices (unit prices
        // alone inflated revenue). Multi-service keeps unit prices.
        final unitTotal = chain.fold<double>(
            0, (s, c) => s + ((c['price'] as num?)?.toDouble() ?? 0.0));
        final packPrice = (_selectedPack?['price'] as num?)?.toDouble();
        final groupId = const Uuid().v4();
        for (final svc in chain) {
          final sName = svc['name'] as String? ?? 'Service';
          final svcDur = (svc['duration'] as int?) ?? 30;
          final unit = (svc['price'] as num?)?.toDouble() ?? 0.0;
          final price = packPrice == null
              ? unit
              : (unitTotal > 0
                  ? packPrice * unit / unitTotal
                  : packPrice / chain.length);
          await DatabaseService().createAppointment(AppointmentModel(
            id: const Uuid().v4(),
            clientId: 'walk-in',
            salonId: widget.salon.id,
            salonName: widget.salon.name,
            serviceName: sName,
            price: double.parse(price.toStringAsFixed(2)),
            groupId: groupId,
            dateTime: cursor,
            status: 'upcoming',
            createdAt: DateTime.now(),
            durationMinutes: svcDur,
            clientName: clientName,
            clientPhone: (_clientWhatsappE164 != null &&
                    _clientWhatsappE164!.isNotEmpty)
                ? _clientWhatsappE164
                : null,
            assignedMemberId: widget.member.id,
            assignedMemberName: widget.member.name,
          ));
          cursor = cursor.add(Duration(minutes: svcDur));
        }
      } else {
        final serviceName = _selectedService!['name'] as String? ?? 'Service';
        final price = (_selectedService!['price'] as num?)?.toDouble() ?? 0.0;
        await DatabaseService().createAppointment(AppointmentModel(
          id: const Uuid().v4(),
          clientId: 'walk-in',
          salonId: widget.salon.id,
          salonName: widget.salon.name,
          serviceName: serviceName,
          price: price,
          dateTime: dateTime,
          status: 'upcoming',
          createdAt: DateTime.now(),
          durationMinutes: duration,
          clientName: clientName,
          clientPhone: (_clientWhatsappE164 != null &&
                  _clientWhatsappE164!.isNotEmpty)
              ? _clientWhatsappE164
              : null,
          assignedMemberId: widget.member.id,
          assignedMemberName: widget.member.name,
        ));
      }
      widget.onCreated();
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l?.tr('appointments_created_success') ?? 'RDV créé avec succès'),
            backgroundColor: const Color(0xFF16A34A),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) _showError((l?.tr('common_error') ?? 'Erreur : {error}').replaceAll('{error}', '$e'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: Colors.redAccent),
    );
  }

  Widget _buildServicePicker(AppLocalizations? l) {
    final categories = _serviceCategories;
    final filtered = _filteredServices;
    final visibleServices = _showAllServices ? filtered : filtered.take(4).toList();
    final packs = _memberPacks;
    final showPacks = packs.isNotEmpty &&
        _activeServiceCategory == null &&
        _selectedServices.isEmpty;

    Widget categoryChip(int i, {bool inWrap = false}) {
      final isAll = i == 0;
      final cat = isAll ? null : categories[i - 1];
      final active = _activeServiceCategory == cat;
      final label = Text(
        isAll ? (l?.tr('booking_all') ?? 'Tous') : cat!,
        style: AppText.body(12.5,
            w: FontWeight.w700,
            c: active ? AppColors.cream : AppColors.greenDeep),
      );
      return GestureDetector(
        onTap: () => setState(() {
          _activeServiceCategory = cat;
          _showAllServices = false;
        }),
        child: Container(
          height: inWrap ? 34 : null,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: inWrap ? null : Alignment.center,
          decoration: BoxDecoration(
            color: active ? AppColors.greenDark : Colors.white,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: active
                ? null
                : Border.all(color: AppColors.border),
          ),
          child: inWrap ? Center(widthFactor: 1, child: label) : label,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (categories.isNotEmpty) ...[
          // Dialog (web): categories wrap instead of a horizontal scroll.
          if (widget.dialog)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var i = 0; i <= categories.length; i++)
                  categoryChip(i, inWrap: true),
              ],
            )
          else
          SizedBox(
            height: 34,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: categories.length + 1,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, i) => categoryChip(i),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (showPacks) ...[
          ...packs.map((pack) => _buildPackTile(pack, l)),
          const SizedBox(height: 8),
        ],
        if (filtered.isEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              l?.tr('appointments_no_services') ?? 'Aucun service dans cette catégorie',
              style: const TextStyle(fontSize: 12, color: AppColors.secondary400),
            ),
          )
        else
          ...visibleServices.map((svc) => _buildServiceTile(svc, l)),
        if (filtered.length > 4)
          Center(
            child: TextButton(
              onPressed: () => setState(() => _showAllServices = !_showAllServices),
              child: Text(
                _showAllServices
                    ? (l?.tr('booking_see_less') ?? 'Voir moins')
                    : (l?.tr('booking_see_all_services') ?? 'Voir tous les services ({count})')
                        .replaceAll('{count}', filtered.length.toString()),
                style: const TextStyle(
                  color: AppColors.brand700,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ),
          ),
        if (_selectedServices.length >= 2)
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.brand50,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(Icons.check_circle, size: 16, color: AppColors.brand600),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${_selectedServices.length} services · ${_totalDuration}min · ${CurrencyHelper.format(_totalPrice, widget.salon.currency)}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.brand800,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildServiceTile(Map<String, dynamic> svc, AppLocalizations? l) {
    final name = svc['name'] as String? ?? svc['title'] as String? ?? '';
    final price = (svc['price'] as num?)?.toDouble() ?? 0.0;
    final duration = (svc['duration'] as int?) ?? 30;
    final selected = _selectedServices.any(
      (s) => (s['name'] ?? s['title'] ?? '') == name,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: () => _toggleService(svc),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: selected ? AppColors.brand50 : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? AppColors.brand400 : AppColors.secondary200,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: selected ? AppColors.brand600 : Colors.white,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: selected ? AppColors.brand600 : AppColors.secondary300,
                    width: 2,
                  ),
                ),
                child: selected
                    ? const Icon(Icons.check, color: Colors.white, size: 14)
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.brand950,
                        )),
                    const SizedBox(height: 2),
                    Text('${duration}min · ${CurrencyHelper.format(price, widget.salon.currency)}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.secondary500,
                        )),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPackTile(Map<String, dynamic> pack, AppLocalizations? l) {
    final name = pack['name'] as String? ?? 'Pack';
    final price = (pack['price'] as num?)?.toDouble() ?? 0.0;
    final packServices = List<String>.from(pack['services'] ?? []);
    final services = widget.salon.services.cast<Map<String, dynamic>>();
    int totalDur = 0;
    for (final sName in packServices) {
      final svc = services.firstWhere(
        (s) => (s['name'] ?? s['title']) == sName,
        orElse: () => <String, dynamic>{},
      );
      totalDur += ((svc['duration'] ?? 30) as int);
    }
    final selected = _selectedPack == pack;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: () {
          setState(() {
            if (selected) {
              _selectedPack = null;
              _selectedService = null;
            } else {
              _selectedPack = pack;
              _selectedServices.clear();
              if (packServices.isNotEmpty) {
                _selectedService = services.firstWhere(
                  (s) => (s['name'] ?? s['title']) == packServices.first,
                  orElse: () => services.first,
                );
              }
            }
          });
        },
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: selected ? AppColors.brand100 : AppColors.brand50,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? AppColors.brand600 : AppColors.brand200,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              const Text('📦', style: TextStyle(fontSize: 22)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.brand950,
                        )),
                    const SizedBox(height: 2),
                    Text('${packServices.length} services · ${totalDur}min · ${CurrencyHelper.format(price, widget.salon.currency)}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.brand700,
                        )),
                  ],
                ),
              ),
              if (selected)
                const Icon(Icons.check_circle, color: AppColors.brand600, size: 20),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final services = _memberServices;
    final dateStr =
        DateFormat('EEE d MMM yyyy', Localizations.localeOf(context).languageCode).format(_selectedDate);
    final timeStr =
        '${_selectedTime.hour.toString().padLeft(2, '0')}:${_selectedTime.minute.toString().padLeft(2, '0')}';

    final l = AppLocalizations.of(context);

    final title = Text(
      l?.tr('appointments_new_title') ?? 'Nouveau rendez-vous',
      style: AppText.title(23),
    );

    return Padding(
      padding: widget.dialog
          ? const EdgeInsets.fromLTRB(26, 22, 26, 24)
          : EdgeInsets.fromLTRB(20, 0, 20, bottom + 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.dialog)
              Row(
                children: [
                  Expanded(child: title),
                  RoundIconButton(
                    icon: Icons.close_rounded,
                    bg: AppColors.beige,
                    size: 40,
                    onTap: () => Navigator.pop(context),
                  ),
                ],
              )
            else ...[
              // Handle
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDDD6CA),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              title,
            ],
            const SizedBox(height: 4),
            Text(
              (l?.tr('member_add_subtitle') ?? 'Rendez-vous assigné à {name}').replaceAll('{name}', widget.member.name),
              style: AppText.muted(13),
            ),
            const SizedBox(height: 20),

            // Client name
            _label(l?.tr('appointments_client_name') ?? 'Nom du client *'),
            const SizedBox(height: 6),
            TextField(
 inputFormatters: [LengthLimitingTextInputFormatter(2000)],
              controller: _clientNameCtrl,
              style:
                  const TextStyle(fontSize: 14, color: AppColors.brand950),
              decoration: _inputDecoration(l?.tr('appointments_client_name_hint') ?? 'ex. Mohamed Alami'),
            ),
            const SizedBox(height: 16),

            // Client WhatsApp — used by onNewAppointment CF to send the booking
            // confirmation, same as owner-created appointments.
            _label(l?.tr('appointments_client_whatsapp') ?? 'WhatsApp'),
            const SizedBox(height: 6),
            CountryPhoneField(
              initialE164: _clientWhatsappE164,
              onChanged: (e164) {
                setState(() {
                  _clientWhatsappE164 = e164;
                });
              },
            ),
            const SizedBox(height: 16),

            // Service selection (only member's assigned services)
            _label(l?.tr('appointments_service_label') ?? 'Service *'),
            const SizedBox(height: 6),
            if (services.isEmpty)
              Text(
                l?.tr('member_add_no_services') ?? 'Aucun service assigné',
                style: const TextStyle(
                    fontSize: 12, color: AppColors.secondary400),
              )
            else
              _buildServicePicker(l),
            const SizedBox(height: 16),

            // Date
            _label(l?.tr('appointments_date_label') ?? 'Date *'),
            const SizedBox(height: 6),
            GestureDetector(
              onTap: _pickDate,
              child: Container(
                height: 52,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(AppRadius.field),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.calendar_today_outlined,
                        size: 18, color: AppColors.green),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        dateStr,
                        style: AppText.body(14.5, w: FontWeight.w600),
                      ),
                    ),
                    const Icon(Icons.keyboard_arrow_down_rounded,
                        color: AppColors.textMuted),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Time slots
            _label(l?.tr('appointments_time_label') ?? 'Heure *'),
            const SizedBox(height: 6),
            Builder(builder: (_) {
              if (_isMemberUnavailable(_selectedDate)) {
                return Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEE2E2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.event_busy_outlined,
                          size: 16, color: Color(0xFFDC2626)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l?.tr('member_add_unavailable_day') ?? 'Vous êtes indisponible ce jour-là',
                          style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFFDC2626),
                              fontWeight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ),
                );
              }
              if (!_isDayOpen(_selectedDate)) {
                return Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEE2E2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.warning_amber_rounded,
                          size: 16, color: Color(0xFFDC2626)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l?.tr('appointments_salon_closed') ?? 'Le salon est fermé ce jour-là',
                          style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFFDC2626),
                              fontWeight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ),
                );
              }
              final slots = _generateTimeSlots();
              final morning = slots
                  .where((t) => int.parse(t.split(':')[0]) < 12)
                  .toList();
              final afternoon = slots
                  .where((t) => int.parse(t.split(':')[0]) >= 12)
                  .toList();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (morning.isNotEmpty) ...[
                    _timeSlotSection(
                      label: l?.tr('appointments_morning') ?? 'Matin',
                      icon: Icons.wb_sunny_outlined,
                      slots: morning,
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (afternoon.isNotEmpty)
                    _timeSlotSection(
                      label: l?.tr('appointments_afternoon') ?? 'Après-midi',
                      icon: Icons.wb_twilight_outlined,
                      slots: afternoon,
                    ),
                ],
              );
            }),

            // Summary
            if (_selectedService != null) ...[
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.brand50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.brand100),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l?.tr('appointments_summary') ?? 'Résumé',
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: AppColors.brand700)),
                    const SizedBox(height: 6),
                    Text(
                      '${_selectedService!['name']} · ${CurrencyHelper.format((_selectedService!['price'] as num?)?.toDouble() ?? 0, widget.salon.currency)} · ${_selectedService!['duration'] ?? 30} min',
                      style: const TextStyle(
                          fontSize: 13, color: AppColors.brand950),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        (l?.tr('appointments_with') ?? 'Avec {name}').replaceAll('{name}', widget.member.name),
                        style: const TextStyle(
                            fontSize: 12, color: AppColors.secondary500),
                      ),
                    ),
                    Text(
                      '$dateStr à $timeStr',
                      style: const TextStyle(
                          fontSize: 12, color: AppColors.secondary500),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 24),

            // Submit button
            SizedBox(
              width: double.infinity,
              height: 54,
              child: ElevatedButton.icon(
                onPressed: _loading ? null : _submit,
                icon: _loading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            color: Colors.white, strokeWidth: 2))
                    : const Icon(Icons.check_rounded, size: 18),
                label: Text(
                  _loading
                      ? (l?.tr('appointments_creating') ?? 'Création...')
                      : (l?.tr('appointments_create') ?? 'Créer le rendez-vous'),
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 14),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.green,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: const StadiumBorder(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _timeSlotSection({
    required String label,
    required IconData icon,
    required List<String> slots,
  }) {
    final selectedStr =
        '${_selectedTime.hour.toString().padLeft(2, '0')}:${_selectedTime.minute.toString().padLeft(2, '0')}';
    Widget slot(String time) {
      final isSelected = selectedStr == time;
      final isBlocked = _isSlotBlocked(time);
      return GestureDetector(
        onTap: isBlocked ? null : () {
          final parts = time.split(':');
          setState(() => _selectedTime = TimeOfDay(
                hour: int.parse(parts[0]),
                minute: int.parse(parts[1]),
              ));
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(
              horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            color: isBlocked
                ? AppColors.secondary100
                : isSelected ? AppColors.brand600 : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isBlocked
                  ? AppColors.secondary200
                  : isSelected
                      ? AppColors.brand600
                      : AppColors.secondary200,
              width: isSelected && !isBlocked ? 1.5 : 1,
            ),
            boxShadow: isSelected && !isBlocked
                ? [
                    BoxShadow(
                      color: AppColors.brand600
                          .withValues(alpha: 0.25),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : null,
          ),
          child: Text(
            time,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 14,
              color: isBlocked
                  ? AppColors.secondary300
                  : isSelected
                      ? Colors.white
                      : AppColors.secondary700,
              letterSpacing: 0.5,
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: AppColors.secondary50,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, size: 14, color: AppColors.secondary500),
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.secondary600,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              (AppLocalizations.of(context)?.tr('appointments_slots_count') ?? '{count} créneaux').replaceAll('{count}', '${slots.length}'),
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.secondary400,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        // Dialog (web): slots wrap — no horizontal-only scroll with a mouse.
        if (widget.dialog)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [for (final t in slots) slot(t)],
          )
        else
        SizedBox(
          height: 46,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: slots.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) => slot(slots[index]),
          ),
        ),
      ],
    );
  }

  Widget _label(String text) => Text(
        text,
        style: AppText.body(13, w: FontWeight.w700),
      );

  InputDecoration _inputDecoration(String hint) => InputDecoration(
        hintText: hint,
        filled: true,
        fillColor: Colors.white,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.field),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.field),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.field),
          borderSide: const BorderSide(color: AppColors.green, width: 2),
        ),
      );
}

// ── Period chips shared between Mes RDV and Tous les RDV tabs ──────────────

class _MemberPeriodChips extends StatelessWidget {
  const _MemberPeriodChips({required this.selected, required this.onSelect});
  final AppointmentsPeriod selected;
  final ValueChanged<AppointmentsPeriod> onSelect;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    String label(AppointmentsPeriod p) => switch (p) {
          AppointmentsPeriod.lastWeek =>
            l?.tr('appointments_period_1w') ?? 'Cette semaine',
          AppointmentsPeriod.last3Months =>
            l?.tr('appointments_period_3m') ?? '3 derniers mois',
          AppointmentsPeriod.last6Months =>
            l?.tr('appointments_period_6m') ?? '6 derniers mois',
          AppointmentsPeriod.lastYear =>
            l?.tr('appointments_period_1y') ?? 'Dernière année',
        };

    const periods = [
      AppointmentsPeriod.lastWeek,
      AppointmentsPeriod.last3Months,
      AppointmentsPeriod.last6Months,
    ];

    // Web dashboard: real dropdown menu instead of a bottom sheet.
    if (isWideLayout(context)) {
      return Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<AppointmentsPeriod>(
            value: periods.contains(selected) ? selected : null,
            hint: Text(label(selected), overflow: TextOverflow.ellipsis),
            isExpanded: true,
            isDense: true,
            borderRadius: BorderRadius.circular(AppRadius.field),
            dropdownColor: Colors.white,
            icon: const Icon(Icons.keyboard_arrow_down_rounded,
                size: 20, color: AppColors.textMuted),
            style: AppText.body(13.5, w: FontWeight.w700),
            items: [
              for (final p in periods)
                DropdownMenuItem(
                  value: p,
                  child: Text(label(p), overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (p) {
              if (p != null) onSelect(p);
            },
          ),
        ),
      );
    }

    // Maquette : faux select ("7 derniers jours ▾") qui ouvre la liste
    // des périodes dans une feuille.
    return SelectBox(
      value: label(selected),
      icon: Icons.date_range_outlined,
      onTap: () => showContentSheet<void>(
        context,
        title: l?.tr('member_period_title') ?? 'Période',
        child: Builder(
          builder: (sheetCtx) => DividedList(
            children: [
              for (final p in periods)
                ListRow(
                  title: label(p),
                  titleColor:
                      p == selected ? AppColors.green : AppColors.greenDeep,
                  trailing: p == selected
                      ? const Icon(Icons.check_rounded,
                          size: 20, color: AppColors.green)
                      : null,
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    onSelect(p);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Employee lists: today's and upcoming RDV first, soonest on top, then
/// the history (most recent first). A plain date-desc sort buried today's
/// bookings under appointments weeks away.
List<AppointmentModel> _chronological(
    List<AppointmentModel> list, String? tz) {
  // Minuit murale du salon (dateTime = heure murale stockée en UTC).
  final today = TimezoneHelper.salonWallClockTodayStart(tz);
  final upcoming = list.where((a) => !a.dateTime.isBefore(today)).toList()
    ..sort((a, b) => a.dateTime.compareTo(b.dateTime));
  final past = list.where((a) => a.dateTime.isBefore(today)).toList()
    ..sort((a, b) => b.dateTime.compareTo(a.dateTime));
  return [...upcoming, ...past];
}
