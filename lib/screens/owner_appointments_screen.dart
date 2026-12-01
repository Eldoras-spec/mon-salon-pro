import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import 'owner_agenda_screen.dart';
import '../models/appointment_model.dart';
import '../models/promotion_model.dart';
import '../models/salon_model.dart';
import '../models/team_member_model.dart';
import '../providers/owner_providers.dart';
import '../services/app_localizations.dart';
import '../services/database_service.dart';
import '../utils/currency_helper.dart';
import '../utils/timezone_helper.dart';
import '../widgets/country_phone_field.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import '../widgets/free_limit.dart';
import '../widgets/member_avatar.dart';
import '../widgets/reschedule_appointment_sheet.dart';

// ── Filter tabs ──────────────────────────────────────────────────────────────

enum _Filter { all, upcoming, completed, noShow, cancelled }

extension _FilterLabel on _Filter {
  String localizedLabel(AppLocalizations? l) => switch (this) {
        _Filter.all => l?.tr('appointments_filter_all') ?? 'Tous',
        _Filter.upcoming => l?.tr('appointments_filter_upcoming') ?? 'À venir',
        _Filter.completed => l?.tr('appointments_filter_completed') ?? 'Terminés',
        _Filter.noShow => l?.tr('appointments_filter_no_show') ?? 'Absents',
        _Filter.cancelled => l?.tr('appointments_filter_cancelled') ?? 'Annulés',
      };
}

// ── Shared helpers (status, payment, day label) ─────────────────────────────

/// (label, bg, fg) of an appointment status pill.
(String, Color, Color) _statusStyle(String status, AppLocalizations? l) =>
    switch (status) {
      'completed' => (
          l?.tr('appointments_status_completed') ?? 'Terminé',
          AppColors.greenLight,
          AppColors.greenOk,
        ),
      'no_show' => (
          l?.tr('appointments_status_no_show') ?? 'Absent',
          AppColors.orangeBg,
          AppColors.orangeFg,
        ),
      'cancelled' => (
          l?.tr('appointments_status_cancelled') ?? 'Annulé',
          AppColors.redBg,
          AppColors.redFg,
        ),
      _ => (
          l?.tr('appointments_status_upcoming') ?? 'À venir',
          AppColors.blueBg,
          AppColors.blueFg,
        ),
    };

/// Payment pill (paid / deposit) — null when nothing was paid online.
(String, Color, Color)? _paymentStyle(
    AppointmentModel a, AppLocalizations? l, String currency) {
  if (a.paymentStatus == 'paid') {
    return (l?.tr('appt_paid_badge') ?? 'Payé', AppColors.greenLight, AppColors.greenOk);
  }
  if (a.paymentStatus == 'deposit_paid') {
    return (
      '${l?.tr('appt_deposit_badge') ?? 'Acompte'} ${CurrencyHelper.format(a.paymentAmount ?? 0, currency)}',
      AppColors.amberBg,
      AppColors.amberFg,
    );
  }
  return null;
}

/// "Aujourd'hui" / "Demain" / "lun. 12 oct." — compared against the
/// salon's wall-clock now (`a.dateTime` is wall-clock-UTC).
String _dayLabel(BuildContext context, DateTime dt, String? tz) {
  final l = AppLocalizations.of(context);
  final now = TimezoneHelper.salonWallClockNow(tz);
  final today = DateTime.utc(now.year, now.month, now.day);
  final day = DateTime.utc(dt.year, dt.month, dt.day);
  final diff = day.difference(today).inDays;
  if (diff == 0) return l?.tr('appointments_filter_today') ?? "Aujourd'hui";
  if (diff == 1) return l?.tr('appointments_day_tomorrow') ?? 'Demain';
  return DateFormat('EEE d MMM', Localizations.localeOf(context).languageCode)
      .format(dt);
}

bool _hasPhoneDigits(AppointmentModel a) =>
    (a.clientPhone ?? '').replaceAll(RegExp(r'\D'), '').isNotEmpty;

// ── Screen ───────────────────────────────────────────────────────────────────

class OwnerAppointmentsScreen extends ConsumerStatefulWidget {
  const OwnerAppointmentsScreen({super.key});

  @override
  ConsumerState<OwnerAppointmentsScreen> createState() =>
      _OwnerAppointmentsScreenState();
}

class _OwnerAppointmentsScreenState
    extends ConsumerState<OwnerAppointmentsScreen> {
  _Filter _selected = _Filter.all;
  String _searchQuery = '';
  String? _memberFilterId; // null = tous les employés
  String? _selectedApptId; // tablet master-detail selection
  bool _panelUpdating = false;
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _showAddAppointmentSheet(BuildContext context) {
    final salon = ref.read(ownerSalonProvider).valueOrNull;
    final team = ref.read(ownerTeamProvider).valueOrNull ?? [];
    if (salon == null) return;
    showOwnerAddAppointmentSheet(
      context,
      salon: salon,
      teamMembers: team,
      // Liste en temps réel : le nouveau RDV arrive tout seul.
      onCreated: () {},
    );
  }

  void _onStatusChanged() {
    // La liste est un flux temps réel ; seules les agrégations (requêtes
    // ponctuelles) doivent être relancées.
    ref.invalidate(ownerCurrentMonthRevenueProvider);
    ref.invalidate(ownerCurrentMonthCompletedCountProvider);
  }

  void _openAgenda() {
    final salon = ref.read(ownerSalonProvider).valueOrNull;
    if (salon == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            OwnerAgendaScreen(salonId: salon.id, currency: salon.currency),
      ),
    );
  }

  List<AppointmentModel> _filter(List<AppointmentModel> all) {
    // appointment.dateTime is wall-clock-UTC: compare with the salon's
    // wall-clock now, not DateTime.now() (off by the salon's UTC offset).
    final now = TimezoneHelper.salonWallClockNow(
        ref.read(ownerSalonProvider).valueOrNull?.timezone);
    var result = switch (_selected) {
      _Filter.all => all,
      // Soonest first: the next appointment must be on top, not buried
      // under bookings weeks away.
      _Filter.upcoming => all
          .where((a) => a.status == 'upcoming' && a.dateTime.isAfter(now))
          .toList()
        ..sort((a, b) => a.dateTime.compareTo(b.dateTime)),
      _Filter.completed => all.where((a) => a.status == 'completed').toList(),
      _Filter.noShow => all.where((a) => a.status == 'no_show').toList(),
      _Filter.cancelled => all.where((a) => a.status == 'cancelled').toList(),
    };
    if (_memberFilterId != null) {
      result = result
          .where((a) => a.assignedMemberId == _memberFilterId)
          .toList();
    }
    if (_searchQuery.isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      final qDigits = q.replaceAll(RegExp(r'\D'), '');
      result = result
          .where((a) =>
              a.serviceName.toLowerCase().contains(q) ||
              (a.clientName ?? '').toLowerCase().contains(q) ||
              (qDigits.isNotEmpty &&
                  (a.clientPhone ?? '')
                      .replaceAll(RegExp(r'\D'), '')
                      .contains(qDigits)))
          .toList();
    }
    return result;
  }

  Widget _header(AppLocalizations? l) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ScreenTitle(
          l?.tr('appointments_title') ?? 'Rendez-vous',
          actions: [
            // Agenda (timeline) one tap away from the list — it was only
            // reachable through the "+" menu on mobile.
            Tooltip(
              message: l?.tr('menu_agenda') ?? 'Agenda',
              child: RoundIconButton(
                icon: Icons.calendar_month_outlined,
                onTap: _openAgenda,
              ),
            ),
            Tooltip(
              message: l?.tr('appointments_add_tooltip') ?? 'Ajouter un rendez-vous',
              child: RoundIconButton(
                icon: Icons.add_rounded,
                bg: AppColors.green,
                fg: Colors.white,
                onTap: () => _showAddAppointmentSheet(context),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        ChipRow(
          items: [for (final f in _Filter.values) f.localizedLabel(l)],
          selected: _Filter.values.indexOf(_selected),
          onSelect: (i) => setState(() => _selected = _Filter.values[i]),
        ),
        const SizedBox(height: 2),
        // ── Period + Member dropdowns (side by side) ──
        Row(
          children: [
            Expanded(
              child: _PeriodDropdown(
                selected: ref.watch(appointmentsPeriodProvider),
                onSelect: (p) =>
                    ref.read(appointmentsPeriodProvider.notifier).state = p,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _MemberDropdown(
                selectedMemberId: _memberFilterId,
                onSelect: (id) => setState(() => _memberFilterId = id),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        // ── Search bar ──
        TextField(
 inputFormatters: [LengthLimitingTextInputFormatter(2000)],
          controller: _searchCtrl,
          onChanged: (v) => setState(() => _searchQuery = v.trim()),
          style: AppText.body(14, w: FontWeight.w600),
          decoration: InputDecoration(
            hintText: l?.tr('appointments_search_hint') ?? 'Rechercher par client, service…',
            prefixIcon: const Icon(Icons.search_rounded,
                size: 20, color: AppColors.textMuted),
            suffixIcon: _searchQuery.isNotEmpty
                ? IconButton(
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() => _searchQuery = '');
                    },
                    icon: const Icon(Icons.close_rounded,
                        size: 18, color: AppColors.textMuted),
                  )
                : null,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(23),
              borderSide: const BorderSide(color: AppColors.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(23),
              borderSide: const BorderSide(color: AppColors.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(23),
              borderSide: const BorderSide(color: AppColors.green, width: 1.5),
            ),
          ),
        ),
        const SizedBox(height: 14),
      ],
    );
  }

  /// List slivers (loading / error / empty / tiles).
  Widget _listSliver(
    AsyncValue<List<AppointmentModel>> appointmentsAsync,
    AppLocalizations? l, {
    required bool masterDetail,
  }) {
    return appointmentsAsync.when(
      loading: () => const SliverFillRemaining(
        hasScrollBody: false,
        child: Padding(
          padding: EdgeInsets.only(top: 40),
          child: Align(
            alignment: Alignment.topCenter,
            child: CircularProgressIndicator(color: AppColors.green),
          ),
        ),
      ),
      error: (e, _) => SliverToBoxAdapter(
        child: EmptyState(
          icon: Icons.error_outline_rounded,
          title: (l?.tr('common_error') ?? 'Erreur : {error}').replaceAll('{error}', '$e'),
        ),
      ),
      data: (all) {
        final items = _filter(all);
        if (items.isEmpty) {
          return SliverToBoxAdapter(child: _EmptyState(filter: _selected));
        }
        return SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, i) => OwnerAppointmentTile(
              key: ValueKey(items[i].id),
              appointment: items[i],
              onStatusChanged: _onStatusChanged,
              selected: masterDetail && items[i].id == _selectedApptId,
              onTap: masterDetail
                  ? () => setState(() {
                        _selectedApptId = items[i].id;
                        _panelUpdating = false;
                      })
                  : null,
            ),
            childCount: items.length,
          ),
        );
      },
    );
  }

  Widget _detailPanel(
      AsyncValue<List<AppointmentModel>> appointmentsAsync, AppLocalizations? l) {
    final all = appointmentsAsync.valueOrNull ?? const <AppointmentModel>[];
    // Looked up in the full range (not the filtered list) so the fiche
    // stays open after a status change moves the RDV to another filter.
    final selected =
        all.where((a) => a.id == _selectedApptId).firstOrNull;
    if (selected == null) {
      return Padding(
        padding: const EdgeInsets.only(top: 64),
        child: EmptyState(
          icon: Icons.touch_app_outlined,
          title: l?.tr('appointments_select_prompt') ?? 'Sélectionnez un rendez-vous',
          text: l?.tr('appointments_select_prompt_hint') ??
              'Touchez un rendez-vous dans la liste pour afficher sa fiche.',
          boxed: false,
        ),
      );
    }
    final actions = _ApptActions(
      host: this,
      ref: ref,
      appointment: selected,
      onStatusChanged: _onStatusChanged,
      setUpdating: (v) => setState(() => _panelUpdating = v),
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 28),
      child: AppCard(
        padding: const EdgeInsets.all(22),
        child: _AppointmentDetail(
          key: ValueKey('detail_${selected.id}'),
          appointment: selected,
          actions: actions,
          inSheet: false,
          updating: _panelUpdating,
        ),
      ),
    );
  }

  // ── Web dashboard (content ≥ 1100 px) ──────────────────────────────────

  Widget _searchField(AppLocalizations? l) => TextField(
 inputFormatters: [LengthLimitingTextInputFormatter(2000)],
        controller: _searchCtrl,
        onChanged: (v) => setState(() => _searchQuery = v.trim()),
        style: AppText.body(14, w: FontWeight.w600),
        decoration: InputDecoration(
          isDense: true,
          hintText: l?.tr('appointments_search_hint') ?? 'Rechercher par client, service…',
          prefixIcon: const Icon(Icons.search_rounded, size: 20, color: AppColors.textMuted),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() => _searchQuery = '');
                  },
                  icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.textMuted),
                )
              : null,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(999),
            borderSide: const BorderSide(color: AppColors.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(999),
            borderSide: const BorderSide(color: AppColors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(999),
            borderSide: const BorderSide(color: AppColors.green, width: 2),
          ),
        ),
      );

  Widget _desktop(AsyncValue<List<AppointmentModel>> appointmentsAsync, AppLocalizations? l) {
    final all = appointmentsAsync.valueOrNull;
    final items = all == null ? const <AppointmentModel>[] : _filter(all);
    final selectedOpen = all?.any((a) => a.id == _selectedApptId) ?? false;

    Widget table() {
      if (appointmentsAsync.isLoading && all == null) {
        return const Center(child: CircularProgressIndicator(color: AppColors.green));
      }
      if (appointmentsAsync.hasError && all == null) {
        return EmptyState(
          icon: Icons.error_outline_rounded,
          boxed: false,
          title: (l?.tr('common_error') ?? 'Erreur : {error}')
              .replaceAll('{error}', '${appointmentsAsync.error}'),
        );
      }
      if (items.isEmpty) {
        return SingleChildScrollView(child: _EmptyState(filter: _selected));
      }
      return Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(AppRadius.card),
          boxShadow: AppShadows.card,
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          const _ApptTableHeader(),
          const Divider(height: 1, color: AppColors.divider),
          Expanded(
            child: ListView.separated(
              itemCount: items.length,
              separatorBuilder: (_, __) => const Divider(height: 1, color: AppColors.divider),
              itemBuilder: (_, i) => _ApptTableRow(
                key: ValueKey('row_${items[i].id}'),
                appointment: items[i],
                selected: items[i].id == _selectedApptId,
                onTap: () => setState(() {
                  _selectedApptId = items[i].id;
                  _panelUpdating = false;
                }),
              ),
            ),
          ),
        ]),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 20, 28, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Title + actions
        Row(children: [
          Expanded(child: Text(l?.tr('appointments_title') ?? 'Rendez-vous', style: AppText.title(28))),
          OutlinedButton.icon(
            onPressed: _openAgenda,
            icon: const Icon(Icons.calendar_view_week_rounded, size: 19),
            label: Text(l?.tr('menu_agenda') ?? 'Agenda'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.greenDeep,
              backgroundColor: Colors.white,
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              side: const BorderSide(color: AppColors.border),
              shape: const StadiumBorder(),
            ),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: l?.tr('common_refresh') ?? 'Actualiser',
            child: RoundIconButton(
              icon: Icons.refresh_rounded,
              // Flux temps réel : simple retour visuel, pas de relecture.
              onTap: () => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(l?.tr('appointments_live_up_to_date') ??
                    'Liste à jour : les rendez-vous se synchronisent en temps réel.'),
                duration: const Duration(seconds: 2),
              )),
            ),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: l?.tr('appointments_add_tooltip') ?? 'Ajouter un rendez-vous',
            child: RoundIconButton(
              icon: Icons.add_rounded,
              bg: AppColors.green,
              fg: Colors.white,
              onTap: () => _showAddAppointmentSheet(context),
            ),
          ),
        ]),
        const SizedBox(height: 16),
        // Filters on one line
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final f in _Filter.values)
                AppChip(
                  f.localizedLabel(l),
                  active: f == _selected,
                  onTap: () => setState(() => _selected = f),
                ),
            ]),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 180,
            child: _PeriodDropdown(
              selected: ref.watch(appointmentsPeriodProvider),
              onSelect: (p) => ref.read(appointmentsPeriodProvider.notifier).state = p,
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 190,
            child: _MemberDropdown(
              selectedMemberId: _memberFilterId,
              onSelect: (id) => setState(() => _memberFilterId = id),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(width: 280, child: _searchField(l)),
        ]),
        const SizedBox(height: 16),
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: table()),
            const SizedBox(width: 16),
            SizedBox(
              width: 440,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(AppRadius.card),
                  boxShadow: AppShadows.card,
                ),
                child: selectedOpen
                    ? Stack(children: [
                        Positioned.fill(child: _detailPanelBody(appointmentsAsync)),
                        PositionedDirectional(
                          top: 16,
                          end: 16,
                          child: RoundIconButton(
                            icon: Icons.close_rounded,
                            bg: AppColors.beige,
                            size: 36,
                            onTap: () => setState(() => _selectedApptId = null),
                          ),
                        ),
                      ])
                    : Center(
                        child: EmptyState(
                          icon: Icons.touch_app_outlined,
                          title: l?.tr('appointments_select_prompt') ?? 'Sélectionnez un rendez-vous',
                          text: l?.tr('appointments_select_prompt_hint') ??
                              'Touchez un rendez-vous dans la liste pour afficher sa fiche.',
                          boxed: false,
                        ),
                      ),
              ),
            ),
          ]),
        ),
      ]),
    );
  }

  /// Fiche of the selected appointment, without its own card (the 440 px
  /// panel is the card).
  Widget _detailPanelBody(AsyncValue<List<AppointmentModel>> appointmentsAsync) {
    final all = appointmentsAsync.valueOrNull ?? const <AppointmentModel>[];
    final selected = all.where((a) => a.id == _selectedApptId).firstOrNull;
    if (selected == null) return const SizedBox.shrink();
    final actions = _ApptActions(
      host: this,
      ref: ref,
      appointment: selected,
      onStatusChanged: _onStatusChanged,
      setUpdating: (v) => setState(() => _panelUpdating = v),
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 28),
      child: _AppointmentDetail(
        key: ValueKey('detail_${selected.id}'),
        appointment: selected,
        actions: actions,
        inSheet: false,
        updating: _panelUpdating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final appointmentsAsync = ref.watch(ownerAppointmentsRangeProvider);
    final tablet = isTablet(context);

    // Flux temps réel : relancer l'écoute relirait tous les RDV de la
    // période pour rien ; on garde juste le geste « tirer pour rafraîchir ».
    Future<void> refresh() async {
      await Future.delayed(const Duration(milliseconds: 500));
    }

    Widget master({required bool masterDetail, required EdgeInsets padding}) =>
        RefreshIndicator(
          color: AppColors.green,
          onRefresh: refresh,
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                    padding.left, padding.top, padding.right, 0),
                sliver: SliverToBoxAdapter(child: _header(l)),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                    padding.left, 0, padding.right, padding.bottom),
                sliver: _listSliver(appointmentsAsync, l,
                    masterDetail: masterDetail),
              ),
            ],
          ),
        );

    if (!tablet) {
      return Scaffold(
        backgroundColor: AppColors.cream,
        body: SafeArea(
          bottom: false,
          child: master(
            masterDetail: false,
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        child: LayoutBuilder(builder: (context, c) {
          // Master-detail only when the detail panel gets a usable width;
          // a narrow tablet viewport keeps the list and opens the fiche
          // in a centered dialog.
          if (c.maxWidth >= 1100) return _desktop(appointmentsAsync, l);
          final split = c.maxWidth >= 760;
          if (!split) {
            return master(
              masterDetail: false,
              padding: const EdgeInsets.fromLTRB(28, 24, 28, 28),
            );
          }
          final masterWidth = (c.maxWidth * 0.42).clamp(340.0, 420.0);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: masterWidth,
                child: master(
                  masterDetail: true,
                  padding: const EdgeInsets.fromLTRB(28, 24, 10, 28),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, 24, 28, 0),
                  child: _detailPanel(appointmentsAsync, l),
                ),
              ),
            ],
          );
        }),
      ),
    );
  }
}

