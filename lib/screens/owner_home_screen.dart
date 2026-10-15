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
import '../models/team_member_model.dart';
import '../providers/auth_providers.dart';
import '../providers/owner_providers.dart';
import '../providers/team_providers.dart';
import '../services/plan_config.dart';
import '../services/database_service.dart';
import '../services/app_localizations.dart';
import '../utils/currency_helper.dart';
import '../utils/timezone_helper.dart';
import 'owner_appointments_screen.dart' show OwnerAppointmentTile;
import 'owner_subscription_screen.dart' show OwnerSubscriptionScreen;
import 'conversations_screen.dart' show ConversationsScreen;
import 'notifications_screen.dart' show NotificationsScreen;
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import '../widgets/member_avatar.dart';
import '../widgets/owner_tasks_card.dart';
import '../widgets/owner_setup_card.dart';
import '../providers/owner_tasks_provider.dart';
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

            final todayUpcoming =
                appointments
                    .where(
                      (a) =>
                          OwnerHomeScreen._isToday(
                            a.dateTime,
                            salon?.timezone,
                          ) &&
                          a.status == 'upcoming',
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
                  for (var i = 0; i < todayUpcoming.length; i++) ...[
                    OwnerAppointmentTile(
                      key: ValueKey(todayUpcoming[i].id),
                      appointment: todayUpcoming[i],
                      compact: compact,
                      onStatusChanged: () =>
                          ref.invalidate(ownerHomeAppointmentsProvider),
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

            // ── Free team cap banners ─────────────────────────
            // Either a countdown banner during the 30-day grace
            // period, or a post-grace banner showing how many
            // members were deactivated. Both send to the upgrade
            // screen. Owner only — gerants/members don't see them.
            final capBanners = (salon != null && isOwner)
                ? Consumer(
                    builder: (context, ref, _) {
                      final team =
                          ref.watch(ownerTeamProvider).valueOrNull ??
                          const <TeamMemberModel>[];
                      final now = DateTime.now();
                      final graceEnd = salon.freeCapGraceEndsAt;
                      final inGrace =
                          salon.isFree &&
                          graceEnd != null &&
                          now.isBefore(graceEnd) &&
                          team.length > PlanConfig.freeTeamMemberCap;
                      final deactivatedCount = team
                          .where((m) => m.isDeactivatedByCap)
                          .length;
                      if (inGrace) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 20),
                          child: _TeamCapGraceBanner(
                            graceEnd: graceEnd,
                            teamCount: team.length,
                          ),
                        );
                      }
                      if (salon.isFree && deactivatedCount > 0) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 20),
                          child: _TeamCapDeactivatedBanner(
                            deactivatedCount: deactivatedCount,
                          ),
                        );
                      }
                      return const SizedBox.shrink();
                    },
                  )
                : const SizedBox.shrink();

            final header = _HomeHeader(
              userName: userName,
              photoUrl: activeMember?.photoUrl ?? user?.profileImageUrl,
              salon: salon,
              onRefresh: () {
                ref.invalidate(ownerSalonProvider);
                ref.invalidate(ownerHomeAppointmentsProvider);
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
                          row([
                            if (isOwner) (6, hero),
                            for (final t in statTiles) (2, t),
                          ]),
                          capBanners,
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
                ref.invalidate(ownerSalonProvider);
                ref.invalidate(ownerHomeAppointmentsProvider);
                await Future.delayed(const Duration(milliseconds: 500));
              },
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(hPad, tablet ? 24 : 12, hPad, 32),
                children: [
                  header,
                  const SizedBox(height: 16),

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
                  capBanners,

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
// Each tap opens WhatsApp on +212 663 32 24 29 with a pre-filled message
// identifying which service the owner is interested in.

class _AddOnServicesSection extends StatelessWidget {
  const _AddOnServicesSection();

  static const String _phone = '212663322429';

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
      return 'https://monsalon.web.app/s/$slug';
    }
    return 'https://monsalon.web.app/salon.html?id=${salon.id}';
  }

  String get _bookingUrl {
    final slug = _generatedSlug ?? salon.slug;
    if (slug != null && slug.isNotEmpty) {
      return 'https://monsalon.web.app/booking.html?slug=$slug';
    }
    return 'https://monsalon.web.app/booking.html?id=${salon.id}';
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
  String? _summary;
  List<String> _noShowAlerts = [];
  List<String> _priceSuggestions = [];
  List<String> _actionSuggestions = [];
  String? _monthlyComparison;
  String? _financialInsights;
  bool _loading = false;
  bool _error = false;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _loadCachedOrFetch();
  }

  Future<void> _loadCachedOrFetch() async {
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final doc = await FirebaseFirestore.instance
          .collection('salons')
          .doc(widget.salonId)
          .get();
      final data = doc.data();
      final cachedDate = data?['aiSummaryDate'] as String?;
      final today = DateTime.now().toIso8601String().substring(0, 10);

      if (!mounted) return;
      final cachedLang = data?['aiSummaryLang'] as String?;
      final currentLang = Localizations.localeOf(context).languageCode;
      if (cachedDate == today &&
          data?['aiSummary'] != null &&
          cachedLang == currentLang) {
        _applyCache(data!);
        return;
      }
      await _fetchFromGemini();
    } catch (e) {
      await _fetchFromGemini();
    }
  }

  void _applyCache(Map<String, dynamic> data) {
    setState(() {
      _summary = data['aiSummary'] as String?;
      _noShowAlerts = List<String>.from(data['aiNoShowAlerts'] ?? []);
      _priceSuggestions = List<String>.from(data['aiPriceSuggestions'] ?? []);
      _actionSuggestions = List<String>.from(data['aiActionSuggestions'] ?? []);
      _monthlyComparison = data['aiMonthlyComparison'] as String?;
      _financialInsights = data['aiFinancialInsights'] as String?;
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
      final result = await callable.call({
        'salonId': widget.salonId,
        'lang': lang,
      });
      if (!mounted) return;
      final data = result.data as Map<String, dynamic>;

      setState(() {
        _summary = data['summary'] as String?;
        _noShowAlerts = List<String>.from(data['noShowAlerts'] ?? []);
        _priceSuggestions = List<String>.from(data['priceSuggestions'] ?? []);
        _actionSuggestions = List<String>.from(data['actionSuggestions'] ?? []);
        _monthlyComparison = data['monthlyComparison'] as String?;
        _financialInsights = data['financialInsights'] as String?;
        _loading = false;
      });

      // Cache all sections in Firestore
      final today = DateTime.now().toIso8601String().substring(0, 10);
      FirebaseFirestore.instance
          .collection('salons')
          .doc(widget.salonId)
          .update({
            'aiSummary': _summary,
            'aiSummaryDate': today,
            'aiSummaryLang': lang,
            'aiNoShowAlerts': _noShowAlerts,
            'aiPriceSuggestions': _priceSuggestions,
            'aiActionSuggestions': _actionSuggestions,
            'aiMonthlyComparison': _monthlyComparison,
            'aiFinancialInsights': _financialInsights,
          });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = true;
      });
    }
  }

  bool get _hasSections =>
      _noShowAlerts.isNotEmpty ||
      _priceSuggestions.isNotEmpty ||
      _actionSuggestions.isNotEmpty ||
      (_monthlyComparison ?? '').isNotEmpty ||
      (_financialInsights ?? '').isNotEmpty;

  String _t(String key, String fallback) =>
      AppLocalizations.of(context)?.tr(key) ?? fallback;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.beige,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Header ──
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: const BoxDecoration(
                  color: AppColors.greenDark,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.auto_awesome,
                  size: 18,
                  color: AppColors.greenMint,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _t('home_ai_title', 'Assistant IA'),
                  style: AppText.body(15, w: FontWeight.w700),
                ),
              ),
              if (!_loading)
                RoundIconButton(
                  icon: Icons.refresh_rounded,
                  size: 36,
                  fg: AppColors.textMuted,
                  onTap: _fetchFromGemini,
                ),
            ],
          ),

          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                    color: AppColors.green,
                    strokeWidth: 2,
                  ),
                ),
              ),
            )
          else if (_error)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: GestureDetector(
                onTap: _fetchFromGemini,
                child: Text(
                  _t(
                    'home_ai_error',
                    'Impossible de générer le résumé. Touchez pour réessayer.',
                  ),
                  style: AppText.body(13.5, c: AppColors.textMuted, h: 1.5),
                ),
              ),
            )
          else if (_summary != null) ...[
            // ── Summary section ──
            _AISection(
              label: _t('home_ai_summary_label', 'Résumé du jour'),
              texts: [_summary!],
            ),

            // ── No-show alerts ──
            if (_noShowAlerts.isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.redBg,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.warning_amber_rounded,
                          size: 13,
                          color: AppColors.redFg,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _t(
                              'home_ai_noshow',
                              'Risque no-show',
                            ).toUpperCase(),
                            style: AppText.label(
                              c: AppColors.redFg,
                            ).copyWith(fontSize: 11),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    for (final alert in _noShowAlerts)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(
                          alert,
                          style: AppText.body(
                            13.5,
                            c: const Color(0xFF5A2A20),
                            h: 1.45,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],

            // ── Expandable sections ──
            if (_expanded) ...[
              // ── Action suggestions ──
              if (_actionSuggestions.isNotEmpty)
                _AISection(
                  label: _t('home_ai_suggestions', 'Suggestions'),
                  texts: _actionSuggestions,
                ),

              // ── Price suggestions ──
              if (_priceSuggestions.isNotEmpty)
                _AISection(
                  label: _t('home_ai_price', 'Suggestions de prix'),
                  texts: _priceSuggestions,
                ),

              // ── Monthly comparison ──
              if ((_monthlyComparison ?? '').isNotEmpty)
                _AISection(
                  label: _t('home_ai_monthly', 'Comparaison mensuelle'),
                  texts: [_monthlyComparison!],
                ),

              // ── Financial insights ──
              if ((_financialInsights ?? '').isNotEmpty)
                _AISection(
                  label: _t('home_ai_finance', 'Insights financiers'),
                  texts: [_financialInsights!],
                ),
            ],

            if (_hasSections || _expanded) ...[
              const SizedBox(height: 14),
              SoftButton(
                _expanded
                    ? _t('home_ai_see_less', 'Voir moins')
                    : _t('home_ai_see_more', 'Voir plus'),
                icon: _expanded
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                bg: AppColors.white,
                height: 44,
                onTap: () => setState(() => _expanded = !_expanded),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _AISection extends StatelessWidget {
  const _AISection({required this.label, required this.texts});
  final String label;
  final List<String> texts;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: AppText.label().copyWith(fontSize: 11),
          ),
          const SizedBox(height: 4),
          for (var i = 0; i < texts.length; i++)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
              child: Text(texts[i], style: AppText.body(13.5, h: 1.5)),
            ),
        ],
      ),
    );
  }
}

