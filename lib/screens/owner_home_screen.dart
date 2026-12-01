import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../models/appointment_model.dart';
import '../models/salon_model.dart';
import '../providers/auth_providers.dart';
import '../providers/owner_providers.dart';
import '../providers/team_providers.dart';
import '../services/database_service.dart';
import '../services/app_localizations.dart';
import '../utils/currency_helper.dart';
import '../utils/timezone_helper.dart';
import 'owner_appointments_screen.dart' show OwnerAppointmentTile;
import 'conversations_screen.dart' show ConversationsScreen;
import 'notifications_screen.dart' show NotificationsScreen;
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import '../widgets/free_limit.dart';
import '../services/claim_intent.dart';
import 'claim_onboarding_screen.dart' show ClaimPendingBanner;
import '../widgets/member_avatar.dart';
import '../widgets/owner_tasks_card.dart';
import '../widgets/owner_setup_card.dart';
import '../providers/owner_tasks_provider.dart';
import '../config/site_config.dart';
import '../l10n/sub_ai_strings.dart';
import '../widgets/ai_assistant_carousel.dart';
import '../widgets/proposed_plan.dart';
import 'subscriptions/subscriptions_page.dart';
import 'owner_promotions_screen.dart';
import 'owner_services_screen.dart';
import 'owner_clients_screen.dart';
import '../providers/setup_tasks_provider.dart';

class OwnerHomeScreen extends ConsumerStatefulWidget {
  const OwnerHomeScreen({super.key});

  // Open/closed badge in the salon's own time zone, honouring holiday
  // closures (closedDates) — the device clock was used before.
  static bool _isOpen(SalonModel salon) {
    const dayNames = [
      'lundi',
      'mardi',
      'mercredi',
      'jeudi',
      'vendredi',
      'samedi',
      'dimanche',
    ];
    final hours = salon.workingHours;
    final now = TimezoneHelper.salonNow(salon.timezone);
    if (salon.isClosedOnDate(now)) return false;
    final dayData = hours[dayNames[now.weekday - 1]] as Map<String, dynamic>?;
    if (dayData == null || dayData['isOpen'] != true) return false;
    try {
      final op = (dayData['open'] as String).split(':');
      final cl = (dayData['close'] as String).split(':');
      final nowMin = now.hour * 60 + now.minute;
      final openMin = int.parse(op[0]) * 60 + int.parse(op[1]);
      final closeMin = int.parse(cl[0]) * 60 + int.parse(cl[1]);
      return nowMin >= openMin && nowMin < closeMin;
    } catch (_) {
      return false;
    }
  }

  // [dt] is wall-clock-UTC; compare with the salon's wall-clock "now".
  static bool _isToday(DateTime dt, String? tz) {
    final n = TimezoneHelper.salonWallClockNow(tz);
    return dt.year == n.year && dt.month == n.month && dt.day == n.day;
  }

  @override
  ConsumerState<OwnerHomeScreen> createState() => _OwnerHomeScreenState();
}

class _OwnerHomeScreenState extends ConsumerState<OwnerHomeScreen> {
  // Stable keys so stateful cards (AI summary, revenue period, collapsed
  // state…) keep their state when the grid re-flows (cards appear /
  // disappear as providers load, 1 ↔ 2 columns on tablet).
  final _tasksKey = GlobalKey();
  final _byEmployeeKey = GlobalKey();
  final _aiKey = GlobalKey();
  final _setupKey = GlobalKey();
  final _linkKey = GlobalKey();

  /// RDV du jour affichés avant « Afficher plus ».
  static const _todayPreview = 5;
  bool _showAllToday = false;

  /// Rafraîchit l'accueil chaque minute : un RDV terminé sort de la liste du jour.
  Timer? _minuteTick;

  @override
  void initState() {
    super.initState();
    _minuteTick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _minuteTick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final userAsync = ref.watch(userModelProvider);
    final salonAsync = ref.watch(ownerSalonProvider);
    // Bounded last-7d + next-7d window — covers today's RDV, current
    // week stats and the recent-5 widget without scanning lifetime
    // appointments (saves N reads per dashboard open).
    final appointmentsAsync = ref.watch(ownerHomeAppointmentsProvider);
    final activeMember = ref.watch(activeTeamMemberProvider);

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: userAsync.when(
          loading: () => const Center(
            child: CircularProgressIndicator(color: AppColors.green),
          ),
          error: (e, _) => Center(
            child: Text(
              (AppLocalizations.of(context)?.tr('common_error') ??
                      'Erreur : {error}')
                  .replaceAll('{error}', '$e'),
            ),
          ),
          data: (user) {
            final l = AppLocalizations.of(context);
            final tablet = isTablet(context);
            final lang = Localizations.localeOf(context).languageCode;
            final userName =
                activeMember?.name ??
                user?.fullName ??
                (l?.tr('home_owner') ?? 'Propriétaire');
            final salon = salonAsync.valueOrNull;
            final appointments = appointmentsAsync.valueOrNull ?? [];
            // Owner-only blocks (gérants don't see them).
            final isOwner = activeMember?.role != 'gerant';
            final currency = salon?.currency ?? 'MAD';

            // RDV à venir du jour, sans ceux déjà terminés (heure de fin passée,
            // en heure murale du salon — dateTime est en wall-clock-UTC).
            final wallNow = TimezoneHelper.salonWallClockNow(salon?.timezone);
            final todayUpcoming =
                appointments
                    .where(
                      (a) =>
                          OwnerHomeScreen._isToday(
                            a.dateTime,
                            salon?.timezone,
                          ) &&
                          a.status == 'upcoming' &&
                          a.dateTime
                              .add(Duration(minutes: a.durationMinutes))
                              .isAfter(wallNow),
                    )
                    .toList()
                  ..sort((a, b) => a.dateTime.compareTo(b.dateTime));

            // Current-month revenue + completed count come from dedicated
            // server-side providers (see ownerCurrentMonth* providers).

            // Weekly stats — wall-clock-UTC day buckets (Mon..Sun) in the salon
            // TZ. Day index from calendar dates, not `difference().inDays`,
            // which truncated toward zero and folded last Sunday into Monday.
            // Cancelled / no-show RDV are not activity.
            final now = TimezoneHelper.salonWallClockNow(salon?.timezone);
            final weekStart = DateTime.utc(
              now.year,
              now.month,
              now.day,
            ).subtract(Duration(days: now.weekday - 1));
            final todayDay = DateTime.utc(now.year, now.month, now.day);
            final yesterdayDay = DateTime.utc(now.year, now.month, now.day - 1);
            final weekDayCounts = List.filled(7, 0);
            final weekDayRevenue = List.filled(7, 0.0);
            // Hero: today's / yesterday's completed revenue (same window).
            double yesterdayRevenue = 0;
            int todayCompleted = 0;
            for (final a in appointments) {
              if (a.status == 'cancelled' || a.status == 'no_show') continue;
              final day = DateTime.utc(
                a.dateTime.year,
                a.dateTime.month,
                a.dateTime.day,
              );
              final diff = day.difference(weekStart).inHours ~/ 24;
              if (!day.isBefore(weekStart) && diff < 7) {
                weekDayCounts[diff]++;
                if (a.status == 'completed') weekDayRevenue[diff] += a.price;
              }
              if (a.status == 'completed') {
                if (day == todayDay) todayCompleted++;
                if (day == yesterdayDay) yesterdayRevenue += a.price;
              }
            }
            final weekRevenue = weekDayRevenue.fold<double>(0, (s, v) => s + v);
            final weekTotal = weekDayCounts.fold<int>(0, (s, v) => s + v);
            final todayIndex = now.weekday - 1;
            // Narrow localized weekday names, Monday first (2024-01-01 = Mon).
            final dayLabels = List.generate(
              7,
              (i) => DateFormat(
                'EEEEE',
                lang,
              ).format(DateTime.utc(2024, 1, 1 + i)),
            );

            final hasTasks = ref.watch(ownerTasksProvider).isNotEmpty;
            final hasSetup =
                isOwner && ref.watch(setupTasksProvider).isNotEmpty;

            // ── Today's appointments ────────────────────────────────
            Widget todaySection({bool compact = false}) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SectionLabel(
                  l?.tr('home_today_appointments') ??
                      "Rendez-vous d'aujourd'hui",
                  count: todayUpcoming.isEmpty ? null : todayUpcoming.length,
                ),
                const SizedBox(height: 8),
                if (appointmentsAsync.isLoading)
                  const _LoadingCard()
                else if (todayUpcoming.isEmpty)
                  EmptyState(
                    icon: Icons.calendar_today_outlined,
                    // Inside the dashboard card: no second card around it.
                    boxed: !compact,
                    title:
                        l?.tr('home_no_appointments_today') ??
                        "Aucun rendez-vous prévu aujourd'hui",
                  )
                else
                  // Same tile (and action sheet) as the RDV tab: tap
                  // → mark done / no-show / WhatsApp / reschedule…
                ...[
                  for (final a in (_showAllToday
                      ? todayUpcoming
                      : todayUpcoming.take(_todayPreview)))
                    OwnerAppointmentTile(
                      key: ValueKey(a.id),
                      appointment: a,
                      compact: compact,
                      // Flux temps réel : rien à relancer.
                      onStatusChanged: () {},
                    ),
                  if (todayUpcoming.length > _todayPreview)
                    Center(
                      child: TextButton.icon(
                        onPressed: () =>
                            setState(() => _showAllToday = !_showAllToday),
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.green,
                        ),
                        icon: Icon(
                          _showAllToday
                              ? Icons.keyboard_arrow_up_rounded
                              : Icons.keyboard_arrow_down_rounded,
                        ),
                        label: Text(
                          _showAllToday
                              ? (l?.tr('home_today_show_less') ??
                                    'Afficher moins')
                              : (l?.tr('home_today_show_more') ??
                                        'Afficher plus ({n})')
                                    .replaceAll(
                                      '{n}',
                                      '${todayUpcoming.length - _todayPreview}',
                                    ),
                        ),
                      ),
                    ),
                ],
              ],
            );