// ── Web dashboard table ─────────────────────────────────────────────────────

const _apptCols = [13, 15, 18, 15, 13, 12];

class _ApptTableHeader extends StatelessWidget {
  const _ApptTableHeader();
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final labels = [
      l?.tr('appt_col_datetime') ?? 'Date · Heure',
      l?.tr('appt_col_service') ?? 'Prestation',
      l?.tr('appt_col_client') ?? 'Client',
      l?.tr('appt_col_member') ?? 'Employé',
      l?.tr('appt_col_payment') ?? 'Paiement · Prix',
      l?.tr('appt_col_status') ?? 'Statut',
    ];
    return Container(
      color: AppColors.white,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(children: [
        for (var i = 0; i < labels.length; i++)
          Expanded(
            flex: _apptCols[i],
            child: Text(labels[i].toUpperCase(),
                style: AppText.body(11, w: FontWeight.w700, c: AppColors.textMuted).copyWith(letterSpacing: .8)),
          ),
      ]),
    );
  }
}

class _ApptTableRow extends ConsumerStatefulWidget {
  const _ApptTableRow({super.key, required this.appointment, required this.selected, required this.onTap});
  final AppointmentModel appointment;
  final bool selected;
  final VoidCallback onTap;
  @override
  ConsumerState<_ApptTableRow> createState() => _ApptTableRowState();
}

class _ApptTableRowState extends ConsumerState<_ApptTableRow> with _ClientIdentity {
  @override
  void initState() {
    super.initState();
    resolveClient(widget.appointment);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final a = widget.appointment;
    final salon = ref.read(ownerSalonProvider).valueOrNull;
    final currency = salon?.currency ?? 'MAD';
    final (statusLabel, statusBg, statusFg) = _statusStyle(a.status, l);
    final pay = _paymentStyle(a, l, currency);
    final member = a.assignedMemberName;
    Widget cell(int i, Widget child) => Expanded(flex: _apptCols[i], child: Padding(
          padding: const EdgeInsetsDirectional.only(end: 10),
          child: child,
        ));
    Widget two(String top, String? bottom, {Color? bottomColor, TextStyle? topStyle}) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(top, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: topStyle ?? AppText.body(13.5, w: FontWeight.w700)),
            if (bottom != null)
              Text(bottom, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: AppText.body(12, w: FontWeight.w600, c: bottomColor ?? AppColors.textMuted)),
          ],
        );

    return Material(
      color: widget.selected ? AppColors.greenSoft : Colors.white,
      child: InkWell(
        onTap: widget.onTap,
        hoverColor: AppColors.beige,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(color: widget.selected ? AppColors.green : Colors.transparent, width: 3),
            ),
          ),
          child: Row(children: [
            cell(0, two(_dayLabel(context, a.dateTime, salon?.timezone), DateFormat('HH:mm').format(a.dateTime))),
            cell(1, Text(a.serviceName, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: AppText.body(13.5, w: FontWeight.w700))),
            cell(2, two(displayName(context, a), clientPhone, topStyle: AppText.body(13.5, w: FontWeight.w600))),
            cell(3, member != null && member.isNotEmpty
                ? Row(children: [
                    Avatar(member, size: 26),
                    const SizedBox(width: 8),
                    Expanded(child: Text(member.split(' ').first, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: AppText.body(13.5, w: FontWeight.w600))),
                  ])
                : Text(l?.tr('appointments_unassigned') ?? 'Non assigné',
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: AppText.body(13.5, w: FontWeight.w600, c: AppColors.orangeFg))),
            cell(4, two(CurrencyHelper.format(a.price, currency), pay?.$1, bottomColor: pay?.$3)),
            cell(5, Align(
                alignment: AlignmentDirectional.centerStart,
                child: Pill(statusLabel, bg: statusBg, fg: statusFg, dot: true))),
          ]),
        ),
      ),
    );
  }
}

// ── Dropdowns (period + member) ─────────────────────────────────────────────

class _DropdownShell extends StatelessWidget {
  const _DropdownShell({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(AppRadius.field),
        ),
        child: DropdownButtonHideUnderline(child: child),
      );
}

class _PeriodDropdown extends StatelessWidget {
  const _PeriodDropdown({required this.selected, required this.onSelect});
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

    return _DropdownShell(
      child: DropdownButton<AppointmentsPeriod>(
        value: selected,
        isExpanded: true,
        isDense: true,
        borderRadius: BorderRadius.circular(AppRadius.field),
        dropdownColor: Colors.white,
        icon: const Icon(Icons.keyboard_arrow_down_rounded,
            size: 20, color: AppColors.textMuted),
        style: AppText.body(13.5, w: FontWeight.w600),
        items: [
          for (final p in AppointmentsPeriod.values)
            DropdownMenuItem(value: p, child: Text(label(p), overflow: TextOverflow.ellipsis)),
        ],
        onChanged: (p) { if (p != null) onSelect(p); },
      ),
    );
  }
}

class _MemberDropdown extends ConsumerWidget {
  const _MemberDropdown({required this.selectedMemberId, required this.onSelect});
  final String? selectedMemberId;
  final ValueChanged<String?> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final team = ref.watch(ownerTeamProvider).valueOrNull ?? [];
    final allLabel = l?.tr('appointments_members_all') ?? 'Tous les employés';