// ── Free team cap banners ────────────────────────────────────────────────────

class _CapBanner extends StatelessWidget {
  const _CapBanner({
    required this.icon,
    required this.title,
    required this.body,
    required this.cta,
    required this.ctaIcon,
    required this.bg,
    required this.borderColor,
    required this.titleColor,
    required this.bodyColor,
    required this.accent,
  });

  final IconData icon;
  final String title;
  final String body;
  final String cta;
  final IconData ctaIcon;
  final Color bg;
  final Color borderColor;
  final Color titleColor;
  final Color bodyColor;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: accent),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppText.body(
                        14,
                        w: FontWeight.w700,
                        c: titleColor,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(body, style: AppText.body(12.5, c: bodyColor, h: 1.4)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          PrimaryButton(
            cta,
            icon: ctaIcon,
            color: accent,
            height: 44,
            expand: false,
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const OwnerSubscriptionScreen(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// Orange warning banner shown on the owner home during the 30-day grace
// period following a downgrade to Free while the team still has >2 members.
// Displays a countdown and a CTA to the subscription screen.
class _TeamCapGraceBanner extends StatelessWidget {
  final DateTime graceEnd;
  final int teamCount;
  const _TeamCapGraceBanner({required this.graceEnd, required this.teamCount});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final daysLeft = graceEnd.difference(DateTime.now()).inDays;
    final excess = teamCount - PlanConfig.freeTeamMemberCap;
    return _CapBanner(
      icon: Icons.timer_outlined,
      title:
          (l?.tr('team_cap_grace_title') ??
                  'Plan Free : {days} jour(s) avant désactivation')
              .replaceAll('{days}', daysLeft.toString()),
      body:
          (l?.tr('team_cap_grace_body') ??
                  'Équipe limitée à 5 membres sur Free. {excess} membre(s) seront désactivés à la fin du délai. Passez en Essentiel pour tout conserver.')
              .replaceAll('{excess}', excess.toString()),
      cta: l?.tr('team_cap_grace_cta') ?? 'Passer en Essentiel',
      ctaIcon: Icons.arrow_upward,
      bg: const Color(0xFFFBE7D3),
      borderColor: const Color(0xFFF2D2B0),
      titleColor: const Color(0xFF7A3D0E),
      bodyColor: const Color(0xFF7F4A1E),
      accent: AppColors.orangeFg,
    );
  }
}

// Red banner shown on the owner home after the Free plan grace period
// expired and CF `enforceFreeTeamCap` deactivated the excess members.
// Indicates the count and pitches the upgrade to reactivate them.
class _TeamCapDeactivatedBanner extends StatelessWidget {
  final int deactivatedCount;
  const _TeamCapDeactivatedBanner({required this.deactivatedCount});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return _CapBanner(
      icon: Icons.person_off_outlined,
      title:
          (l?.tr('team_cap_deactivated_title') ??
                  '{count} membre(s) désactivé(s)')
              .replaceAll('{count}', deactivatedCount.toString()),
      body:
          l?.tr('team_cap_deactivated_body') ??
          'Limite Free atteinte. Leurs données sont conservées. Passez en Essentiel pour les réactiver instantanément.',
      cta: l?.tr('team_cap_deactivated_cta') ?? 'Réactiver via Essentiel',
      ctaIcon: Icons.restart_alt_rounded,
      bg: AppColors.redBg,
      borderColor: const Color(0xFFEFC9C1),
      titleColor: const Color(0xFF6E2A1F),
      bodyColor: const Color(0xFF7F3A2E),
      accent: AppColors.redFg,
    );
  }
}


/// Home header round button (mockup): white 40 px circle, thin icon, small
/// red count badge on the top-right corner.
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