            final revenueMonthCard = Consumer(
                builder: (context, ref, _) {
                  final revenueAsync = ref.watch(
                    ownerCurrentMonthRevenueProvider,
                  );
                  return _RevenueCard(
                    monthlyRevenue: revenueAsync.valueOrNull ?? 0,
                    salon: salon,
                    loading: revenueAsync.isLoading,
                  );
                },
              );
            final byEmployeeCard = _RevenueByEmployeeCard(
              key: _byEmployeeKey,
              salon: salon,
              homeAppointments: appointmentsAsync.valueOrNull ?? const [],
              currency: currency,
            );
            final weeklyCard = _WeeklyChart(
              dayCounts: weekDayCounts,
              weekTotal: weekTotal,
              weekRevenue: weekRevenue,
              currency: currency,
              todayIndex: todayIndex,
              dayLabels: dayLabels,
            );
            // AI Summary (hidden for new salons with no appointments)
            final showAi = salon != null && appointments.isNotEmpty;

            // Card order (1 column phone, 2 on tablet).
            // User choice: salon link + setup first, then the daily cards.
            final cards = <Widget>[
              // Salon web link
              if (salon != null) _SalonLinkCard(key: _linkKey, salon: salon),
              // Setup card — owner only. Gerants don't need the
              // onboarding tasks (salon setup is owner's responsibility).
              if (hasSetup) OwnerSetupCard(key: _setupKey),
              // Tasks to do (hidden when empty) — right under setup (user choice).
              if (hasTasks) OwnerTasksCard(key: _tasksKey),
              todaySection(),
              revenueMonthCard,
              byEmployeeCard,
              weeklyCard,
              if (showAi) _AISummaryCard(key: _aiKey, salonId: salon.id),
            ];

            final hero = _HeroCard(
              todayRevenue: weekDayRevenue[todayIndex],
              yesterdayRevenue: yesterdayRevenue,
              todayCompleted: todayCompleted,
              upcoming: todayUpcoming.length,
              weekRevenue: weekDayRevenue,
              todayIndex: todayIndex,
              dayLabels: dayLabels,
              currency: currency,
              loading: appointmentsAsync.isLoading,
            );
            final statTiles = <Widget>[
              StatTile(
                icon: Icons.calendar_today_outlined,
                // All of today's bookings (done + to come), not
                // only the upcoming ones: it read 0 by evening.
                value: appointmentsAsync.hasValue
                    ? '${appointments.where((a) => OwnerHomeScreen._isToday(a.dateTime, salon?.timezone) && a.status != 'cancelled' && a.status != 'no_show').length}'
                    : '…',
                label: l?.tr('home_today') ?? "Aujourd'hui",
              ),
              Consumer(
                builder: (context, ref, _) {
                  final countAsync = ref.watch(
                    ownerCurrentMonthCompletedCountProvider,
                  );
                  return StatTile(
                    icon: Icons.check_rounded,
                    // Keep the last count while it refreshes.
                    value: countAsync.hasValue
                        ? '${countAsync.valueOrNull ?? 0}'
                        : (countAsync.hasError ? '—' : '…'),
                    label:
                        l?.tr('home_completed_month') ??
                        'Terminés ce mois',
                  );
                },
              ),
              StatTile(
                icon: Icons.star_outline_rounded,
                iconBg: AppColors.goldBg,
                iconFg: AppColors.goldFg,
                value: salon?.rating != null
                    ? salon!.rating.toStringAsFixed(1)
                    : '—',
                label: l?.tr('home_rating') ?? 'Note',
              ),
            ];