    return _DropdownShell(
      child: DropdownButton<String?>(
        value: selectedMemberId,
        isExpanded: true,
        isDense: true,
        borderRadius: BorderRadius.circular(AppRadius.field),
        dropdownColor: Colors.white,
        icon: const Icon(Icons.keyboard_arrow_down_rounded,
            size: 20, color: AppColors.textMuted),
        style: AppText.body(13.5, w: FontWeight.w600),
        items: [
          DropdownMenuItem<String?>(value: null, child: Text(allLabel, overflow: TextOverflow.ellipsis)),
          for (final m in team)
            DropdownMenuItem<String?>(value: m.id, child: Text(m.name, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: onSelect,
      ),
    );
  }
}

// ── Client identity resolution (tile + detail) ──────────────────────────────

/// Resolves the client name / phone shown for an appointment: the
/// snapshot written on the appointment first (always present for walk-ins
/// via website + mobile walk-in bookings), then the user doc for
/// registered clients missing a field.
mixin _ClientIdentity<T extends StatefulWidget> on State<T> {
  String clientName = '…';
  String? clientPhone;

  void resolveClient(AppointmentModel a,
      {String? knownName, String? knownPhone}) {
    clientName = '…';
    clientPhone = null;
    final storedName = (knownName ?? a.clientName)?.trim();
    final storedPhone = (knownPhone ?? a.clientPhone)?.trim();
    if (storedName != null && storedName.isNotEmpty) {
      clientName = storedName;
    }
    if (storedPhone != null && storedPhone.isNotEmpty) {
      clientPhone = storedPhone;
    }

    if (a.clientId == 'walk-in') {
      // Nom vide → libellé traduit dans displayName().
      if (storedName == null || storedName.isEmpty) clientName = '';
      return;
    }

    // Registered clients: fill any missing fields from the user doc.
    final id = a.id;
    if (storedName == null || storedName.isEmpty) {
      DatabaseService().getClientName(a.clientId).then((name) {
        if (mounted && _identityFor == id) setState(() => clientName = name);
      });
    }
    if (storedPhone == null || storedPhone.isEmpty) {
      DatabaseService().getClientPhone(a.clientId).then((phone) {
        if (mounted && _identityFor == id) setState(() => clientPhone = phone);
      });
    }
    _identityFor = id;
  }

  String? _identityFor;

  /// Nom vide → libellé traduit (« Client sans compte » pour un walk-in,
  /// « Client » sinon).
  String displayName(BuildContext context, AppointmentModel a) {
    if (clientName.isEmpty) {
      final l = AppLocalizations.of(context);
      return a.clientId == 'walk-in'
          ? (l?.tr('appointments_walk_in_client') ?? 'Client sans compte')
          : (l?.tr('agenda_client') ?? 'Client');
    }
    return clientName;
  }
}

// ── Appointment tile ─────────────────────────────────────────────────────────

/// RDV card — same tile on the home screen and the RDV tab. Tap opens the
/// appointment fiche (bottom sheet on phone, dialog on tablet) unless
/// [onTap] is given (tablet master-detail selection).
class OwnerAppointmentTile extends ConsumerStatefulWidget {
  const OwnerAppointmentTile({
    super.key,
    required this.appointment,
    required this.onStatusChanged,
    this.onTap,
    this.selected = false,
    this.compact = false,
  });
  final AppointmentModel appointment;

  /// Dense one-line row (web dashboard home): time, service + client,
  /// member initials, status. Same fiche on click.
  final bool compact;
  final VoidCallback onStatusChanged;

  /// Overrides the default "open fiche" behaviour.
  final VoidCallback? onTap;

  /// Highlighted (tablet master-detail).
  final bool selected;

  @override
  ConsumerState<OwnerAppointmentTile> createState() => _AppointmentTileState();
}

class _AppointmentTileState extends ConsumerState<OwnerAppointmentTile>
    with _ClientIdentity {
  bool _updating = false;

  @override
  void initState() {
    super.initState();
    resolveClient(widget.appointment);
  }

  void _openDetail() {
    final actions = _ApptActions(
      host: this,
      ref: ref,
      appointment: widget.appointment,
      onStatusChanged: widget.onStatusChanged,
      setUpdating: (v) => setState(() => _updating = v),
    );
    _openAppointmentDetail(
      context,
      appointment: widget.appointment,
      actions: actions,
      knownName: clientName == '…' ? null : clientName,
      knownPhone: clientPhone,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final a = widget.appointment;
    final salon = ref.read(ownerSalonProvider).valueOrNull;
    final currency = salon?.currency ?? 'MAD';
    final name = displayName(context, a);

    final timeStr = DateFormat('HH:mm').format(a.dateTime);
    final dayStr = _dayLabel(context, a.dateTime, salon?.timezone);
    final (statusLabel, statusBg, statusFg) = _statusStyle(a.status, l);
    final pay = _paymentStyle(a, l, currency);
    final memberName = a.assignedMemberName;

    if (widget.compact) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: AppColors.cream,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            hoverColor: AppColors.beige,
            onTap: widget.onTap ?? _openDetail,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(children: [
                SizedBox(width: 54, child: Text(timeStr, style: AppText.display(17))),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(a.serviceName,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body(13.5, w: FontWeight.w700)),
                    Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.muted(12)),
                  ]),
                ),
                const SizedBox(width: 8),
                if (memberName != null && memberName.isNotEmpty)
                  Tooltip(message: memberName, child: Avatar(memberName, size: 26))
                else
                  Tooltip(
                    message: l?.tr('appointments_unassigned') ?? 'Non assigné',
                    child: const Icon(Icons.person_off_outlined, size: 18, color: AppColors.orangeFg),
                  ),
                const SizedBox(width: 8),
                if (_updating)
                  const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(color: AppColors.green, strokeWidth: 2))
                else
                  Pill(statusLabel, bg: statusBg, fg: statusFg),
              ]),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        onTap: widget.onTap ?? _openDetail,
        padding: const EdgeInsets.all(14),
        border: widget.selected ? AppColors.green : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(timeStr, style: AppText.body(17, w: FontWeight.w800)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    dayStr,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body(12.5,
                        w: FontWeight.w600, c: AppColors.textMuted),
                  ),
                ),
                if (_updating)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        color: AppColors.green, strokeWidth: 2),
                  )
                else
                  Pill(statusLabel, bg: statusBg, fg: statusFg, dot: true),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              a.serviceName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.body(15, w: FontWeight.w700),
            ),
            const SizedBox(height: 2),
            Text(
              clientPhone != null ? '$name · $clientPhone' : name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.muted(13),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Divider(height: 1, color: AppColors.divider),
            ),
            Row(
              children: [
                if (memberName != null && memberName.isNotEmpty) ...[
                  Avatar(memberName, size: 26),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      memberName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.body(13, w: FontWeight.w600),
                    ),
                  ),
                ] else
                  Expanded(
                    child: Text(
                      l?.tr('appointments_unassigned') ?? 'Non assigné',
                      style: AppText.body(13,
                          w: FontWeight.w600, c: AppColors.orangeFg),
                    ),
                  ),
                if (pay != null) ...[
                  Flexible(child: Pill(pay.$1, bg: pay.$2, fg: pay.$3)),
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

// ── Appointment fiche (sheet / dialog / tablet panel) ──────────────────────

/// Opens the appointment fiche: bottom sheet on phone, centered dialog
/// (max 600 px) on tablet.
void _openAppointmentDetail(
  BuildContext context, {
  required AppointmentModel appointment,
  required _ApptActions actions,
  String? knownName,
  String? knownPhone,
}) {
  Widget body(BuildContext ctx) => _AppointmentDetail(
        appointment: appointment,
        actions: actions,
        inSheet: true,
        knownName: knownName,
        knownPhone: knownPhone,
      );

  if (isTablet(context)) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 600,
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.9,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 22, 24, 24),
            child: body(ctx),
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
    builder: (ctx) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(ctx).height * 0.92,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 30),
        child: body(ctx),
      ),
    ),
  );
}

/// Executes the fiche actions from a host [State] (tile or screen) that
/// outlives the sheet: the sheet is closed before the action runs, as
/// before the redesign.
class _ApptActions {
  _ApptActions({
    required this.host,
    required this.ref,
    required this.appointment,
    required this.onStatusChanged,
    required this.setUpdating,
  });
  final State host;
  final WidgetRef ref;
  final AppointmentModel appointment;
  final VoidCallback onStatusChanged;
  final ValueChanged<bool> setUpdating;

  BuildContext get context => host.context;
  bool get mounted => host.mounted;

  Future<void> updateStatus(String newStatus) async {
    setUpdating(true);
    try {
      await DatabaseService()
          .updateAppointmentStatus(appointment.id, newStatus);
      // Loyalty points are awarded server-side by the
      // `onAppointmentStatusChanged` Cloud Function whenever the status
      // transitions to "completed" (manual here + auto-complete CF).
      onStatusChanged();
    } catch (e) {
      final ctx = host.mounted ? context : null;
      if (ctx != null && ctx.mounted) {
        final l = AppLocalizations.of(ctx);
        ScaffoldMessenger.of(ctx).showSnackBar(
          SnackBar(content: Text((l?.tr('common_error') ?? 'Erreur : {error}').replaceAll('{error}', '$e')), backgroundColor: AppColors.redFg),
        );
      }
    } finally {
      if (mounted) setUpdating(false);
    }
  }

  Future<void> markCompleted() => updateStatus('completed');

  Future<void> markNoShow() async {
    final l = AppLocalizations.of(context);
    final ok = await showConfirm(
      context,
      icon: Icons.person_off_outlined,
      tone: AppColors.orangeFg,
      toneBg: AppColors.orangeBg,
      title: l?.tr('appointments_no_show_confirm_title') ??
          'Marquer ce client comme absent ?',
      text: l?.tr('appointments_no_show_confirm_body') ??
          'Le RDV sort du chiffre d\'affaires et les points de fidélité éventuels sont retirés.',
      confirm: l?.tr('appointments_no_show_confirm_cta') ?? 'Marquer absent',
      cancel: l?.tr('common_back') ?? 'Retour',
    );
    if (ok) await updateStatus('no_show');
  }

  Future<void> openWhatsApp() async {
    final l = AppLocalizations.of(context);
    final digits =
        (appointment.clientPhone ?? '').replaceAll(RegExp(r'\D'), '');
    final ok = await launchUrl(Uri.parse('https://wa.me/$digits'),
        mode: LaunchMode.externalApplication);
    final ctx = host.mounted ? context : null;
    if (!ok && ctx != null && ctx.mounted) {
      ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
        content: Text(l?.tr('common_whatsapp_open_error') ??
            "Impossible d'ouvrir WhatsApp."),
      ));
    }
  }

  /// Inactive members (incl. those deactivated by the Free cap) can't take
  /// bookings: assigning them bypassed the cap and hid the RDV from the
  /// agenda, which only shows active members.
  List<TeamMemberModel> _activeMembers() =>
      (ref.read(ownerTeamProvider).valueOrNull ?? [])
          .where((m) => m.isActive)
          .toList();

  Future<void> assignMember() async {
    final l = AppLocalizations.of(context);
    final members = _activeMembers();
    final picked = await _showPickerSheet<TeamMemberModel>(
      context,
      title: l?.tr('appointments_assign_member') ?? 'Assigner à un membre',
      builder: (ctx) {
        if (members.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              l?.tr('appointments_no_team_members') ?? 'Aucun membre dans l\'équipe',
              textAlign: TextAlign.center,
              style: AppText.muted(14),
            ),
          );
        }
        return DividedList(children: [
          for (final m in members)
            ListRow(
              leading: MemberAvatar(name: m.name, photoUrl: m.photoUrl, radius: 20),
              title: m.name,
              subtitle: m.role == 'gerant'
                  ? (l?.tr('team_role_manager') ?? 'Gérant(e)')
                  : (l?.tr('team_role_member') ?? 'Employé(e)'),
              trailing: appointment.assignedMemberId == m.id
                  ? const Icon(Icons.check_circle_rounded, color: AppColors.green)
                  : null,
              onTap: () => Navigator.pop(ctx, m),
            ),
        ]);
      },
    );
    if (picked == null) return;
    try {
      await DatabaseService().assignAppointment(
        appointment.id,
        picked.id,
        picked.name,
      );
      onStatusChanged();
    } catch (_) {
      // Échec réseau / règles : prévenir au lieu d'une erreur muette.
      final ctx = host.mounted ? context : null;
      if (ctx != null && ctx.mounted) {
        final l = AppLocalizations.of(ctx);
        ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
          content: Text(l?.tr('common_error_retry') ??
              'Une erreur est survenue. Réessayez.'),
          backgroundColor: AppColors.redFg,
        ));
      }
    }
  }

  Future<void> reschedule() async {
    final salon = ref.read(ownerSalonProvider).valueOrNull;
    if (salon == null) return;
    final ok = await showRescheduleAppointmentSheet(
      context: context,
      appointment: appointment,
      salon: salon,
      teamMembers: _activeMembers(),
    );
    if (ok == true) onStatusChanged();
  }

  Future<void> cancelUpcoming() async {
    final l = AppLocalizations.of(context);
    // One mis-tap used to cancel instantly (and notify the client).
    final ok = await showConfirm(
      context,
      icon: Icons.close_rounded,
      title: l?.tr('appointments_cancel_confirm_title') ?? 'Annuler ce rendez-vous ?',
      text: l?.tr('appointments_cancel_confirm_body') ??
          "Le client sera prévenu de l'annulation.",
      confirm: l?.tr('appointments_cancel') ?? 'Annuler le rendez-vous',
      cancel: l?.tr('common_back') ?? 'Retour',
    );
    if (ok) await updateStatus('cancelled');
  }

  Future<void> cancelCompleted() async {
    final l = AppLocalizations.of(context);
    final ok = await showConfirm(
      context,
      icon: Icons.close_rounded,
      title: l?.tr('appointments_cancel_completed_title') ??
          'Annuler ce rendez-vous terminé ?',
      text: l?.tr('appointments_cancel_completed_body') ??
          'Le rendez-vous passera en "Annulé" et les points de fidélité crédités au client seront supprimés. Action irréversible.',
      confirm: l?.tr('appointments_cancel') ?? 'Annuler le rendez-vous',
      cancel: l?.tr('common_back') ?? 'Retour',
    );
    if (ok) await updateStatus('cancelled');
  }
}

/// Short picker: bottom sheet on phone, centered dialog on tablet.
Future<T?> _showPickerSheet<T>(
  BuildContext context, {
  required String title,
  required Widget Function(BuildContext) builder,
}) {
  if (isTablet(context)) {
    return showAdaptiveSheet<T>(context, title: title, builder: builder);
  }
  return showContentSheet<T>(
    context,
    title: title,
    child: Builder(
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.6),
        child: SingleChildScrollView(child: builder(ctx)),
      ),
    ),
  );
}

/// Content of the appointment fiche: header, prestation, date / employee /
/// price cells, payment, then the status-dependent actions.
class _AppointmentDetail extends ConsumerStatefulWidget {
  const _AppointmentDetail({
    super.key,
    required this.appointment,
    required this.actions,
    required this.inSheet,
    this.updating = false,
    this.knownName,
    this.knownPhone,
  });
  final AppointmentModel appointment;
  final _ApptActions actions;

  /// Shown in a sheet / dialog: rows close it before running the action.
  final bool inSheet;
  final bool updating;
  final String? knownName;
  final String? knownPhone;

  @override
  ConsumerState<_AppointmentDetail> createState() => _AppointmentDetailState();
}

class _AppointmentDetailState extends ConsumerState<_AppointmentDetail>
    with _ClientIdentity {
  @override
  void initState() {
    super.initState();
    resolveClient(widget.appointment,
        knownName: widget.knownName, knownPhone: widget.knownPhone);
  }

  @override
  void didUpdateWidget(covariant _AppointmentDetail old) {
    super.didUpdateWidget(old);
    if (old.appointment.id != widget.appointment.id) {
      resolveClient(widget.appointment);
    }
  }

  /// Closes the sheet (if any) then runs [action] from the host context.
  VoidCallback _run(Future<void> Function() action) => () {
        if (widget.inSheet) Navigator.pop(context);
        action();
      };

  Widget _cell(String label, Widget value) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.divider, width: 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.muted(11.5)),
            const SizedBox(height: 6),
            value,
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final a = widget.appointment;
    final salon = ref.watch(ownerSalonProvider).valueOrNull;
    final currency = salon?.currency ?? 'MAD';
    final lang = Localizations.localeOf(context).languageCode;
    final name = displayName(context, a);
    final (statusLabel, statusBg, statusFg) = _statusStyle(a.status, l);
    final pay = _paymentStyle(a, l, currency);

    // `a.dateTime` is wall-clock-UTC of the salon TZ, so the "is this
    // RDV in the past?" check must compare against the salon's
    // wall-clock-UTC now — not `DateTime.now()` which would drift by
    // the salon's UTC offset (1h late for Casablanca).
    final salonNow = TimezoneHelper.salonWallClockNow(salon?.timezone);
    final isPast = a.dateTime.isBefore(salonNow);
    final upcoming = a.status == 'upcoming';
    final completed = a.status == 'completed';

    TeamMemberModel? member;
    if (a.assignedMemberId != null) {
      for (final m in ref.watch(ownerTeamProvider).valueOrNull ?? const <TeamMemberModel>[]) {
        if (m.id == a.assignedMemberId) member = m;
      }
    }
    final memberName = member?.name ?? a.assignedMemberName;

    final dateStr =
        '${_dayLabel(context, a.dateTime, salon?.timezone)} · ${DateFormat('HH:mm').format(a.dateTime)}';
    final fullDate = DateFormat('EEEE d MMMM', lang).format(a.dateTime);

    // ── Actions (same gates as the former action sheets) ──
    final rows = <Widget>[];
    void addRow(IconData icon, String title, Color bg, Color fg,
        VoidCallback onTap, {String? subtitle, bool danger = false}) {
      rows.add(ListRow(
        minHeight: 54,
        leading: IconTile(icon, bg: bg, fg: fg, size: 34, radius: 11),
        title: title,
        subtitle: subtitle,
        titleColor: danger ? AppColors.redFg : null,
        chevron: true,
        onTap: onTap,
      ));
    }

    final noShowTitle = l?.tr('appointments_mark_no_show') ?? 'Client absent (no-show)';
    final noShowHint = l?.tr('appointments_mark_no_show_hint') ??
        'Retiré du chiffre d\'affaires, compte dans le risque du client';
    final waTitle = l?.tr('appointments_whatsapp_client') ?? 'Écrire sur WhatsApp';
    final cancelTitle = l?.tr('appointments_cancel') ?? 'Annuler le rendez-vous';

    if (upcoming) {
      if (isPast) {
        addRow(Icons.person_off_outlined, noShowTitle, AppColors.orangeBg,
            AppColors.orangeFg, _run(widget.actions.markNoShow),
            subtitle: noShowHint);
      }
      if (_hasPhoneDigits(a)) {
        addRow(Icons.chat_rounded, waTitle, AppColors.greenLight,
            AppColors.whatsapp, _run(widget.actions.openWhatsApp));
      }
      addRow(
          Icons.person_pin_outlined,
          l?.tr('appointments_assign_member') ?? 'Assigner à un membre',
          AppColors.beige,
          AppColors.greenDeep,
          _run(widget.actions.assignMember));
      addRow(
          Icons.schedule_rounded,
          l?.tr('appointments_reschedule') ?? 'Modifier l\'horaire',
          AppColors.beige,
          AppColors.greenDeep,
          _run(widget.actions.reschedule));
      addRow(Icons.close_rounded, cancelTitle, AppColors.redBg, AppColors.redFg,
          _run(widget.actions.cancelUpcoming),
          danger: true);
      rows.add(_BlacklistTile(appointment: a, closeOnDone: widget.inSheet));
    } else if (completed) {
      // The auto-complete CF closes every past RDV as "completed",
      // absent clients included: let the owner correct it.
      addRow(Icons.person_off_outlined, noShowTitle, AppColors.orangeBg,
          AppColors.orangeFg, _run(widget.actions.markNoShow),
          subtitle: noShowHint);
      if (_hasPhoneDigits(a)) {
        addRow(Icons.chat_rounded, waTitle, AppColors.greenLight,
            AppColors.whatsapp, _run(widget.actions.openWhatsApp));
      }
      addRow(Icons.close_rounded, cancelTitle, AppColors.redBg, AppColors.redFg,
          _run(widget.actions.cancelCompleted),
          subtitle: l?.tr('appointments_cancel_completed_hint') ??
              'Les points crédités au client seront retirés',
          danger: true);
    }

    final options = a.selectedOptions ?? const <String>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── Status + close ──
        Row(
          children: [
            Pill(statusLabel, bg: statusBg, fg: statusFg, dot: true, height: 26),
            if (widget.updating) ...[
              const SizedBox(width: 10),
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                    color: AppColors.green, strokeWidth: 2),
              ),
            ],
            const Spacer(),
            if (widget.inSheet)
              RoundIconButton(
                icon: Icons.close_rounded,
                bg: AppColors.beige,
                size: 36,
                onTap: () => Navigator.pop(context),
              ),
          ],
        ),
        const SizedBox(height: 14),

        // ── Client ──
        Row(
          children: [
            Avatar(name, size: 52, serif: true),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: AppText.title(23)),
                  if (clientPhone != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(clientPhone!, style: AppText.muted(13)),
                    ),
                  if (a.clientId == 'walk-in' && a.clientName != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Pill(l?.tr('appointments_walk_in_client') ??
                          'Client sans compte'),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // ── Prestation ──
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.beige,
            borderRadius: BorderRadius.circular(AppRadius.card),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (l?.tr('appointments_detail_service') ?? 'Prestation').toUpperCase(),
                      style: AppText.label().copyWith(fontSize: 11),
                    ),
                    const SizedBox(height: 6),
                    Text(a.serviceName, style: AppText.body(17, w: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text('${a.durationMinutes} min', style: AppText.muted(12.5)),
                    if (options.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final o in options)
                            Pill(o, bg: Colors.white, height: 26),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              // Selected design image / video
              if (a.selectedDesignUrl != null) ...[
                const SizedBox(width: 12),
                Column(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: SizedBox(
                        width: 84,
                        height: 84,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.network(
                              a.selectedDesignThumbnail ?? a.selectedDesignUrl!,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Container(
                                color: AppColors.beigeDark,
                                child: const Icon(Icons.image_outlined,
                                    color: AppColors.textMuted),
                              ),
                            ),
                            if (a.selectedDesignIsVideo == true)
                              Center(
                                child: Container(
                                  width: 34,
                                  height: 34,
                                  decoration: const BoxDecoration(
                                    color: Color(0x731F241C),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(Icons.play_arrow_rounded,
                                      color: Colors.white),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (a.selectedDesignLabel != null)
                      SizedBox(
                        width: 84,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            a.selectedDesignLabel!,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.body(11.5, w: FontWeight.w700),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),

        // ── Date / employee / price ──
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 5,
                child: Tooltip(
                  message: fullDate,
                  child: _cell(
                    l?.tr('appointments_detail_datetime') ?? 'Date et heure',
                    Text(dateStr, style: AppText.body(13.5, w: FontWeight.w700)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 4,
                child: _cell(
                  l?.tr('appointments_detail_employee') ?? 'Employé',
                  Row(
                    children: [
                      if (memberName != null && memberName.isNotEmpty) ...[
                        MemberAvatar(
                            name: memberName,
                            photoUrl: member?.photoUrl,
                            radius: 11,
                            fontSize: 9),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          (memberName != null && memberName.isNotEmpty)
                              ? memberName
                              : (l?.tr('appointments_unassigned') ?? 'Non assigné'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.body(13.5,
                              w: FontWeight.w700,
                              c: (memberName != null && memberName.isNotEmpty)
                                  ? AppColors.greenDeep
                                  : AppColors.orangeFg),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: _cell(
                  l?.tr('appointments_detail_price') ?? 'Prix',
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(CurrencyHelper.format(a.price, currency),
                        style: AppText.display(16)),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (pay != null) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Pill(pay.$1, bg: pay.$2, fg: pay.$3, height: 26,
                icon: Icons.credit_card_rounded),
          ),
        ],
        const SizedBox(height: 16),

        // ── Primary action ──
        if (upcoming && isPast) ...[
          PrimaryButton(
            l?.tr('appointments_mark_completed') ?? 'Marquer comme terminé',
            icon: Icons.check_rounded,
            onTap: _run(widget.actions.markCompleted),
          ),
          const SizedBox(height: 12),
        ],

        // ── Action list ──
        if (rows.isNotEmpty)
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.divider, width: 1.5),
            ),
            child: Material(
              color: Colors.transparent,
              child: Column(
                children: [
                  for (var i = 0; i < rows.length; i++) ...[
                    if (i > 0) const Divider(height: 1, color: AppColors.divider),
                    rows[i],
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

// ── Empty state ──────────────────────────────────────────────────────────────

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.filter});
  final _Filter filter;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final (icon, msg) = switch (filter) {
      _Filter.upcoming => (
          Icons.event_available_outlined,
          l?.tr('appointments_empty_upcoming') ?? 'Aucun rendez-vous à venir'
        ),
      _Filter.completed => (
          Icons.check_circle_outline_rounded,
          l?.tr('appointments_empty_completed') ?? 'Aucun rendez-vous terminé'
        ),
      _Filter.noShow => (
          Icons.person_off_outlined,
          l?.tr('appointments_empty_no_show') ?? 'Aucun client absent'
        ),
      _Filter.cancelled => (
          Icons.cancel_outlined,
          l?.tr('appointments_empty_cancelled') ?? 'Aucun rendez-vous annulé'
        ),
      _ => (Icons.calendar_month_outlined, l?.tr('appointments_empty_all') ?? 'Aucun rendez-vous pour l\'instant'),
    };

    return EmptyState(icon: icon, title: msg);
  }
}

// ── Add appointment sheet ───────────────────────────────────────────────────

/// Opens [OwnerAddAppointmentSheet]: bottom sheet on phone, centered
/// dialog (max 600 px) on tablet.
Future<void> showOwnerAddAppointmentSheet(
  BuildContext context, {
  required SalonModel salon,
  required List<TeamMemberModel> teamMembers,
  required VoidCallback onCreated,
  String? initialClientName,
  String? initialClientPhoneE164,
}) {
  // Offre gratuite épuisée : création de RDV désactivée (règles Firestore).
  if (!guardFreeLimit(context, salon)) return Future<void>.value();
  if (isTablet(context)) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(ctx).width >= 1100 ? 880 : 600,
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.9,
          ),
          child: OwnerAddAppointmentSheet(
            salon: salon,
            teamMembers: teamMembers,
            onCreated: onCreated,
            initialClientName: initialClientName,
            initialClientPhoneE164: initialClientPhoneE164,
            asDialog: true,
          ),
        ),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetCtx) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(sheetCtx).size.height * 0.92,
      ),
      child: OwnerAddAppointmentSheet(
        salon: salon,
        teamMembers: teamMembers,
        onCreated: onCreated,
        initialClientName: initialClientName,
        initialClientPhoneE164: initialClientPhoneE164,
      ),
    ),
  );
}

/// Owner / employee booking sheet. Exposed publicly so other screens
/// (notably `ClientDetailSheet`) can open it pre-filled for a known
/// client via `initialClientName` + `initialClientPhoneE164`.
class OwnerAddAppointmentSheet extends StatefulWidget {
  const OwnerAddAppointmentSheet({
    super.key,
    required this.salon,
    required this.teamMembers,
    required this.onCreated,
    this.initialClientName,
    this.initialClientPhoneE164,
    this.asDialog = false,
  });
  final SalonModel salon;
  final List<TeamMemberModel> teamMembers;
  final VoidCallback onCreated;

  /// Pre-fills the walk-in name field. Used by the client-detail
  /// "Book now" action.
  final String? initialClientName;

  /// Pre-fills the WhatsApp number in E.164 format
  /// (e.g. `+212612345678`) from the client-detail "Book now" flow.
  final String? initialClientPhoneE164;

  /// Hosted in a centered dialog (tablet) instead of a bottom sheet.
  final bool asDialog;

  @override
  State<OwnerAddAppointmentSheet> createState() => _OwnerAddAppointmentSheetState();
}

class _OwnerAddAppointmentSheetState extends State<OwnerAddAppointmentSheet> {
  static const _dayKeys = [
    'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche',
  ];

  final _clientNameCtrl = TextEditingController();
  String? _clientWhatsappE164;
  // Multi-service selection (cap 5). _selectedService is kept in sync with
  // _selectedServices.first for compatibility with existing single-service
  // logic paths (slot checks, employee picker).
  final List<Map<String, dynamic>> _selectedServices = [];
  Map<String, dynamic>? _selectedService;
  Map<String, dynamic>? _selectedPack;
  TeamMemberModel? _selectedMember;
  // Set in `initState` once the salon's timezone is available so the
  // default day shown matches the salon's wall-clock today, not the
  // owner's device TZ (matters when the owner is travelling).
  late DateTime _selectedDate;
  TimeOfDay _selectedTime = TimeOfDay.now();
  // False until the owner taps a slot: the summary must not show the
  // placeholder time (now / opening hour) as if it were chosen.
  bool _timeChosen = false;
  bool _loading = false;
  List<AppointmentModel> _existingAppointments = [];

  // Auto-apply manual promotions on owner/employee-created appointments.
  // Mirrors the client app's `_autoApplySalonPromo` (cf
  // mon_salon/lib/screens/client_booking_flow_screen.dart:_autoApplySalonPromo)
  // so the price quoted to the walk-in matches what they'd see on the
  // app/website. Excludes AI rule-based promos (per-client eligibility,
  // applied via redeemAiPromo) and code-required promos (those need a
  // code field which the manual sheet doesn't expose).
  List<PromotionModel> _activePromos = [];
  PromotionModel? _appliedPromo;
  double _promoDiscount = 0.0;
  // Service picker UX (matches client app pattern)
  String? _activeServiceCategory;
  bool _showAllServices = false;

  bool get _isMultiService => _selectedServices.length > 1;

  List<String> get _serviceCategories {
    final seen = <String>{};
    final cats = <String>[];
    for (final s in widget.salon.services) {
      if (s['visibleTo'] != null) continue;
      final cat = s['category'] as String?;
      if (cat != null && cat.isNotEmpty && seen.add(cat)) cats.add(cat);
    }
    return cats;
  }

  List<Map<String, dynamic>> get _filteredServices {
    var services = widget.salon.services
        .where((s) => s['visibleTo'] == null)
        .cast<Map<String, dynamic>>()
        .toList();
    final all = _activeServiceCategory == null
        ? services
        : services.where((s) => s['category'] == _activeServiceCategory).toList();
    // Put selected services first so the user can see what they picked.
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
    0, (sum, s) => sum + ((s['duration'] as int?) ?? 30),
  );

  double get _totalPrice => _selectedServices.fold<double>(
    0.0, (sum, s) => sum + ((s['price'] as num?)?.toDouble() ?? 0.0),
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
          backgroundColor: AppColors.redFg,
        ),
      );
      return;
    }
    setState(() {
      if (isSelected) {
        _selectedServices.removeWhere((s) => (s['name'] ?? s['title'] ?? '') == svcName);
      } else {
        _selectedServices.add(service);
        _selectedPack = null; // packs and multi-service are exclusive
      }
      _selectedService = _selectedServices.isNotEmpty ? _selectedServices.first : null;
      _selectedMember = null;
    });
    _recomputeAppliedPromo();
  }

  @override
  void initState() {
    super.initState();
    _selectedDate =
        TimezoneHelper.salonWallClockNow(widget.salon.timezone);
    // Apply prefill from the optional widget params so the client-detail
    // "Book now" action lands the owner on a sheet that already knows
    // who they're booking for — name + phone filled, OTP skipped.
    if (widget.initialClientName != null && widget.initialClientName!.isNotEmpty) {
      _clientNameCtrl.text = widget.initialClientName!;
    }
    if (widget.initialClientPhoneE164 != null && widget.initialClientPhoneE164!.isNotEmpty) {
      _clientWhatsappE164 = widget.initialClientPhoneE164;
    }
    _snapTimeToOpenHours();
    _loadAppointments();
    _loadActivePromos();
  }

  Future<void> _loadAppointments() async {
    try {
      final appts = await DatabaseService()
          .getSalonAppointmentsForDate(widget.salon.id, _selectedDate);
      if (mounted) setState(() => _existingAppointments = appts);
    } catch (e) {
      debugPrint('Error loading appointments: $e');
    }
  }

  Future<void> _loadActivePromos() async {
    try {
      final promos = await DatabaseService()
          .getActivePromotions(widget.salon.id, clientId: null)
          .first;
      if (!mounted) return;
      setState(() {
        _activePromos = promos.where((p) {
          // Owner sheet auto-applies only manual non-code promos.
          // - AI rule-based promos belong to the client-eligibility
          //   pipeline (`redeemAiPromo`); not auto-applicable here.
          // - Code-required promos need a manual code entry — the sheet
          //   has no code field today.
          if (p.isAiGenerated) return false;
          if (p.targetedClientId != null) return false;
          if (p.promoCode != null && p.promoCode!.isNotEmpty) return false;
          if (p.discountPercent == null || p.discountPercent! <= 0) {
            return false;
          }
          return true;
        }).toList();
      });
      _recomputeAppliedPromo();
    } catch (e) {
      debugPrint('Error loading promos: $e');
    }
  }

  /// Validates a promo against the booking's date/time/services/subtotal.
  /// Mirrors `_validatePromoForBooking` in `appmonsalon/assets/js/booking.js`
  /// and the CF `_evaluateAiRuleEligibility`-adjacent checks so prices
  /// match across surfaces.
  bool _isPromoApplicableForBooking(
    PromotionModel promo,
    DateTime bookingDateTime,
    double subtotal,
    List<String> selectedServiceNames,
  ) {
    // Service applicability — null/empty = all services.
    final allow = promo.applicableServiceNames;
    if (allow != null && allow.isNotEmpty) {
      final allowNorm = allow.map((s) => s.toLowerCase().trim()).toList();
      final matchesService = selectedServiceNames.any(
        (n) => allowNorm.contains(n.toLowerCase().trim()),
      );
      if (!matchesService) return false;
    }
    // Day-of-week — same key set as the salon's workingHours.
    final validDays = promo.validDays;
    if (validDays != null && validDays.isNotEmpty) {
      final dayKey = _dayKeys[bookingDateTime.weekday - 1];
      if (!validDays.contains(dayKey)) return false;
    }
    // Time window (both bounds required).
    final hStart = promo.validHoursStart;
    final hEnd = promo.validHoursEnd;
    if (hStart != null && hStart.isNotEmpty
        && hEnd != null && hEnd.isNotEmpty) {
      int toMin(String s) {
        final p = s.split(':').map(int.parse).toList();
        return p[0] * 60 + (p.length > 1 ? p[1] : 0);
      }
      final startMin = toMin(hStart);
      final endMin = toMin(hEnd);
      // bookingDateTime is wall-clock UTC (cf DateTime.utc convention),
      // hours/minutes carry the salon-local clock the owner picked.
      final slotMin = bookingDateTime.hour * 60 + bookingDateTime.minute;
      if (slotMin < startMin || slotMin >= endMin) return false;
    }
    // Minimum amount.
    final minAmount = promo.minAmount ?? 0;
    if (minAmount > 0 && subtotal < minAmount) return false;
    return true;
  }

  /// Picks the best applicable manual promo for the current selection
  /// and refreshes `_appliedPromo` + `_promoDiscount`. Called whenever
  /// the services / date / time / pack changes.
  void _recomputeAppliedPromo() {
    if (_activePromos.isEmpty || _selectedServices.isEmpty
        || _selectedPack != null) {
      // Pack mode: pack price is already the deal — no auto-promo on top.
      if (_appliedPromo != null || _promoDiscount != 0.0) {
        setState(() {
          _appliedPromo = null;
          _promoDiscount = 0.0;
        });
      }
      return;
    }
    final dt = DateTime.utc(
      _selectedDate.year, _selectedDate.month, _selectedDate.day,
      _selectedTime.hour, _selectedTime.minute,
    );
    final subtotal = _totalPrice;
    final names = _selectedServices
        .map((s) => (s['name'] ?? s['title'] ?? '').toString())
        .toList();
    PromotionModel? best;
    for (final p in _activePromos) {
      if (!_isPromoApplicableForBooking(p, dt, subtotal, names)) continue;
      if (best == null || (p.discountPercent ?? 0) > (best.discountPercent ?? 0)) {
        best = p;
      }
    }
    final discount = best != null
        ? subtotal * ((best.discountPercent ?? 0) / 100.0)
        : 0.0;
    if (best != _appliedPromo || (discount - _promoDiscount).abs() > 0.001) {
      setState(() {
        _appliedPromo = best;
        _promoDiscount = discount;
      });
    }
  }

  @override
  void dispose() {
    _clientNameCtrl.dispose();
    super.dispose();
  }

  /// Get the working hours data for a given date.
  Map<String, dynamic>? _getHoursForDate(DateTime date) {
    // Salon-wide closure (holiday / exceptional) overrides the weekly hours →
    // the day is treated as closed (no slots, unselectable in the picker).
    if (widget.salon.isClosedOnDate(date)) return null;
    final dayKey = _dayKeys[date.weekday - 1]; // weekday: 1=Mon
    return widget.salon.workingHours[dayKey] as Map<String, dynamic>?;
  }

  bool _isDayOpen(DateTime date) {
    final data = _getHoursForDate(date);
    return data?['isOpen'] == true;
  }

  TimeOfDay _parseTime(String time) {
    final parts = time.split(':');
    return TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1]));
  }

  /// Snap selected time to opening hour if current time is outside range.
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

  /// Same rule as the former date picker's `selectableDayPredicate`:
  /// salon open that day, selected member not unavailable the whole day.
  bool _isPickableDay(DateTime date) {
    // Check if salon is open
    final wh = _getHoursForDate(date);
    if (wh == null || wh['isOpen'] != true) return false;
    // Check if selected member is unavailable the whole day
    if (_selectedMember != null) {
      if (_selectedMember!.isUnavailableOnDate(date)) return false;
    }
    return true;
  }

  // Month shown by the inline calendar (null = month of _selectedDate).
  DateTime? _calMonth;

  void _onDatePicked(DateTime picked) {
    setState(() {
      _selectedDate = picked;
      _timeChosen = false;
      _snapTimeToOpenHours();
    });
    _loadAppointments();
    _recomputeAppliedPromo();
  }

  /// Generate 30-min time slots from salon working hours for selected date.
  ///
  /// Filters past slots using the SALON's wall-clock time, not the
  /// device's. Without this, an owner on a device whose TZ lags behind
  /// the salon (e.g. emulator in UTC vs Casablanca +1) would see past
  /// slots offered as bookable — when "Book now" from a client card
  /// rendered 13:00 and 13:30 even though salon-local was already 13:46.
  List<String> _generateTimeSlots() {
    final data = _getHoursForDate(_selectedDate);
    if (data == null || data['isOpen'] != true) return [];
    final open = _parseTime(data['open'] as String);
    final close = _parseTime(data['close'] as String);
    final openMin = open.hour * 60 + open.minute;
    final closeMin = close.hour * 60 + close.minute;
    final slots = <String>[];
    // Use the salon's wall-clock-UTC now (matches our storage convention
    // and the existing pattern elsewhere in this file — cf. line 588).
    final salonNow = TimezoneHelper.salonWallClockNow(widget.salon.timezone);
    final isToday = _selectedDate.year == salonNow.year &&
        _selectedDate.month == salonNow.month &&
        _selectedDate.day == salonNow.day;
    final nowMin = salonNow.hour * 60 + salonNow.minute;
    for (int m = openMin; m < closeMin; m += 30) {
      if (isToday && m <= nowMin) continue;
      final h = m ~/ 60;
      final mm = m % 60;
      slots.add('${h.toString().padLeft(2, '0')}:${mm.toString().padLeft(2, '0')}');
    }
    return slots;
  }

  /// Total duration of selected pack (null if no pack selected)
  int? get _packDuration {
    if (_selectedPack == null) return null;
    final packServices = List<String>.from(_selectedPack!['services'] ?? []);
    final services = widget.salon.services;
    int total = 0;
    for (final sName in packServices) {
      final svc = services.cast<Map<String, dynamic>>().firstWhere(
        (s) => (s['name'] ?? s['title']) == sName,
        orElse: () => <String, dynamic>{},
      );
      total += ((svc['duration'] ?? 30) as int);
    }
    return total;
  }

  /// Check if the pack can be chained starting at [timeStr].
  bool _canChainPackAt(String timeStr) {
    if (_selectedPack == null) return true;
    final parts = timeStr.split(':');
    // Wall-clock-UTC so this matches the storage convention of
    // `appt.dateTime` (a 13:00 salon-local slot is stored as
    // `DateTime.utc(y,m,d,13,0)` literally). Building as local + later
    // `.toUtc()` would drift by the device's offset and miss conflicts.
    var cursor = DateTime.utc(_selectedDate.year, _selectedDate.month, _selectedDate.day,
        int.parse(parts[0]), int.parse(parts[1]));
    final packServices = List<String>.from(_selectedPack!['services'] ?? []);
    final services = widget.salon.services.cast<Map<String, dynamic>>();
    final simulatedBusy = <String, List<List<DateTime>>>{};

    for (final sName in packServices) {
      final svc = services.firstWhere(
        (s) => (s['name'] ?? s['title']) == sName,
        orElse: () => <String, dynamic>{'duration': 30},
      );
      final dur = (svc['duration'] as int?) ?? 30;
      final svcEnd = cursor.add(Duration(minutes: dur));

      final candidates = widget.teamMembers
          .where((m) => m.isActive && m.assignedServiceNames.contains(sName) && !m.isUnavailableOnDate(_selectedDate) && !_hitsUnavailableSlot(m, cursor, svcEnd))
          .toList();

      if (candidates.isEmpty) {
        cursor = svcEnd;
        continue;
      }

      bool found = false;
      for (final m in candidates) {
        final busy = _existingAppointments.any((a) {
          if (a.assignedMemberId != m.id) return false;
          // a.dateTime is already wall-clock-UTC; cursor/svcEnd are now
          // wall-clock-UTC too — compare directly.
          final aStart = a.dateTime;
          final aEnd = aStart.add(Duration(minutes: a.durationMinutes));
          return cursor.isBefore(aEnd) && svcEnd.isAfter(aStart);
        });
        final simBusy = (simulatedBusy[m.id] ?? []).any((r) =>
            cursor.isBefore(r[1]) && svcEnd.isAfter(r[0]));
        if (!busy && !simBusy) {
          simulatedBusy.putIfAbsent(m.id, () => []).add([cursor, svcEnd]);
          found = true;
          break;
        }
      }
      if (!found) return false;
      cursor = svcEnd;
    }
    return true;
  }

  /// Check if a time slot is blocked for the selected member (or pack chain).
  bool _isSlotBlocked(String timeStr) {
    if (_selectedService == null) return false;

    // Pack mode: check if the entire chain can be auto-assigned
    if (_selectedPack != null) {
      return !_canChainPackAt(timeStr);
    }

    if (_selectedMember == null) return false;
    final parts = timeStr.split(':');
    final h = int.parse(parts[0]);
    final m = int.parse(parts[1]);
    final duration = _packDuration ?? ((_selectedService!['duration'] as int?) ?? 30);
    // Wall-clock-UTC to match `appt.dateTime` storage convention.
    final slotStart = DateTime.utc(_selectedDate.year, _selectedDate.month, _selectedDate.day, h, m);
    final slotEnd = slotStart.add(Duration(minutes: duration));

    // Check member full-day unavailability (includes recurring days off)
    if (_selectedMember!.isUnavailableOnDate(_selectedDate)) return true;

    // Check member hourly unavailability
    final iso = '${_selectedDate.year}-${_selectedDate.month.toString().padLeft(2, '0')}-${_selectedDate.day.toString().padLeft(2, '0')}';
    final unavailSlots = _selectedMember!.unavailableSlots[iso] ?? [];
    for (final slot in unavailSlots) {
      final sp = slot.split('-');
      if (sp.length != 2) continue;
      final sParts = sp[0].split(':');
      final eParts = sp[1].split(':');
      final sMin = int.parse(sParts[0]) * 60 + int.parse(sParts[1]);
      final eMin = int.parse(eParts[0]) * 60 + int.parse(eParts[1]);
      final startMin = h * 60 + m;
      final endMin = startMin + duration;
      if (startMin < eMin && endMin > sMin) return true;
    }

    // Check existing appointments for this member. All four operands
    // are now wall-clock-UTC — direct comparison is correct.
    for (final appt in _existingAppointments) {
      if (appt.assignedMemberId != _selectedMember!.id) continue;
      final apptStart = appt.dateTime;
      final apptEnd = apptStart.add(Duration(minutes: appt.durationMinutes));
      if (slotStart.isBefore(apptEnd) && slotEnd.isAfter(apptStart)) return true;
    }

    return false;
  }

  /// Multi-service mode: auto-assign an available employee per service and
  /// create one appointment per service chained back-to-back. Mirrors
  /// _submitPack but iterates over the full service map (with price/duration
  /// already present) rather than looking up names in salon.services.
  Future<void> _submitMulti(String clientName, AppLocalizations? l) async {
    setState(() => _loading = true);
    try {
      final existing = await DatabaseService()
          .getSalonAppointmentsForDate(widget.salon.id, _selectedDate);

      // Wall-clock-UTC to match `appt.dateTime` storage convention.
      var cursor = DateTime.utc(
        _selectedDate.year, _selectedDate.month, _selectedDate.day,
        _selectedTime.hour, _selectedTime.minute,
      );

      final bookings = <Map<String, dynamic>>[];

      for (final svc in _selectedServices) {
        final sName = svc['name'] as String? ?? svc['title'] as String? ?? 'Service';
        final dur = (svc['duration'] as int?) ?? 30;
        final svcEnd = cursor.add(Duration(minutes: dur));

        final priority = List<String>.from(svc['memberPriority'] ?? []);
        final candidates = widget.teamMembers
            .where((m) =>
                m.isActive &&
                m.assignedServiceNames.contains(sName) &&
                !m.isUnavailableOnDate(_selectedDate) &&
                !_hitsUnavailableSlot(m, cursor, svcEnd))
            .toList();
        if (priority.isNotEmpty) {
          candidates.sort((a, b) {
            // memberPriority stores member IDs (team / services screens,
            // client app, site, Zayna) — sorting by name never matched.
            final aIdx = priority.indexOf(a.id);
            final bIdx = priority.indexOf(b.id);
            return (aIdx == -1 ? 999 : aIdx).compareTo(bIdx == -1 ? 999 : bIdx);
          });
        }

        TeamMemberModel? assigned;
        for (final m in candidates) {
          final busy = existing.any((a) {
            if (a.assignedMemberId != m.id) return false;
            final aStart = a.dateTime.toUtc();
            final aEnd = aStart.add(Duration(minutes: a.durationMinutes));
            return cursor.toUtc().isBefore(aEnd) && svcEnd.toUtc().isAfter(aStart);
          });
          final chainBusy = bookings.any((b) {
            if (b['memberId'] != m.id) return false;
            final bStart = b['start'] as DateTime;
            final bEnd = b['end'] as DateTime;
            return cursor.isBefore(bEnd) && svcEnd.isAfter(bStart);
          });
          if (!busy && !chainBusy) {
            assigned = m;
            break;
          }
        }

        if (assigned == null && candidates.isNotEmpty) {
          if (mounted) {
            _showError((AppLocalizations.of(context)?.tr('appointments_error_no_member_for') ?? 'Aucun employé disponible pour « {service} » à {time}')
                .replaceAll('{service}', sName)
                .replaceAll('{time}', '${cursor.hour.toString().padLeft(2, '0')}:${cursor.minute.toString().padLeft(2, '0')}'));
            setState(() => _loading = false);
          }
          return;
        }

        bookings.add({
          'service': svc,
          'member': assigned,
          'memberId': assigned?.id,
          'start': cursor,
          'end': svcEnd,
          'duration': dur,
        });
        cursor = svcEnd;
      }

      final clientWhatsapp = _clientWhatsappE164;
      // Distribute the promo discount proportionally across each
      // service-line appointment so the per-row prices sum back to the
      // total quoted to the walk-in. `_recomputeAppliedPromo` already
      // computed `_promoDiscount` against `_totalPrice`.
      final subtotal = _totalPrice;
      final groupId = const Uuid().v4();
      for (final b in bookings) {
        final svc = b['service'] as Map<String, dynamic>;
        final member = b['member'] as TeamMemberModel?;
        final svcPrice = (svc['price'] as num?)?.toDouble() ?? 0.0;
        final share = (subtotal > 0 && _promoDiscount > 0)
            ? _promoDiscount * (svcPrice / subtotal)
            : 0.0;
        final finalPrice = (svcPrice - share).clamp(0.0, svcPrice);
        final appointment = AppointmentModel(
          id: const Uuid().v4(),
          clientId: 'walk-in',
          salonId: widget.salon.id,
          salonName: widget.salon.name,
          serviceName: svc['name'] as String? ?? 'Service',
          price: finalPrice,
          groupId: groupId,
          dateTime: DateTime.utc(
            (b['start'] as DateTime).year,
            (b['start'] as DateTime).month,
            (b['start'] as DateTime).day,
            (b['start'] as DateTime).hour,
            (b['start'] as DateTime).minute,
          ),
          status: 'upcoming',
          createdAt: DateTime.now(),
          durationMinutes: b['duration'] as int,
          clientName: clientName,
          clientPhone: (clientWhatsapp != null && clientWhatsapp.isNotEmpty)
              ? clientWhatsapp
              : null,
          assignedMemberId: member?.id,
          assignedMemberName: member?.name,
        );
        await DatabaseService().createAppointment(appointment);
      }

      widget.onCreated();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) _showError(AppLocalizations.of(context)?.tr('common_error_retry') ?? 'Une erreur est survenue. Réessayez.');
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _submitPack(String clientName, AppLocalizations? l) async {
    final packServices = List<String>.from(_selectedPack!['services'] ?? []);
    final services = widget.salon.services.cast<Map<String, dynamic>>();
    final iso = '${_selectedDate.year}-${_selectedDate.month.toString().padLeft(2, '0')}-${_selectedDate.day.toString().padLeft(2, '0')}';

    setState(() => _loading = true);
    try {
      final existing = await DatabaseService()
          .getSalonAppointmentsForDate(widget.salon.id, _selectedDate);

      // Wall-clock-UTC to match `appt.dateTime` storage convention.
      var cursor = DateTime.utc(
        _selectedDate.year, _selectedDate.month, _selectedDate.day,
        _selectedTime.hour, _selectedTime.minute,
      );

      final bookings = <Map<String, dynamic>>[];

      for (final sName in packServices) {
        final svc = services.firstWhere(
          (s) => (s['name'] ?? s['title']) == sName,
          orElse: () => <String, dynamic>{'name': sName, 'duration': 30, 'price': 0},
        );
        final dur = (svc['duration'] as int?) ?? 30;
        final svcEnd = cursor.add(Duration(minutes: dur));

        // Find available member for this service, sorted by priority
        final priority = List<String>.from(svc['memberPriority'] ?? []);
        final candidates = widget.teamMembers
            .where((m) =>
                m.isActive &&
                m.assignedServiceNames.contains(sName) &&
                !m.isUnavailableOnDate(_selectedDate) &&
                !_hitsUnavailableSlot(m, cursor, svcEnd))
            .toList();
        // Sort by priority ranking
        if (priority.isNotEmpty) {
          candidates.sort((a, b) {
            // memberPriority stores member IDs (team / services screens,
            // client app, site, Zayna) — sorting by name never matched.
            final aIdx = priority.indexOf(a.id);
            final bIdx = priority.indexOf(b.id);
            return (aIdx == -1 ? 999 : aIdx).compareTo(bIdx == -1 ? 999 : bIdx);
          });
        }

        TeamMemberModel? assigned;
        for (final m in candidates) {
          // a.dateTime + cursor + svcEnd are all wall-clock-UTC now.
          final busy = existing.any((a) {
            if (a.assignedMemberId != m.id) return false;
            final aStart = a.dateTime;
            final aEnd = aStart.add(Duration(minutes: a.durationMinutes));
            return cursor.isBefore(aEnd) && svcEnd.isAfter(aStart);
          });
          // Check already planned bookings in this chain
          final chainBusy = bookings.any((b) {
            if (b['memberId'] != m.id) return false;
            final bStart = b['start'] as DateTime;
            final bEnd = b['end'] as DateTime;
            return cursor.isBefore(bEnd) && svcEnd.isAfter(bStart);
          });
          if (!busy && !chainBusy) {
            assigned = m;
            break;
          }
        }

        if (assigned == null && candidates.isNotEmpty) {
          if (mounted) {
            _showError((AppLocalizations.of(context)?.tr('appointments_error_no_member_for') ?? 'Aucun employé disponible pour « {service} » à {time}')
                .replaceAll('{service}', sName)
                .replaceAll('{time}', '${cursor.hour.toString().padLeft(2, '0')}:${cursor.minute.toString().padLeft(2, '0')}'));
            setState(() => _loading = false);
          }
          return;
        }

        bookings.add({
          'service': svc,
          'member': assigned,
          'memberId': assigned?.id,
          'start': cursor,
          'end': svcEnd,
          'duration': dur,
        });
        cursor = svcEnd;
      }

      // Create all appointments. The pack price is spread across its
      // services pro rata of their unit prices (same as the client app):
      // storing unit prices inflated revenue by the pack discount.
      final clientWhatsapp = _clientWhatsappE164;
      final packPrice = (_selectedPack!['price'] as num?)?.toDouble() ?? 0.0;
      final unitTotal = bookings.fold<double>(0, (sum, b) =>
          sum + (((b['service'] as Map)['price'] as num?)?.toDouble() ?? 0.0));
      final groupId = const Uuid().v4();
      for (final b in bookings) {
        final svc = b['service'] as Map<String, dynamic>;
        final member = b['member'] as TeamMemberModel?;
        final unit = (svc['price'] as num?)?.toDouble() ?? 0.0;
        final price = unitTotal > 0
            ? packPrice * unit / unitTotal
            : packPrice / bookings.length;
        final appointment = AppointmentModel(
          id: const Uuid().v4(),
          clientId: 'walk-in',
          salonId: widget.salon.id,
          salonName: widget.salon.name,
          serviceName: svc['name'] as String? ?? 'Service',
          price: double.parse(price.toStringAsFixed(2)),
          groupId: groupId,
          dateTime: b['start'] as DateTime,
          status: 'upcoming',
          createdAt: DateTime.now(),
          durationMinutes: b['duration'] as int,
          clientName: clientName,
          clientPhone: (clientWhatsapp != null && clientWhatsapp.isNotEmpty)
              ? clientWhatsapp
              : null,
          assignedMemberId: member?.id,
          assignedMemberName: member?.name,
        );
        await DatabaseService().createAppointment(appointment);
      }

      widget.onCreated();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) _showError(AppLocalizations.of(context)?.tr('common_error_retry') ?? 'Une erreur est survenue. Réessayez.');
    }
    if (mounted) setState(() => _loading = false);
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
    if (!_timeChosen) {
      _showError(l?.tr('appointments_pick_time') ?? 'Choisir un horaire');
      return;
    }
    // A salon without an active team (solo owner) books unassigned RDV.
    final hasActiveTeam = widget.teamMembers.any((m) => m.isActive);
    if (_selectedPack == null && !_isMultiService && _selectedMember == null && hasActiveTeam) {
      _showError(l?.tr('appointments_error_employee') ?? 'Veuillez sélectionner un employé');
      return;
    }

    // WhatsApp OTP intentionally skipped here. The OTP anti-saturation
    // feature exists to protect the salon's planning from fake bookings
    // posted by anonymous users via the public website / Zayna walk-in
    // flow. When the appointment is created from the Pro app, the
    // owner (or a trusted gérant) is the one entering the number, so
    // the fraud vector doesn't apply — and forcing the client to read
    // a code in front of the owner adds noisy friction. The number is
    // still saved on the appointment doc for messaging / waitlist.

    // Pack mode → auto-assign and create chained appointments
    if (_selectedPack != null) {
      await _submitPack(clientName, l);
      return;
    }
    // Multi-service mode → auto-assign like pack
    if (_isMultiService) {
      await _submitMulti(clientName, l);
      return;
    }
    if (!_isDayOpen(_selectedDate)) {
      _showError(l?.tr('appointments_error_closed') ?? 'Le salon est fermé ce jour-là');
      return;
    }
    // Check member unavailability
    final member = _selectedMember;
    if (member != null && member.isUnavailableOnDate(_selectedDate)) {
      _showError((l?.tr('appointments_error_unavailable_day') ?? '{name} est indisponible ce jour-là').replaceAll('{name}', member.name));
      return;
    }

    // Check if the selected time falls within an unavailable slot
    final isoDate =
        '${_selectedDate.year}-${_selectedDate.month.toString().padLeft(2, '0')}-${_selectedDate.day.toString().padLeft(2, '0')}';
    final duration = _packDuration ?? (_selectedService!['duration'] as int? ?? 30);
    final slots = member?.unavailableSlots[isoDate] ?? const <String>[];
    if (slots.isNotEmpty) {
      final startMin = _selectedTime.hour * 60 + _selectedTime.minute;
      final endMin = startMin + duration;
      for (final slot in slots) {
        final parts = slot.split('-');
        if (parts.length != 2) continue;
        final sp = parts[0].split(':');
        final ep = parts[1].split(':');
        final sMin = int.parse(sp[0]) * 60 + int.parse(sp[1]);
        final eMin = int.parse(ep[0]) * 60 + int.parse(ep[1]);
        if (startMin < eMin && endMin > sMin) {
          _showError((l?.tr('appointments_error_unavailable_slot') ?? '{name} est indisponible sur ce créneau ({slot})').replaceAll('{name}', (member?.name ?? '')).replaceAll('{slot}', '${parts[0]} - ${parts[1]}'));
          return;
        }
      }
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

      final serviceName = _selectedPack != null
          ? 'Pack: ${_selectedPack!['name'] ?? 'Pack'}'
          : (_selectedService!['name'] as String? ?? 'Service');
      final basePrice = _selectedPack != null
          ? (_selectedPack!['price'] as num?)?.toDouble() ?? 0.0
          : (_selectedService!['price'] as num?)?.toDouble() ?? 0.0;
      // Apply the auto-promo discount when one is currently applicable
      // (`_recomputeAppliedPromo` already vetted day/time/min/services).
      final price = (basePrice - _promoDiscount).clamp(0.0, basePrice);

      // Double-booking check
      final existing = await DatabaseService()
          .getSalonAppointmentsForDate(widget.salon.id, _selectedDate);
      final newStart = dateTime;
      final newEnd = dateTime.add(Duration(minutes: duration));
      final conflict = existing.where((a) {
        if (a.assignedMemberId != member?.id) return false;
        final aEnd = a.dateTime.add(Duration(minutes: a.durationMinutes));
        return newStart.isBefore(aEnd) && newEnd.isAfter(a.dateTime);
      }).firstOrNull;
      if (conflict != null) {
        final conflictTime =
            '${conflict.dateTime.hour.toString().padLeft(2, '0')}:${conflict.dateTime.minute.toString().padLeft(2, '0')}';
        if (mounted) {
          _showError(
              (l?.tr('appointments_error_conflict') ?? '{name} a déjà un RDV à {time}').replaceAll('{name}', (member?.name ?? '')).replaceAll('{time}', conflictTime));
          setState(() => _loading = false);
        }
        return;
      }

      final appointment = AppointmentModel(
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
        assignedMemberId: member?.id,
        assignedMemberName: member?.name,
      );

      await DatabaseService().createAppointment(appointment);
      // The team assignment notif is written server-side by
      // `onNewAppointment` (admin SDK bypasses the rule that rejects
      // `userId: team_*` from a client write).

      widget.onCreated();
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l?.tr('appointments_created_success') ?? 'RDV créé avec succès'),
            backgroundColor: AppColors.greenOk,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        _showError((l?.tr('common_error') ?? 'Erreur : {error}').replaceAll('{error}', '$e'));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: AppColors.redFg),
    );
  }

  Widget _buildServicePicker(AppLocalizations? l) {
    final categories = _serviceCategories;
    final filtered = _filteredServices;
    final visibleServices = _showAllServices ? filtered : filtered.take(4).toList();
    final packs = widget.salon.servicePacks;
    final showPacks = packs.isNotEmpty &&
        _activeServiceCategory == null &&
        _selectedServices.isEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Category chips
        if (categories.isNotEmpty) ...[
          ChipRow(
            items: [l?.tr('booking_all') ?? 'Tous', ...categories],
            selected: _activeServiceCategory == null
                ? 0
                : categories.indexOf(_activeServiceCategory!) + 1,
            onSelect: (i) => setState(() {
              _activeServiceCategory = i == 0 ? null : categories[i - 1];
              _showAllServices = false;
            }),
          ),
          const SizedBox(height: 4),
        ],

        // Packs (only when no category filter and no services selected)
        if (showPacks) ...[
          ...packs.map((pack) => _buildPackTile(pack, l)),
          const SizedBox(height: 2),
        ],

        // Service rows
        if (filtered.isEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              l?.tr('appointments_no_services') ?? 'Aucun service dans cette catégorie',
              style: AppText.muted(13),
            ),
          )
        else
          DividedList(
            children: [
              for (final svc in visibleServices) _buildServiceTile(svc, l),
            ],
          ),

        // "Voir plus" toggle
        if (filtered.length > 4)
          Center(
            child: TextButton(
              onPressed: () => setState(() => _showAllServices = !_showAllServices),
              child: Text(
                _showAllServices
                    ? (l?.tr('booking_see_less') ?? 'Voir moins')
                    : (l?.tr('booking_see_all_services') ?? 'Voir tous les services ({count})')
                        .replaceAll('{count}', filtered.length.toString()),
              ),
            ),
          ),

        // Summary bar when multi-service
        if (_selectedServices.length >= 2)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: InfoBox(
              icon: Icons.check_circle_rounded,
              bg: AppColors.greenSoft,
              text:
                  '${(l?.tr('appointments_n_services') ?? '{n} services').replaceAll('{n}', '${_selectedServices.length}')} · $_totalDuration min · ${CurrencyHelper.format(_totalPrice, widget.salon.currency)}',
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
    return ListRow(
      onTap: () => _toggleService(svc),
      leading: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          color: selected ? AppColors.green : Colors.white,
          borderRadius: BorderRadius.circular(7),
          border: selected
              ? null
              : Border.all(color: const Color(0xFFCFC8BB), width: 1.5),
        ),
        child: selected
            ? const Icon(Icons.check_rounded, size: 15, color: Colors.white)
            : null,
      ),
      title: name,
      subtitle: '$duration min',
      trailing: Text(
        CurrencyHelper.format(price, widget.salon.currency),
        style: AppText.body(14, w: FontWeight.w700),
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
      child: AppCard(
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
            _selectedMember = null;
          });
          _recomputeAppliedPromo();
        },
        padding: const EdgeInsets.all(12),
        color: selected ? AppColors.greenLight : AppColors.greenSoft,
        border: selected ? AppColors.green : null,
        child: Row(
          children: [
            const IconTile(Icons.inventory_2_outlined,
                bg: Colors.white, fg: AppColors.green, size: 38),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: AppText.body(14.5, w: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    '${(l?.tr('appointments_n_services') ?? '{n} services').replaceAll('{n}', '${packServices.length}')} · $totalDur min · ${CurrencyHelper.format(price, widget.salon.currency)}',
                    style: AppText.muted(12.5),
                  ),
                ],
              ),
            ),
            if (selected)
              const Icon(Icons.check_circle_rounded, color: AppColors.green, size: 22),
          ],
        ),
      ),
    );
  }

  Widget _buildMemberPicker(AppLocalizations? l) {
    if (_selectedService == null) {
      return Text(
        l?.tr('appointments_select_service_first') ?? 'Sélectionnez d\'abord un service',
        style: AppText.muted(13),
      );
    }
    // Pack mode OR multi-service mode → auto-assign
    if (_selectedPack != null || _isMultiService) {
      return InfoBox(
        icon: Icons.auto_awesome,
        bg: AppColors.greenSoft,
        text: l?.tr('appointments_auto_assign') ??
            'Attribution automatique des employés pour chaque service du pack',
      );
    }
    final serviceName = _selectedService?['name'] as String? ?? '';
    final filteredMembers = serviceName.isEmpty
        ? widget.teamMembers
        : widget.teamMembers
            .where((m) =>
                m.isActive && m.assignedServiceNames.contains(serviceName))
            .toList();
    if (filteredMembers.isEmpty) {
      return Text(
        l?.tr('appointments_no_employee_for_service') ?? 'Aucun employé assigné à ce service',
        style: AppText.muted(13),
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final m in filteredMembers)
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: GestureDetector(
                onTap: () => setState(() => _selectedMember = m),
                child: SizedBox(
                  width: 64,
                  child: Column(
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _selectedMember?.id == m.id
                                ? AppColors.green
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                        child: MemberAvatar(
                          name: m.name,
                          photoUrl: m.photoUrl,
                          radius: 24,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        m.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: AppText.body(12,
                            w: _selectedMember?.id == m.id
                                ? FontWeight.w700
                                : FontWeight.w600,
                            c: _selectedMember?.id == m.id
                                ? AppColors.greenDeep
                                : AppColors.textMuted),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Inline month calendar. Same bounds and predicate as the former
  /// date picker: today (device date) → +365 days, salon open that day,
  /// selected member not unavailable the whole day.
  Widget _buildCalendar() {
    final lang = Localizations.localeOf(context).languageCode;
    final today = DateUtils.dateOnly(DateTime.now());
    final last = today.add(const Duration(days: 365));
    final month = _calMonth ?? DateTime(_selectedDate.year, _selectedDate.month);
    final daysInMonth = DateUtils.getDaysInMonth(month.year, month.month);
    final lead = DateTime(month.year, month.month, 1).weekday - 1; // Monday first
    final canPrev = DateTime(month.year, month.month)
        .isAfter(DateTime(today.year, today.month));
    final canNext = !DateTime(month.year, month.month + 1, 1).isAfter(last);
    final salonNow = TimezoneHelper.salonWallClockNow(widget.salon.timezone);
    final weekdayFmt = DateFormat('EEEEE', lang);

    Widget navBtn(IconData icon, bool enabled, int delta) => IconButton(
          onPressed: enabled
              ? () => setState(() =>
                  _calMonth = DateTime(month.year, month.month + delta))
              : null,
          icon: Icon(icon,
              color: enabled ? AppColors.greenDeep : AppColors.textDisabled),
        );

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.divider, width: 1.5),
      ),
      child: Column(
        children: [
          Row(
            children: [
              navBtn(Icons.chevron_left_rounded, canPrev, -1),
              Expanded(
                child: Text(
                  toBeginningOfSentenceCase(
                          DateFormat('MMMM yyyy', lang).format(month)),
                  textAlign: TextAlign.center,
                  style: AppText.body(14.5, w: FontWeight.w700),
                ),
              ),
              navBtn(Icons.chevron_right_rounded, canNext, 1),
            ],
          ),
          const SizedBox(height: 4),
          GridView.count(
            crossAxisCount: 7,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            childAspectRatio: 1.15,
            children: [
              for (var i = 0; i < 7; i++)
                Center(
                  child: Text(
                    // 2024-01-01 is a Monday.
                    weekdayFmt.format(DateTime(2024, 1, 1 + i)).toUpperCase(),
                    style: AppText.body(11.5,
                        w: FontWeight.w700, c: AppColors.textMuted),
                  ),
                ),
              for (var i = 0; i < lead; i++) const SizedBox(),
              for (var d = 1; d <= daysInMonth; d++)
                Builder(builder: (_) {
                  final date = DateTime(month.year, month.month, d);
                  final enabled = !date.isBefore(today) &&
                      !date.isAfter(last) &&
                      _isPickableDay(date);
                  final isSel = date.year == _selectedDate.year &&
                      date.month == _selectedDate.month &&
                      date.day == _selectedDate.day;
                  final isToday = date.year == salonNow.year &&
                      date.month == salonNow.month &&
                      date.day == salonNow.day;
                  return GestureDetector(
                    onTap: enabled ? () => _onDatePicked(date) : null,
                    child: Container(
                      margin: const EdgeInsets.all(2),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isSel ? AppColors.green : null,
                        shape: BoxShape.circle,
                        border: isToday && !isSel
                            ? Border.all(color: AppColors.green, width: 1.5)
                            : null,
                      ),
                      child: Text(
                        '$d',
                        style: AppText.body(13.5,
                            w: isSel || isToday ? FontWeight.w700 : FontWeight.w500,
                            c: isSel
                                ? Colors.white
                                : (enabled
                                    ? AppColors.greenDeep
                                    : const Color(0xFFB9B3A8))),
                      ),
                    ),
                  );
                }),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final bottom = widget.asDialog ? 0.0 : MediaQuery.of(context).viewInsets.bottom;
    final lang = Localizations.localeOf(context).languageCode;
    final dateStr = DateFormat('EEE d MMM yyyy', lang).format(_selectedDate);
    final timeStr =
        '${_selectedTime.hour.toString().padLeft(2, '0')}:${_selectedTime.minute.toString().padLeft(2, '0')}';
    final currency = widget.salon.currency;

    final headerW = Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l?.tr('appointments_new_title') ?? 'Nouveau rendez-vous',
                        style: AppText.title(23),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        l?.tr('appointments_new_subtitle') ?? 'Ajoutez un rendez-vous reçu par téléphone ou WhatsApp',
                        style: AppText.muted(13),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                RoundIconButton(
                  icon: Icons.close_rounded,
                  bg: AppColors.beige,
                  size: 40,
                  onTap: () => Navigator.pop(context),
                ),
              ],
            );
    final submitW = _loading
                ? Container(
                    height: 54,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppColors.green.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(27),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              color: Colors.white, strokeWidth: 2),
                        ),
                        const SizedBox(width: 10),
                        Text(l?.tr('appointments_creating') ?? 'Création...',
                            style: AppText.body(15.5,
                                w: FontWeight.w700, c: Colors.white)),
                      ],
                    ),
                  )
                : PrimaryButton(
                    l?.tr('appointments_create') ?? 'Créer le rendez-vous',
                    icon: Icons.check_rounded,
                    onTap: _submit,
                  );
    final leftFields = <Widget>[
            // Client name
            AppField(
              label: l?.tr('appointments_client_name') ?? 'Nom du client *',
              hint: l?.tr('appointments_client_name_hint') ?? 'ex. Mohamed Alami',
              controller: _clientNameCtrl,
            ),
            const SizedBox(height: 16),

            // Client WhatsApp (saved on the appointment for messaging)
            FieldLabel(l?.tr('appointments_client_whatsapp') ?? 'WhatsApp'),
            CountryPhoneField(
              initialE164: _clientWhatsappE164,
              onChanged: (e164) {
                setState(() {
                  _clientWhatsappE164 = e164;
                });
              },
            ),
            const SizedBox(height: 18),

            // Service / Pack selection
            FieldLabel(
              l?.tr('appointments_service_label') ?? 'Service *',
              trailing: Text(
                (l?.tr('appointments_services_max') ?? '{n} sur 5 max.')
                    .replaceAll('{n}', '${_selectedServices.length}'),
                style: AppText.muted(12),
              ),
            ),
            _buildServicePicker(l),
            const SizedBox(height: 18),

            // Employee selection (filtered by selected service)
            FieldLabel(l?.tr('appointments_employee_label') ?? 'Employé *'),
            _buildMemberPicker(l),
            const SizedBox(height: 18),
    ];
    final rightFields = <Widget>[
            // Date
            FieldLabel(l?.tr('appointments_date_label') ?? 'Date *'),
            _buildCalendar(),
            const SizedBox(height: 18),

            // Time slots
            FieldLabel(
              l?.tr('appointments_time_label') ?? 'Heure *',
              trailing: Text(dateStr, style: AppText.muted(12)),
            ),
            Builder(builder: (_) {
              if (!_isDayOpen(_selectedDate)) {
                return InfoBox(
                  icon: Icons.warning_amber_rounded,
                  bg: AppColors.redBg,
                  fg: AppColors.redFg,
                  text: l?.tr('appointments_salon_closed') ?? 'Le salon est fermé ce jour-là',
                );
              }
              final slots = _generateTimeSlots();
              final morning =
                  slots.where((t) => int.parse(t.split(':')[0]) < 12).toList();
              final afternoon =
                  slots.where((t) => int.parse(t.split(':')[0]) >= 12).toList();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (morning.isNotEmpty) ...[
                    _timeSlotSection(
                      label: l?.tr('appointments_morning') ?? 'Matin',
                      slots: morning,
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (afternoon.isNotEmpty)
                    _timeSlotSection(
                      label: l?.tr('appointments_afternoon') ?? 'Après-midi',
                      slots: afternoon,
                    ),
                ],
              );
            }),

            // Summary
            if (_selectedService != null) ...[
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                decoration: BoxDecoration(
                  color: AppColors.beige,
                  borderRadius: BorderRadius.circular(AppRadius.card),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SectionLabel(l?.tr('appointments_summary') ?? 'Résumé'),
                    if (_selectedPack != null)
                      KvRow(
                        'Pack: ${_selectedPack!['name']} · ${_packDuration ?? 0} min',
                        CurrencyHelper.format((_selectedPack!['price'] as num?)?.toDouble() ?? 0, currency),
                      )
                    else if (_selectedServices.isNotEmpty)
                      for (final s in _selectedServices)
                        KvRow(
                          '${s['name'] ?? s['title'] ?? ''} · ${(s['duration'] as int?) ?? 30} min',
                          CurrencyHelper.format((s['price'] as num?)?.toDouble() ?? 0, currency),
                        )
                    else
                      KvRow(
                        '${_selectedService!['name']} · ${_selectedService!['duration'] ?? 30} min',
                        CurrencyHelper.format((_selectedService!['price'] as num?)?.toDouble() ?? 0, currency),
                      ),
                    if (_appliedPromo != null && _promoDiscount > 0)
                      KvRow(
                        '${_appliedPromo!.title} (-${_appliedPromo!.discountPercent!.toStringAsFixed(0)}%)',
                        '-${CurrencyHelper.format(_promoDiscount, currency)}',
                      ),
                    if (_selectedMember != null)
                      KvRow(
                        l?.tr('appointments_detail_employee') ?? 'Employé',
                        _selectedMember!.name,
                      ),
                    KvRow(
                      l?.tr('appointments_detail_datetime') ?? 'Date et heure',
                      _timeChosen ? '$dateStr · $timeStr' : dateStr,
                    ),
                    const Divider(color: Color(0xFFE2DBCF)),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(l?.tr('appointments_total') ?? 'Total',
                              style: AppText.body(14, w: FontWeight.w700)),
                        ),
                        Text(
                          CurrencyHelper.format(
                            _selectedPack != null
                                ? (_selectedPack!['price'] as num?)?.toDouble() ?? 0
                                : (_totalPrice - _promoDiscount).clamp(0.0, _totalPrice),
                            currency,
                          ),
                          style: AppText.display(24),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
    ];

    // Web dashboard: 880 px dialog, client + service + staff on the left,
    // date + time + summary on the right, submit in a footer bar.
    if (widget.asDialog && MediaQuery.sizeOf(context).width >= 1100) {
      return Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(24, 22, 24, 16), child: headerW),
        const Divider(height: 1, color: AppColors.divider),
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 20, 14, 24),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: leftFields),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(14, 20, 24, 24),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rightFields),
              ),
            ),
          ]),
        ),
        const Divider(height: 1, color: AppColors.divider),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 16),
          child: Row(children: [const Spacer(), SizedBox(width: 280, child: submitW)]),
        ),
      ]);
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(22, widget.asDialog ? 22 : 0, 22, bottom + 24),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Handle (bottom sheet only)
            if (!widget.asDialog)
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDDD6CA),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            headerW,
            const SizedBox(height: 20),
            ...leftFields,
            ...rightFields,
            const SizedBox(height: 20),
            submitW,
          ],
        ),
      ),
    );
  }

  Widget _timeSlotSection({
    required String label,
    required List<String> slots,
  }) {
    final selectedStr =
        '${_selectedTime.hour.toString().padLeft(2, '0')}:${_selectedTime.minute.toString().padLeft(2, '0')}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label.toUpperCase(), style: AppText.label(c: AppColors.textMuted)),
            const SizedBox(width: 8),
            Text(
              (AppLocalizations.of(context)?.tr('appointments_slots_count') ?? '{count} créneaux').replaceAll('{count}', '${slots.length}'),
              style: AppText.muted(11.5),
            ),
          ],
        ),
        const SizedBox(height: 8),
        LayoutBuilder(builder: (context, c) {
          const gap = 8.0;
          final cols = (c.maxWidth / 84).floor().clamp(4, 7);
          final w = (c.maxWidth - gap * (cols - 1)) / cols;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final time in slots)
                Builder(builder: (_) {
                  final isSelected = _timeChosen && selectedStr == time;
                  final isBlocked = _isSlotBlocked(time);
                  return GestureDetector(
                    onTap: isBlocked
                        ? null
                        : () {
                            final parts = time.split(':');
                            setState(() {
                              _selectedTime = TimeOfDay(
                                hour: int.parse(parts[0]),
                                minute: int.parse(parts[1]),
                              );
                              _timeChosen = true;
                            });
                            _recomputeAppliedPromo();
                          },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      width: w,
                      height: 42,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isBlocked
                            ? const Color(0xFFEFECE6)
                            : isSelected
                                ? AppColors.green
                                : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: isBlocked || isSelected
                            ? null
                            : Border.all(color: AppColors.border),
                        boxShadow: isSelected && !isBlocked
                            ? AppShadows.cta
                            : null,
                      ),
                      child: Text(
                        time,
                        style: AppText.body(13.5,
                                w: FontWeight.w700,
                                c: isBlocked
                                    ? const Color(0xFFB9B3A8)
                                    : isSelected
                                        ? Colors.white
                                        : AppColors.greenDeep)
                            .copyWith(
                                decoration: isBlocked
                                    ? TextDecoration.lineThrough
                                    : null),
                      ),
                    ),
                  );
                }),
            ],
          );
        }),
      ],
    );
  }
}