            // ── Offre gratuite : widget « Limite bientôt atteinte » ──
            // De 80 à 99 RDV finalisés, propriétaire seulement (le bandeau
            // rouge du blocage est posé par MainAppScaffold).
            final claim = ref.watch(listingClaimStatusProvider).valueOrNull;
            final Widget capBanners = Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // « C'est mon salon » en attente de vérification (fixe /
                // ancien numéro).
                if (isOwner && claim != null && claim['status'] == 'pending')
                  Padding(
                    padding: const EdgeInsets.only(bottom: 20),
                    child: ClaimPendingBanner(claim: claim),
                  ),
                if (salon != null && isOwner && salon.isFreeLimitNear)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 20),
                    child: FreeLimitNearBanner(salon: salon),
                  ),
              ],
            );

            final header = _HomeHeader(
              userName: userName,
              photoUrl: activeMember?.photoUrl ?? user?.profileImageUrl,
              salon: salon,
              // Salon et RDV sont des flux temps réel : seules les
              // agrégations (requêtes ponctuelles) sont relancées.
              onRefresh: () {
                ref.invalidate(ownerCurrentMonthRevenueProvider);
                ref.invalidate(ownerCurrentMonthCompletedCountProvider);
              },
            );

            final hPad = tablet ? 28.0 : 20.0;

            return LayoutBuilder(builder: (context, box) {
            if (box.maxWidth >= 1000) {
              // ── Web dashboard grid (Claude Design « Accueil ») ──
              Widget row(List<(int, Widget?)> cells) {
                final present = [for (final c in cells) if (c.$2 != null) c];
                if (present.isEmpty) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < present.length; i++) ...[
                          if (i > 0) const SizedBox(width: 16),
                          Expanded(flex: present[i].$1, child: present[i].$2!),
                        ],
                      ],
                    ),
                  ),
                );
              }

              return ListView(
                padding: const EdgeInsets.fromLTRB(28, 20, 28, 40),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1280),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          header,
                          const SizedBox(height: 16),
                          capBanners,
                          row([
                            if (isOwner) (6, hero),
                            for (final t in statTiles) (2, t),
                          ]),
                          row([
                            (8, hasSetup ? OwnerSetupCard(key: _setupKey, columns: 2) : null),
                            (4, hasTasks ? OwnerTasksCard(key: _tasksKey, framed: true) : null),
                          ]),
                          row([
                            (4, AppCard(child: todaySection(compact: true))),
                            (4, byEmployeeCard),
                            (4, showAi ? _AISummaryCard(key: _aiKey, salonId: salon.id) : null),
                          ]),
                          row([
                            (4, salon != null ? _SalonLinkCard(key: _linkKey, salon: salon) : null),
                            (4, revenueMonthCard),
                            (4, weeklyCard),
                          ]),
                          const _AddOnServicesSection(),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            }
            return RefreshIndicator(
              color: AppColors.green,
              onRefresh: () async {
                ref.invalidate(ownerCurrentMonthRevenueProvider);
                ref.invalidate(ownerCurrentMonthCompletedCountProvider);
                await Future.delayed(const Duration(milliseconds: 500));
              },
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(hPad, tablet ? 24 : 12, hPad, 32),
                children: [
                  header,
                  const SizedBox(height: 16),
                  // Alertes propriétaire (offre gratuite, revendication)
                  // juste sous l'en-tête (maquette « Limite 100 RDV », A).
                  capBanners,

                  // ── Hero: collected today + 7-day bars (owner) ──────
                  if (isOwner) ...[hero, const SizedBox(height: 12)],

                  // ── Quick stats ──────────────────────────────────────
                  // Same height for the 3 tiles (labels may wrap).
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < statTiles.length; i++) ...[
                          if (i > 0) const SizedBox(width: 10),
                          Expanded(child: statTiles[i]),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  ResponsiveGrid(
                    tabletColumns: 2,
                    gap: tablet ? 16 : 20,
                    children: cards,
                  ),

                  // ── Add-on services (premium Mon Salon offerings) ───
                  const _AddOnServicesSection(),
                ],
              ),
            );
            });
          },
        ),
      ),
    );
  }
}

// ─── Header ──────────────────────────────────────────────────────────────────
//
// Date line + notifications / messages / profile avatar (phone only — on
// tablet the shell sidebar already carries them) + big greeting.

class _HomeHeader extends ConsumerWidget {
  const _HomeHeader({
    required this.userName,
    required this.photoUrl,
    required this.salon,
    this.onRefresh,
  });

  final String userName;
  final String? photoUrl;
  final SalonModel? salon;

  /// Large screens (no pull-to-refresh): refresh button on the right.
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final tablet = isTablet(context);
    final codeSession = ref.watch(employeeSessionProvider).valueOrNull != null;
    final rawDate = DateFormat(
      "EEEE d MMMM yyyy",
      Localizations.localeOf(context).languageCode,
    ).format(DateTime.now());
    final date = rawDate.isEmpty
        ? rawDate
        : '${rawDate[0].toUpperCase()}${rawDate.substring(1)}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                date,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.body(
                  13,
                  w: FontWeight.w600,
                  c: AppColors.textMuted,
                ),
              ),
            ),
            if (!tablet) ...[
              // Notifications bell with unread badge
              _HeaderIconButton(
                icon: CupertinoIcons.bell,
                badge:
                    ref.watch(unreadNotificationsCountProvider).valueOrNull ??
                    0,
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const NotificationsScreen(),
                    ),
                  );
                },
              ),
              // Messages shortcut with unread badge (not for code sessions)
              if (!codeSession) ...[
                const SizedBox(width: 8),
                _HeaderIconButton(
                  icon: CupertinoIcons.chat_bubble,
                  badge:
                      ref.watch(unreadMessagesCountProvider).valueOrNull ?? 0,
                  onTap: () {
                    // ConversationsScreen needs the salon id
                    // (it force-unwraps it): ignore taps until
                    // the salon is loaded instead of crashing.
                    final s = salon;
                    if (s == null) return;
                    final uid =
                        ref.read(authStateProvider).valueOrNull?.uid ?? '';
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => ConversationsScreen(
                          currentUserId: uid,
                          isClient: false,
                          salonId: s.id,
                        ),
                      ),
                    );
                  },
                ),
              ],
              const SizedBox(width: 12),
              // Avatar = profile switcher (shared device). A code-logged
              // employee has no other profile: the avatar is just an avatar.
              GestureDetector(
                onTap: codeSession
                    ? null
                    : () {
                        ref.read(activeTeamMemberProvider.notifier).state =
                            null;
                        ref.read(profileSelectedProvider.notifier).state =
                            false;
                      },
                child: Container(
                  padding: const EdgeInsets.all(2.5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.green, width: 1.5),
                  ),
                  child: MemberAvatar(
                    name: userName,
                    photoUrl: photoUrl,
                    radius: 20,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 4),
        // One line: the font shrinks for long salon names.
        Row(children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                '${(l?.tr('home_hello_name') ?? 'Bonjour {name}').replaceAll('{name}', userName)} 👋',
                maxLines: 1,
                style: AppText.title(tablet ? 34 : 30),
              ),
            ),
          ),
          if (tablet && onRefresh != null) ...[
            const SizedBox(width: 12),
            Tooltip(
              message: l?.tr('common_refresh') ?? 'Actualiser',
              child: RoundIconButton(icon: Icons.refresh_rounded, onTap: onRefresh),
            ),
          ],
        ]),
      ],
    );
  }
}

// ─── Hero card ───────────────────────────────────────────────────────────────
//
// "Collected today" = completed appointments of the salon's day, with the
// current week (Mon..Sun) as mini bars. All figures come from the ±7d home
// stream already loaded by the screen.