// ─── Blacklist Tile (used in the appointment fiche) ──────────────────────────

class _BlacklistTile extends StatefulWidget {
  const _BlacklistTile({required this.appointment, this.closeOnDone = true});
  final AppointmentModel appointment;

  /// Closes the enclosing sheet / dialog after a toggle (false in the
  /// tablet detail panel, which is not a route).
  final bool closeOnDone;

  @override
  State<_BlacklistTile> createState() => _BlacklistTileState();
}

class _BlacklistTileState extends State<_BlacklistTile> {
  bool? _isBlocked;

  @override
  void initState() {
    super.initState();
    _checkBlacklist();
  }

  Future<void> _checkBlacklist() async {
    final a = widget.appointment;
    final blocked = await DatabaseService().isBlacklisted(
      a.salonId,
      phone: a.clientPhone,
      userId: a.clientId != 'walk-in' ? a.clientId : null,
    );
    if (mounted) setState(() => _isBlocked = blocked);
  }

  Future<void> _toggleBlacklist() async {
    final l = AppLocalizations.of(context);
    final a = widget.appointment;

    if (_isBlocked == true) {
      // Remove from blacklist
      final blacklist = await DatabaseService().getBlacklist(a.salonId);
      final entry = blacklist.firstWhere(
        (e) =>
            (a.clientPhone != null && e['phone'] == a.clientPhone) ||
            (a.clientId != 'walk-in' && e['userId'] == a.clientId),
        orElse: () => {},
      );
      if (entry.isNotEmpty) {
        await DatabaseService().removeFromBlacklist(a.salonId, entry);
        if (mounted) {
          setState(() => _isBlocked = false);
          final messenger = ScaffoldMessenger.of(context);
          if (widget.closeOnDone) Navigator.pop(context);
          messenger.showSnackBar(
            SnackBar(
              content: Text(l?.tr('clients_bl_unblock') ?? 'Client débloqué'),
              backgroundColor: AppColors.greenOk,
            ),
          );
        }
      }
    } else {
      // Add to blacklist
      final confirm = await showConfirm(
        context,
        icon: Icons.block,
        title: l?.tr('clients_block_title') ?? 'Bloquer ce client ?',
        text: (l?.tr('clients_block_msg') ?? '{name} ne pourra plus réserver dans votre salon.')
            .replaceAll('{name}', a.clientName ?? a.clientPhone ?? ''),
        confirm: l?.tr('clients_block') ?? 'Bloquer',
        cancel: l?.tr('common_cancel') ?? 'Annuler',
      );

      if (confirm) {
        final entry = <String, dynamic>{
          'name': a.clientName ?? a.clientPhone ?? '—',
          'blockedAt': Timestamp.now(),
        };
        if (a.clientPhone != null && a.clientPhone!.isNotEmpty) {
          entry['phone'] = a.clientPhone!;
        }
        if (a.clientId != 'walk-in') {
          entry['userId'] = a.clientId;
        }
        await DatabaseService().addToBlacklist(a.salonId, entry);
        if (mounted) {
          setState(() => _isBlocked = true);
          final messenger = ScaffoldMessenger.of(context);
          if (widget.closeOnDone) Navigator.pop(context);
          messenger.showSnackBar(
            SnackBar(
              content: Text(
                (l?.tr('clients_blocked_success') ?? '{name} a été bloqué')
                    .replaceAll('{name}', a.clientName ?? ''),
              ),
              backgroundColor: AppColors.redFg,
            ),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    if (_isBlocked == null) {
      return const SizedBox(height: 54, child: Center(child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.textDisabled))));
    }

    final isBlocked = _isBlocked!;
    return ListRow(
      minHeight: 54,
      leading: IconTile(
        isBlocked ? Icons.lock_open_rounded : Icons.block,
        bg: isBlocked ? AppColors.greenLight : AppColors.redBg,
        fg: isBlocked ? AppColors.greenOk : AppColors.redFg,
        size: 34,
        radius: 11,
      ),
      title: isBlocked
          ? (l?.tr('clients_bl_unblock') ?? 'Débloquer')
          : (l?.tr('clients_block') ?? 'Bloquer'),
      titleColor: isBlocked ? AppColors.greenOk : AppColors.redFg,
      chevron: true,
      onTap: _toggleBlacklist,
    );
  }
}

/// True when [start, end) (wall-clock-UTC) overlaps one of the member's
/// hourly unavailability slots ("HH:mm-HH:mm") on that day. Pack and
/// multi-service auto-assignment used to ignore these slots.
bool _hitsUnavailableSlot(TeamMemberModel m, DateTime start, DateTime end) {
  final iso = '${start.year}-${start.month.toString().padLeft(2, '0')}'
      '-${start.day.toString().padLeft(2, '0')}';
  final slots = m.unavailableSlots[iso] ?? const <String>[];
  if (slots.isEmpty) return false;
  final sMin = start.hour * 60 + start.minute;
  final eMin = sMin + end.difference(start).inMinutes;
  for (final slot in slots) {
    final parts = slot.split('-');
    if (parts.length != 2) continue;
    final a = parts[0].split(':');
    final b = parts[1].split(':');
    if (a.length != 2 || b.length != 2) continue;
    final from = (int.tryParse(a[0]) ?? 0) * 60 + (int.tryParse(a[1]) ?? 0);
    final to = (int.tryParse(b[0]) ?? 0) * 60 + (int.tryParse(b[1]) ?? 0);
    if (sMin < to && eMin > from) return true;
  }
  return false;
}