class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.todayRevenue,
    required this.yesterdayRevenue,
    required this.todayCompleted,
    required this.upcoming,
    required this.weekRevenue,
    required this.todayIndex,
    required this.dayLabels,
    required this.currency,
    required this.loading,
  });

  final double todayRevenue;
  final double yesterdayRevenue;
  final int todayCompleted;
  final int upcoming;
  final List<double> weekRevenue;
  final int todayIndex;
  final List<String> dayLabels;
  final String currency;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final maxV = weekRevenue.fold<double>(0, (m, v) => v > m ? v : m);
    // Only once something was earned today: a morning "-100 %" means nothing.
    final int? pct = (!loading && yesterdayRevenue > 0 && todayRevenue > 0)
        ? ((todayRevenue - yesterdayRevenue) / yesterdayRevenue * 100).round()
        : null;

    return HeroCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      (l?.tr('home_hero_collected_today') ??
                              "Encaissé aujourd'hui")
                          .toUpperCase(),
                      style: AppText.label(c: const Color(0xFFA9C79B)),
                    ),
                    if (pct != null)
                      Pill(
                        (l?.tr('home_hero_vs_yesterday') ?? '{pct} % vs hier')
                            .replaceAll('{pct}', '${pct >= 0 ? '+' : ''}$pct'),
                        icon: pct >= 0
                            ? Icons.trending_up
                            : Icons.trending_down,
                        bg: const Color(0x29A9C79B),
                        fg: AppColors.greenMint,
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    loading
                        ? '…'
                        : CurrencyHelper.format(todayRevenue, currency),
                    style: AppText.display(42, c: AppColors.cream),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  (l?.tr('home_hero_sub') ??
                          '{paid} RDV terminé(s) · {upcoming} à venir')
                      .replaceAll('{paid}', '$todayCompleted')
                      .replaceAll('{upcoming}', '$upcoming'),
                  style: AppText.body(
                    13,
                    c: AppColors.cream.withValues(alpha: .75),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            height: 84,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < 7; i++)
                  Padding(
                    padding: EdgeInsetsDirectional.only(start: i == 0 ? 0 : 6),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Container(
                          width: 11,
                          height: maxV > 0
                              ? (4 + weekRevenue[i] / maxV * 56).toDouble()
                              : 4,
                          decoration: BoxDecoration(
                            color: i == todayIndex
                                ? AppColors.greenBar
                                : AppColors.cream.withValues(alpha: .22),
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          dayLabels[i],
                          style: AppText.body(
                            10,
                            w: FontWeight.w700,
                            c: i == todayIndex
                                ? AppColors.cream
                                : AppColors.cream.withValues(alpha: .6),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Revenue by employee card ────────────────────────────────────────────────
//
// Live revenue breakdown by team member, with Today/Week/Month segmented
// control. Only counts `status == 'completed'` appointments. Today + Week
// derive from `ownerHomeAppointmentsProvider` (already streaming ±7d);
// Month watches `ownerCurrentMonthAppointmentsProvider` (calendar month).
// Both are Riverpod streams → cache + listener built in, no manual cache.

enum _RevenuePeriod { today, week, month }

class _RevenueByEmployeeCard extends ConsumerStatefulWidget {
  const _RevenueByEmployeeCard({
    super.key,
    required this.salon,
    required this.homeAppointments,
    required this.currency,
  });

  final SalonModel? salon;
  final List<AppointmentModel> homeAppointments;
  final String currency;

  @override
  ConsumerState<_RevenueByEmployeeCard> createState() =>
      _RevenueByEmployeeCardState();
}

class _RevenueByEmployeeCardState
    extends ConsumerState<_RevenueByEmployeeCard> {
  _RevenuePeriod _period = _RevenuePeriod.today;

  // Bounds are wall-clock-UTC (DateTime.utc) to match `appointment.dateTime`
  // — local DateTime(...) bounds were shifted by the device UTC offset.
  ({DateTime start, DateTime end}) _range(_RevenuePeriod p, DateTime now) {
    switch (p) {
      case _RevenuePeriod.today:
        final start = DateTime.utc(now.year, now.month, now.day);
        return (start: start, end: start.add(const Duration(days: 1)));
      case _RevenuePeriod.week:
        // ISO week: Monday → next Monday
        final weekday = now.weekday; // 1 = Monday
        final monday = DateTime.utc(
          now.year,
          now.month,
          now.day,
        ).subtract(Duration(days: weekday - 1));
        return (start: monday, end: monday.add(const Duration(days: 7)));
      case _RevenuePeriod.month:
        final start = DateTime.utc(now.year, now.month, 1);
        final end = DateTime.utc(now.year, now.month + 1, 1);
        return (start: start, end: end);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final team = ref.watch(ownerTeamProvider).valueOrNull ?? const [];

    // Pick the right source stream based on selected period. Today + Week
    // fit in the existing ±7d home stream (no extra reads). Month needs
    // the dedicated calendar-month stream.
    final List<AppointmentModel> source = _period == _RevenuePeriod.month
        ? (ref.watch(ownerCurrentMonthAppointmentsProvider).valueOrNull ??
              const [])
        : widget.homeAppointments;

    // Salon-TZ wall-clock "now" so period bounds match the
    // wall-clock-UTC convention used to store `appointment.dateTime`.
    final now = TimezoneHelper.salonWallClockNow(widget.salon?.timezone);
    final r = _range(_period, now);

    // Filter: completed AND in range.
    final filtered = source.where((a) {
      if (a.status != 'completed') return false;
      final dt = a.dateTime;
      return !dt.isBefore(r.start) && dt.isBefore(r.end);
    }).toList();

    // Aggregate per assigned member. Legacy RDV without assignedMemberId
    // fall into a silent "_unassigned" bucket so total == sum(members).
    final byMember = <String, ({String name, double revenue, int count})>{};
    double total = 0;
    for (final a in filtered) {
      final mid = a.assignedMemberId ?? '_unassigned';
      final mname =
          a.assignedMemberName ??
          (l?.tr('home_revenue_unassigned') ?? 'Non assigné');
      final cur = byMember[mid];
      final newRev = (cur?.revenue ?? 0) + a.price;
      final newCount = (cur?.count ?? 0) + 1;
      byMember[mid] = (name: mname, revenue: newRev, count: newCount);
      total += a.price;
    }

    // Sort: members with revenue first (desc), then 0-revenue members
    // alphabetically. Pull all active members from the team so the
    // owner sees who's at 0 in the period (useful signal).
    final activeMembers = team.where((m) => m.isActive).toList();
    final lines =
        <({String name, double revenue, int count, String? photoUrl})>[];
    for (final m in activeMembers) {
      final agg = byMember.remove(m.id);
      lines.add((
        name: m.name,
        revenue: agg?.revenue ?? 0,
        count: agg?.count ?? 0,
        photoUrl: m.photoUrl,
      ));
    }
    // Any remaining buckets = RDV with assignedMemberId not in active team
    // (deactivated member or legacy data). Surface them so total matches.
    for (final entry in byMember.entries) {
      lines.add((
        name: entry.value.name,
        revenue: entry.value.revenue,
        count: entry.value.count,
        photoUrl: null,
      ));
    }
    lines.sort((a, b) {
      if (a.revenue != b.revenue) return b.revenue.compareTo(a.revenue);
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    final totalLabel = total >= 1000
        ? '${(total / 1000).toStringAsFixed(1)}k ${CurrencyHelper.symbol(widget.currency)}'
        : CurrencyHelper.format(total, widget.currency);

    return AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(l?.tr('home_revenue_title') ?? 'Revenus'),
          const SizedBox(height: 10),
          Segmented(
            items: [
              l?.tr('home_revenue_today') ?? "Aujourd'hui",
              l?.tr('home_revenue_week') ?? 'Semaine',
              l?.tr('home_revenue_month') ?? 'Mois',
            ],
            selected: _period.index,
            bg: AppColors.beige,
            height: 36,
            onSelect: (i) => setState(() => _period = _RevenuePeriod.values[i]),
          ),
          const SizedBox(height: 14),
          Text(totalLabel, style: AppText.display(38)),
          const SizedBox(height: 4),
          Text(
            (l?.tr('home_revenue_completed_count') ?? '{n} RDV terminés')
                .replaceAll('{n}', '${filtered.length}'),
            style: AppText.muted(12.5),
          ),
          const SizedBox(height: 14),
          const Divider(height: 1, thickness: 1, color: AppColors.divider),
          const SizedBox(height: 10),
          Text(
            (l?.tr('home_revenue_by_employee') ?? 'Par employé').toUpperCase(),
            style: AppText.label().copyWith(fontSize: 11),
          ),

          // Per-member breakdown
          if (lines.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                l?.tr('home_revenue_no_members') ??
                    'Ajoutez des membres pour voir le détail',
                style: AppText.muted(12.5),
              ),
            )
          else
            ...lines.map((line) {
              final pct = total > 0
                  ? (line.revenue / total).clamp(0.0, 1.0)
                  : 0.0;
              return Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(
                  children: [
                    MemberAvatar(
                      name: line.name,
                      photoUrl: line.photoUrl,
                      radius: 18,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            line.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.body(14, w: FontWeight.w700),
                          ),
                          const SizedBox(height: 6),
                          ProgressBar(pct, height: 6),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          CurrencyHelper.format(line.revenue, widget.currency),
                          style: AppText.body(14.5, w: FontWeight.w800),
                        ),
                        Text(
                          (l?.tr('home_rdv_count') ?? '{n} RDV').replaceAll(
                            '{n}',
                            '${line.count}',
                          ),
                          style: AppText.muted(11.5),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}

// ─── Add-on services section ─────────────────────────────────────────────────
//
// Horizontal carousel of premium services offered by Mon Salon to salon owners.
// Each tap opens WhatsApp on +212 663 32 24 20 with a pre-filled message
// identifying which service the owner is interested in.

class _AddOnServicesSection extends StatelessWidget {
  const _AddOnServicesSection();

  static const String _phone = '212663322420';

  Future<void> _open(String message) async {
    final url = Uri.parse(
      'https://wa.me/$_phone?text=${Uri.encodeComponent(message)}',
    );
    if (await canLaunchUrl(url)) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);

    final services = <_AddOnService>[
      _AddOnService(
        icon: Icons.campaign_rounded,
        tone: (AppColors.plumBg, AppColors.plumFg),
        title: l?.tr('addon_social_campaign_title') ?? 'Campagne social media',
        subtitle:
            l?.tr('addon_social_campaign_sub') ??
            'Instagram & TikTok clé en main',
        message:
            l?.tr('addon_social_campaign_msg') ??
            "Bonjour, je souhaite être accompagné pour créer une campagne publicitaire Instagram/TikTok pour mon salon.",
      ),
      _AddOnService(
        icon: Icons.language_rounded,
        tone: (AppColors.blueBg, AppColors.blueFg),
        title: l?.tr('addon_custom_website_title') ?? 'Site web sur mesure',
        subtitle:
            l?.tr('addon_custom_website_sub') ??
            'Vitrine pro & booking intégré',
        message:
            l?.tr('addon_custom_website_msg') ??
            "Bonjour, je suis intéressé par la création d'un site web personnalisé pour mon salon.",
      ),
      _AddOnService(
        icon: Icons.tune_rounded,
        tone: (AppColors.greenLight, AppColors.greenOk),
        title: l?.tr('addon_custom_option_title') ?? 'Option sur mesure',
        subtitle:
            l?.tr('addon_custom_option_sub') ??
            'Feature dédiée pour votre salon',
        message:
            l?.tr('addon_custom_option_msg') ??
            "Bonjour, j'aimerais discuter d'une option sur mesure pour mon salon (intégration, feature spécifique…).",
      ),
      _AddOnService(
        icon: Icons.photo_camera_rounded,
        tone: (AppColors.terraBg, AppColors.terraFg),
        title: l?.tr('addon_photo_title') ?? 'Shooting photo pro',
        subtitle: l?.tr('addon_photo_sub') ?? 'Salon, équipe & prestations',
        message:
            l?.tr('addon_photo_msg') ??
            "Bonjour, je souhaite faire un shooting photo professionnel de mon salon et de mes prestations.",
      ),
      _AddOnService(
        icon: Icons.movie_creation_rounded,
        tone: (AppColors.redBg, AppColors.redFg),
        title: l?.tr('addon_video_title') ?? 'Vidéos TikTok / Reels',
        subtitle: l?.tr('addon_video_sub') ?? 'Contenu régulier viral',
        message:
            l?.tr('addon_video_msg') ??
            "Bonjour, je cherche un accompagnement pour créer du contenu vidéo (TikTok/Reels) pour mon salon.",
      ),
      _AddOnService(
        icon: Icons.location_on_rounded,
        tone: (AppColors.goldBg, AppColors.goldFg),
        title: l?.tr('addon_google_seo_title') ?? 'Google & SEO local',
        subtitle:
            l?.tr('addon_google_seo_sub') ?? 'Fiche Google + gestion des avis',
        message:
            l?.tr('addon_google_seo_msg') ??
            "Bonjour, j'aimerais optimiser ma fiche Google + gérer les avis pour attirer plus de clients locaux.",
      ),
      _AddOnService(
        icon: Icons.school_rounded,
        tone: (AppColors.amberBg, AppColors.amberFg),
        title: l?.tr('addon_training_title') ?? 'Formation équipe',
        subtitle:
            l?.tr('addon_training_sub') ??
            'Service client & techniques de vente',
        message:
            l?.tr('addon_training_msg') ??
            "Bonjour, je suis intéressé par une formation pour mon équipe (service client, techniques de vente).",
      ),
      _AddOnService(
        icon: Icons.palette_rounded,
        tone: (AppColors.plumBg, AppColors.plumFg),
        title: l?.tr('addon_branding_title') ?? 'Logo & identité visuelle',
        subtitle:
            l?.tr('addon_branding_sub') ?? 'Création ou rebranding complet',
        message:
            l?.tr('addon_branding_msg') ??
            "Bonjour, je souhaite créer/refaire le logo et l'identité visuelle de mon salon.",
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _AddOnCarousel(
          title: l?.tr('addon_section_title') ?? 'Propulsez votre salon',
          subtitle: l?.tr('addon_section_subtitle') ?? 'Services premium Mon Salon',
          count: services.length,
          itemBuilder: (i, width) => _AddOnCard(
            service: services[i],
            dark: i == 0,
            width: width,
            onTap: () => _open(services[i].message),
          ),
        ),
      ],
    );
  }
}

/// Header + horizontal list. On large screens (mouse) the cards share the
/// width 4 at a time and ‹ › arrows page through them.
class _AddOnCarousel extends StatefulWidget {
  const _AddOnCarousel({
    required this.title,
    required this.subtitle,
    required this.count,
    required this.itemBuilder,
  });
  final String title, subtitle;
  final int count;
  final Widget Function(int index, double width) itemBuilder;

  @override
  State<_AddOnCarousel> createState() => _AddOnCarouselState();
}

class _AddOnCarouselState extends State<_AddOnCarousel> {
  final _ctrl = ScrollController();
  static const _gap = 12.0;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _page(double viewport, int dir) {
    final target = (_ctrl.offset + dir * (viewport + _gap))
        .clamp(0.0, _ctrl.position.maxScrollExtent);
    _ctrl.animateTo(target, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final wide = isTablet(context) && box.maxWidth >= 900;
      final cardW = wide ? (box.maxWidth - _gap * 3) / 4 : 236.0;
      final has = _ctrl.hasClients;
      final atStart = !has || _ctrl.offset <= 0;
      final atEnd = has && _ctrl.offset >= _ctrl.position.maxScrollExtent - 1;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              wide ? Text(widget.title, style: AppText.title(22)) : SectionLabel(widget.title),
              Text(widget.subtitle, style: AppText.muted(12.5)),
            ]),
          ),
          if (wide) ...[
            RoundIconButton(
              icon: Icons.chevron_left_rounded,
              bg: atStart ? AppColors.beige : AppColors.white,
              fg: atStart ? AppColors.textDisabled : AppColors.greenDeep,
              onTap: atStart ? null : () => _page(box.maxWidth, -1),
            ),
            const SizedBox(width: 8),
            RoundIconButton(
              icon: Icons.chevron_right_rounded,
              bg: atEnd ? AppColors.beige : AppColors.white,
              fg: atEnd ? AppColors.textDisabled : AppColors.greenDeep,
              onTap: atEnd ? null : () => _page(box.maxWidth, 1),
            ),
          ],
        ]),
        const SizedBox(height: 12),
        SizedBox(
          height: 204,
          child: ListView.separated(
            controller: _ctrl,
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            itemCount: widget.count,
            separatorBuilder: (_, _) => const SizedBox(width: _gap),
            itemBuilder: (_, i) => widget.itemBuilder(i, cardW),
          ),
        ),
      ]);
    });
  }
}

class _AddOnService {
  const _AddOnService({
    required this.icon,
    required this.tone,
    required this.title,
    required this.subtitle,
    required this.message,
  });
  final IconData icon;
  final (Color, Color) tone;
  final String title;
  final String subtitle;
  final String message;
}

class _AddOnCard extends StatefulWidget {
  const _AddOnCard({
    required this.service,
    required this.onTap,
    this.dark = false,
    this.width = 236,
  });
  final _AddOnService service;
  final VoidCallback onTap;
  final bool dark;
  final double width;

  @override
  State<_AddOnCard> createState() => _AddOnCardState();
}

class _AddOnCardState extends State<_AddOnCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final s = widget.service;
    final dark = widget.dark;
    final cta = l?.tr('addon_cta') ?? 'Discuter';
    return GestureDetector(
      onTap: widget.onTap,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: Container(
          width: widget.width,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: dark ? AppColors.greenDark : AppColors.white,
            borderRadius: BorderRadius.circular(AppRadius.card),
            boxShadow: dark ? AppShadows.hero : AppShadows.card,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (dark)
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppColors.cream.withValues(alpha: .1),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(s.icon, color: AppColors.greenMint, size: 19),
                )
              else
                IconTile(
                  s.icon,
                  bg: s.tone.$1,
                  fg: s.tone.$2,
                  size: 40,
                  radius: 20,
                ),
              const SizedBox(height: 10),
              Text(
                s.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppText.body(
                  15,
                  w: FontWeight.w700,
                  c: dark ? AppColors.cream : AppColors.greenDeep,
                  h: 1.25,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                s.subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: dark
                    ? AppText.body(
                        12.5,
                        c: AppColors.cream.withValues(alpha: .8),
                        h: 1.3,
                      )
                    : AppText.body(12.5, c: AppColors.textMuted, h: 1.3),
              ),
              const Spacer(),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: SoftButton(
                  cta,
                  icon: Icons.arrow_forward_rounded,
                  bg: dark ? AppColors.cream : AppColors.greenSoft,
                  fg: dark ? AppColors.greenDeep : AppColors.greenOk,
                  height: 34,
                  expand: false,
                  onTap: widget.onTap,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Salon web link card ──────────────────────────────────────────────────────

class _SalonLinkCard extends StatefulWidget {
  const _SalonLinkCard({super.key, required this.salon});
  final SalonModel salon;

  @override
  State<_SalonLinkCard> createState() => _SalonLinkCardState();
}

class _SalonLinkCardState extends State<_SalonLinkCard> {
  String? _generatedSlug;
  bool _showBookingLink = false;

  SalonModel get salon => widget.salon;

  String get _salonUrl {
    final slug = _generatedSlug ?? salon.slug;
    if (slug != null && slug.isNotEmpty) {
      return '$kSiteOrigin/s/$slug';
    }
    return '$kSiteOrigin/salon.html?id=${salon.id}';
  }

  String get _bookingUrl {
    final slug = _generatedSlug ?? salon.slug;
    if (slug != null && slug.isNotEmpty) {
      return '$kSiteOrigin/booking.html?slug=$slug';
    }
    return '$kSiteOrigin/booking.html?id=${salon.id}';
  }

  String get _currentUrl => _showBookingLink ? _bookingUrl : _salonUrl;

  @override
  void initState() {
    super.initState();
    if (salon.slug == null || salon.slug!.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensureSlug());
    }
  }

  Future<void> _ensureSlug() async {
    try {
      final slug = await DatabaseService().ensureSalonSlug(
        salon.id,
        salon.name,
        salon.city,
      );
      if (mounted) setState(() => _generatedSlug = slug);
    } catch (e) {
      debugPrint('[SalonLink] ERROR generating slug: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(
            _showBookingLink
                ? (l?.tr('home_booking_link') ?? 'Lien de réservation')
                : (l?.tr('home_salon_link') ?? 'Lien de votre salon'),
          ),
          const SizedBox(height: 8),
          // Salon page ↔ booking page switch
          Segmented(
            items: [
              l?.tr('home_link_tab_salon') ?? 'Page salon',
              l?.tr('home_link_tab_booking') ?? 'Réservation',
            ],
            selected: _showBookingLink ? 1 : 0,
            bg: AppColors.beige,
            height: 34,
            onSelect: (i) => setState(() => _showBookingLink = i == 1),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const IconTile(
                Icons.link_rounded,
                bg: AppColors.greenSoft,
                fg: AppColors.green,
                size: 40,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _currentUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.body(
                    13.5,
                    w: FontWeight.w700,
                    c: AppColors.greenOk,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              PrimaryButton(
                l?.tr('home_copy') ?? 'Copier',
                icon: Icons.copy_rounded,
                height: 44,
                expand: false,
                onTap: () {
                  Clipboard.setData(ClipboardData(text: _currentUrl));
                  showToast(
                    context,
                    l?.tr('home_link_copied') ?? 'Lien copié !',
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Revenue card ─────────────────────────────────────────────────────────────

class _RevenueCard extends StatelessWidget {
  const _RevenueCard({
    required this.monthlyRevenue,
    required this.salon,
    required this.loading,
  });
  final double monthlyRevenue;
  final SalonModel? salon;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final currency = salon?.currency ?? 'MAD';
    final revenueStr = monthlyRevenue >= 1000
        ? '${(monthlyRevenue / 1000).toStringAsFixed(1)}k ${CurrencyHelper.symbol(currency)}'
        : CurrencyHelper.format(monthlyRevenue, currency);

    final open = salon != null ? OwnerHomeScreen._isOpen(salon!) : false;

    return AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(
            l?.tr('home_monthly_revenue') ?? 'Revenus du mois',
            // Salon status: open/closed pill + logo
            trailing: salon == null
                ? null
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Pill(
                        open
                            ? (l?.tr('home_open') ?? 'Ouvert')
                            : (l?.tr('home_closed') ?? 'Fermé'),
                        dot: true,
                        bg: open ? AppColors.greenLight : AppColors.redBg,
                        fg: open ? AppColors.greenOk : AppColors.redFg,
                        height: 26,
                      ),
                      const SizedBox(width: 8),
                      ClipOval(
                        child: salon!.logoUrl != null
                            ? Image.network(
                                salon!.logoUrl!,
                                width: 32,
                                height: 32,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => _placeholder(),
                              )
                            : _placeholder(),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 10),
          Text(loading ? '…' : revenueStr, style: AppText.display(38)),
        ],
      ),
    );
  }

  Widget _placeholder() => Container(
    width: 32,
    height: 32,
    color: AppColors.greenDark,
    child: const Icon(
      Icons.storefront_outlined,
      color: AppColors.cream,
      size: 16,
    ),
  );
}

// ── Weekly chart ─────────────────────────────────────────────────────────────

class _WeeklyChart extends StatelessWidget {
  const _WeeklyChart({
    required this.dayCounts,
    required this.weekTotal,
    required this.weekRevenue,
    required this.todayIndex,
    required this.dayLabels,
    this.currency = 'MAD',
  });

  final List<int> dayCounts;
  final int weekTotal;
  final double weekRevenue;
  final int todayIndex;
  final List<String> dayLabels;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final maxCount = dayCounts.reduce((a, b) => a > b ? a : b);

    final revenueStr = weekRevenue >= 1000
        ? '${(weekRevenue / 1000).toStringAsFixed(1)}k ${CurrencyHelper.symbol(currency)}'
        : CurrencyHelper.format(weekRevenue, currency);

    return AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(
            l?.tr('home_this_week') ?? 'Cette semaine',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  (l?.tr('home_rdv_count') ?? '{n} RDV').replaceAll(
                    '{n}',
                    '$weekTotal',
                  ),
                  style: AppText.body(
                    12.5,
                    w: FontWeight.w600,
                    c: AppColors.textMuted,
                  ),
                ),
                const SizedBox(width: 8),
                Pill(
                  revenueStr,
                  bg: AppColors.greenLight,
                  fg: AppColors.greenOk,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // Bar chart
          SizedBox(
            height: 128,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: List.generate(7, (i) {
                final ratio = maxCount > 0 ? dayCounts[i] / maxCount : 0.0;
                final isToday = i == todayIndex;
                final barHeight = 4.0 + (ratio * 76);

                return Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text(
                        dayCounts[i] > 0 ? '${dayCounts[i]}' : '',
                        style: AppText.body(
                          11,
                          w: FontWeight.w700,
                          c: isToday ? AppColors.greenOk : AppColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 6),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 400),
                        curve: Curves.easeOutCubic,
                        height: barHeight,
                        width: 24,
                        decoration: BoxDecoration(
                          color: isToday
                              ? AppColors.green
                              : (dayCounts[i] > 0
                                    ? AppColors.border
                                    : AppColors.beige),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        dayLabels[i],
                        style: AppText.body(
                          11,
                          w: isToday ? FontWeight.w800 : FontWeight.w600,
                          c: isToday
                              ? AppColors.greenDeep
                              : AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Loading card ────────────────────────────────────────────────────────────

class _LoadingCard extends StatelessWidget {
  const _LoadingCard();

  @override
  Widget build(BuildContext context) {
    return const AppCard(
      padding: EdgeInsets.symmetric(vertical: 28),
      child: Center(
        child: CircularProgressIndicator(
          color: AppColors.green,
          strokeWidth: 2,
        ),
      ),
    );
  }
}

// ── AI Summary card ──────────────────────────────────────────────────────────

class _AISummaryCard extends StatefulWidget {
  const _AISummaryCard({super.key, required this.salonId});
  final String salonId;

  @override
  State<_AISummaryCard> createState() => _AISummaryCardState();
}

class _AISummaryCardState extends State<_AISummaryCard> {
  // Widget « Assistant IA » option B (carrousel, Claude Design) : résumé,
  // chiffres clés, cartes d'action calculées par generateDailySummary.
  // Cache du jour dans salons/{id} (aiSummary*, aiActions, aiChips…),
  // cartes faites / ignorées dans `aiDismissed` (ids du jour).
  String? _summary;
  Map<String, dynamic> _chips = const {};
  List<Map<String, dynamic>> _actions = const [];
  Set<String> _dismissed = {};
  String? _monthlyComparison;
  String? _financialInsights;
  DateTime? _generatedAt;
  bool _loading = false;
  bool _error = false;

  /// Doc salon brut (services, devise) pour la formule proposée ; null tant qu'il n'est pas lu.
  Map<String, dynamic>? _salonDoc;

  /// Cartes « formule proposée » publiées pendant cette session : affichent « Publiée ✓ » puis disparaissent.
  final Set<String> _published = {};

  @override
  void initState() {
    super.initState();
    _loadCachedOrFetch();
  }

  String get _today => DateTime.now().toIso8601String().substring(0, 10);

  Future<void> _loadCachedOrFetch() async {
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      // Le doc salon est déjà suivi en direct (ownerSalonProvider) : lecture
      // du cache local d'abord (0 lecture serveur). SalonModel n'expose pas
      // les champs aiSummary*, d'où la lecture du doc brut. Serveur seulement
      // si le cache n'a pas le résumé du jour (évite un appel Gemini inutile).
      final docRef =
          FirebaseFirestore.instance.collection('salons').doc(widget.salonId);
      Map<String, dynamic>? data;
      try {
        data = (await docRef.get(const GetOptions(source: Source.cache))).data();
      } catch (_) {
        // Pas encore en cache.
      }
      if (!mounted) return;
      final currentLang = Localizations.localeOf(context).languageCode;
      bool fresh(Map<String, dynamic>? d) =>
          d?['aiSummaryDate'] == _today &&
          d?['aiSummary'] != null &&
          d?['aiSummaryLang'] == currentLang &&
          d?['aiActions'] is List;
      if (!fresh(data)) {
        data = (await docRef.get()).data();
        if (!mounted) return;
      }
      _salonDoc = data;
      if (fresh(data)) {
        _applyCache(data!);
        return;
      }
      await _fetchFromGemini();
    } catch (e) {
      await _fetchFromGemini();
    }
  }

  static List<Map<String, dynamic>> _maps(dynamic v) =>
      ((v as List?) ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

  void _applyCache(Map<String, dynamic> data) {
    final dismissed = Map<String, dynamic>.from(data['aiDismissed'] as Map? ?? const {});
    setState(() {
      _summary = data['aiSummary'] as String?;
      _chips = Map<String, dynamic>.from(data['aiChips'] as Map? ?? const {});
      _actions = _maps(data['aiActions']);
      _dismissed = dismissed['date'] == _today ? Set<String>.from(dismissed['ids'] as List? ?? const []) : {};
      _monthlyComparison = data['aiMonthlyComparison'] as String?;
      _financialInsights = data['aiFinancialInsights'] as String?;
      _generatedAt = (data['aiGeneratedAt'] as Timestamp?)?.toDate();
      _loading = false;
    });
  }

  Future<void> _fetchFromGemini() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final callable = FirebaseFunctions.instance.httpsCallable(
        'generateDailySummary',
        options: HttpsCallableOptions(timeout: const Duration(seconds: 60)),
      );
      final lang = Localizations.localeOf(context).languageCode;
      final result = await callable.call({'salonId': widget.salonId, 'lang': lang});
      if (!mounted) return;
      final data = Map<String, dynamic>.from(result.data as Map);
      setState(() {
        _summary = data['summary'] as String?;
        _chips = Map<String, dynamic>.from(data['chips'] as Map? ?? const {});
        _actions = _maps(data['actions']);
        _monthlyComparison = data['monthlyComparison'] as String?;
        _financialInsights = data['financialInsights'] as String?;
        _generatedAt = DateTime.now();
        _loading = false;
      });
      if (_salonDoc == null) {
        FirebaseFirestore.instance.collection('salons').doc(widget.salonId).get().then((d) {
          if (mounted) setState(() => _salonDoc = d.data());
        }).catchError((_) {});
      }
      FirebaseFirestore.instance.collection('salons').doc(widget.salonId).update({
        'aiSummary': _summary,
        'aiSummaryDate': _today,
        'aiSummaryLang': lang,
        'aiChips': _chips,
        'aiActions': _actions,
        'aiNoShowAlerts': List<String>.from(data['noShowAlerts'] ?? const []),
        'aiPriceSuggestions': List<String>.from(data['priceSuggestions'] ?? const []),
        'aiActionSuggestions': List<String>.from(data['actionSuggestions'] ?? const []),
        'aiMonthlyComparison': _monthlyComparison,
        'aiFinancialInsights': _financialInsights,
        'aiGeneratedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = true;
      });
    }
  }

  String _t(String key, String fallback) => AppLocalizations.of(context)?.tr(key) ?? fallback;

  static AiActionType _type(String? t) => switch (t) {
        'subscription' => AiActionType.subscription,
        'promo' => AiActionType.promo,
        'noShow' => AiActionType.noShow,
        'price' => AiActionType.price,
        'inactiveClients' => AiActionType.inactiveClients,
        _ => AiActionType.other,
      };

  void _markDone(AiAction a) {
    _dismissed = {..._dismissed, a.id};
    FirebaseFirestore.instance.collection('salons').doc(widget.salonId).update({
      'aiDismissed': {'date': _today, 'ids': _dismissed.toList()},
    }).catchError((_) {});
  }

  /// « Voir la formule » : feuille de la formule proposée (doc salon relu : état
  /// du paiement par carte à jour). Publier / personnaliser marquent la carte faite.
  Future<void> _openProposal(AiAction a) async {
    final salonId = widget.salonId;
    Map<String, dynamic> salon;
    try {
      salon = (await FirebaseFirestore.instance.collection('salons').doc(salonId).get()).data() ?? const {};
    } catch (_) {
      salon = _salonDoc ?? const {};
    }
    if (!mounted) return;
    await showProposedPlanSheet(
      context,
      proposal: proposalFromPayload(context, salon, a.payload),
      gate: payoutGateOf(salon),
      formatMoney: CurrencyHelper.format,
      onPublish: (p) async {
        await SubscriptionsPage.publishProposal(context, salonId, p);
        _markDone(a);
        if (mounted) setState(() => _published.add(a.id));
      },
      onCustomize: (p) {
        _markDone(a);
        if (mounted) setState(() {});
        SubscriptionsPage.openEditorWithPlan(context, salonId, p);
      },
      onActivatePayments: () => SubscriptionsPage.openPayouts(context),
    );
  }

  Future<void> _onAction(AiAction a) async {
    if (a.type == AiActionType.subscription && a.body != null) return _openProposal(a);
    _markDone(a);
    final nav = Navigator.of(context);
    switch (a.type) {
      case AiActionType.subscription:
        await SubscriptionsPage.openSuggestion(context, widget.salonId, a.payload);
      case AiActionType.promo:
        nav.push(MaterialPageRoute(builder: (_) => const OwnerPromotionsScreen()));
      case AiActionType.price:
        nav.push(MaterialPageRoute(builder: (_) => const OwnerServicesScreen()));
      case AiActionType.inactiveClients:
        nav.push(MaterialPageRoute(builder: (_) => const OwnerClientsScreen()));
      case AiActionType.noShow:
        final phone = await _clientPhone(a.payload['appointmentId'] as String?);
        if (phone == null || !mounted) return;
        final msg = _t('ai.noshow.message', 'Bonjour {name}, petit rappel de votre rendez-vous aujourd\'hui à {time}. À tout à l\'heure !')
            .replaceAll('{name}', (a.payload['clientName'] as String? ?? '').split(' ').first)
            .replaceAll('{time}', a.payload['time'] as String? ?? '');
        launchUrl(Uri.parse('https://wa.me/$phone?text=${Uri.encodeComponent(msg)}'),
            mode: LaunchMode.externalApplication);
      case AiActionType.other:
        break;
    }
  }

  Future<void> _onSecondary(AiAction a) async {
    if (a.type != AiActionType.noShow) return;
    _markDone(a);
    final phone = await _clientPhone(a.payload['appointmentId'] as String?);
    if (phone != null) launchUrl(Uri.parse('tel:+$phone'));
  }

  /// Téléphone de la cliente (sous-collection privée du RDV), chiffres seuls.
  Future<String?> _clientPhone(String? appointmentId) async {
    if (appointmentId == null || appointmentId.isEmpty) return null;
    try {
      final d = await FirebaseFirestore.instance
          .collection('appointments')
          .doc(appointmentId)
          .collection('private')
          .doc('contact')
          .get();
      final p = (d.data()?['clientPhone'] as String? ?? '').replaceAll(RegExp(r'[^0-9]'), '');
      return p.isEmpty ? null : p;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final currency = _chips['currency'] as String? ?? 'MAD';
    final week = (_chips['weekChange'] as num?)?.toInt();
    final chips = <AiChip>[
      if (_chips['todayCount'] != null)
        AiChip(
          icon: Icons.event_outlined,
          label: _t('ai.chip.rdv', '{n} RDV').replaceAll('{n}', '${_chips['todayCount']}'),
        ),
      if (_chips['todayRevenue'] != null)
        AiChip(
          icon: Icons.payments_outlined,
          label: CurrencyHelper.format((_chips['todayRevenue'] as num).toDouble(), currency),
        ),
      if (week != null && week != 0)
        AiChip(
          icon: week > 0 ? Icons.trending_up_rounded : Icons.trending_down_rounded,
          label: _t('ai.chip.week', '{v} % vs sem. dernière').replaceAll('{v}', week > 0 ? '+$week' : '$week'),
        ),
    ];
    final salonDoc = _salonDoc;
    final actions = [
      for (final m in _actions)
        if (!_dismissed.contains(m['id']) || _published.contains(m['id']))
          if (m['type'] == 'subscription' && salonDoc != null && m['payload'] is Map)
            // Formule proposée : aperçu de la pré-configuration (export Claude Design).
            AiAction(
              id: m['id'] as String? ?? '',
              type: AiActionType.subscription,
              title: trS(context, 'prop.card.title'),
              text: '',
              buttonLabel: trS(context, 'prop.card.cta'),
              resolveOnTap: false,
              resolvedLabel: _published.contains(m['id']) ? trS(context, 'prop.published') : null,
              payload: Map<String, dynamic>.from(m['payload'] as Map),
              body: ProposedPlanPreview(
                proposal: proposalFromPayload(context, salonDoc, Map<String, dynamic>.from(m['payload'] as Map)),
                formatMoney: CurrencyHelper.format,
              ),
            )
          else
          AiAction(
            id: m['id'] as String? ?? '',
            type: _type(m['type'] as String?),
            title: m['title'] as String? ?? '',
            text: m['text'] as String? ?? '',
            buttonLabel: m['button'] as String? ?? '',
            secondaryLabel: m['type'] == 'noShow' ? _t('ai.call', 'Appeler') : null,
            payload: Map<String, dynamic>.from(m['payload'] as Map? ?? const {}),
          ),
    ];
    final insights = [
      if ((_monthlyComparison ?? '').isNotEmpty) AiMetric(label: _monthlyComparison!, value: ''),
      if ((_financialInsights ?? '').isNotEmpty) AiMetric(label: _financialInsights!, value: ''),
    ];
    final g = _generatedAt;
    return AiAssistantCarousel(
      state: _error
          ? AiAssistantState.error
          : _loading
              ? AiAssistantState.loading
              : AiAssistantState.ready,
      summary: _summary ?? '',
      chips: chips,
      actions: actions,
      analysis: insights.isEmpty ? null : AiAnalysis(insights: insights),
      generatedLabel: g == null
          ? null
          : _t('ai.generatedAt', 'Généré à {time}').replaceAll('{time}', DateFormat.Hm().format(g)),
      onAction: _onAction,
      onSecondaryAction: _onSecondary,
      onDismiss: _markDone,
      onRefresh: _fetchFromGemini,
      onRetry: _fetchFromGemini,
    );
  }
}

class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({required this.icon, required this.badge, required this.onTap});
  final IconData icon;
  final int badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Stack(clipBehavior: Clip.none, children: [
        Container(
          width: 40,
          height: 40,
          decoration: const BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            boxShadow: [BoxShadow(color: Color(0x0F2E3A28), blurRadius: 10, offset: Offset(0, 3))],
          ),
          child: Icon(icon, size: 19, color: AppColors.greenDeep),
        ),
        if (badge > 0)
          Positioned(
            top: -2,
            right: -2,
            child: Container(
              constraints: const BoxConstraints(minWidth: 16),
              height: 16,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.redDot,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(badge > 99 ? '99+' : '$badge',
                  style: AppText.body(9.5, w: FontWeight.w800, c: Colors.white)),
            ),
          ),
      ]),
    );
  }
}
