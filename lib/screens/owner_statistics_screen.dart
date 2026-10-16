import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../models/appointment_model.dart';
import '../models/order_model.dart';
import '../providers/owner_providers.dart';
import '../services/app_localizations.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/ui.dart';
import '../widgets/ds/responsive.dart';
import '../utils/currency_helper.dart';
import '../utils/timezone_helper.dart';

/// Statistics. Phone: single column. Tablet: hero + KPI tiles in a row on
/// top, cards on 2 columns.
class OwnerStatisticsScreen extends ConsumerWidget {
  const OwnerStatisticsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final appointmentsAsync = ref.watch(ownerStatisticsAppointmentsProvider);
    final ordersAsync = ref.watch(ownerStatisticsOrdersProvider);
    final salon = ref.watch(ownerSalonProvider).valueOrNull;
    final currency = salon?.currency ?? 'MAD';
    final period = ref.watch(statisticsPeriodProvider);
    final range = resolveStatisticsRange(period, salon?.timezone);
    final canPop = Navigator.of(context).canPop();

    final header = isWideLayout(context)
        // Web dashboard: DeskHeader with the period as subtitle, chips
        // right under it (wrapping, no horizontal scroll).
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DeskHeader(
                l?.tr('statistics_title') ?? 'Statistiques',
                subtitle: _rangeLabel(context, period, range),
                onBack: canPop ? () => Navigator.pop(context) : null,
              ),
              const SizedBox(height: 8),
              _StatisticsPeriodChips(
                selected: period,
                onSelect: (p) => ref.read(statisticsPeriodProvider.notifier).state = p,
              ),
              const SizedBox(height: 8),
            ],
          )
        : Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ScreenTitle(
          l?.tr('statistics_title') ?? 'Statistiques',
          subtitle: _rangeLabel(context, period, range),
          onBack: canPop ? () => Navigator.pop(context) : null,
        ),
        const SizedBox(height: 12),
        _StatisticsPeriodChips(
          selected: period,
          onSelect: (p) => ref.read(statisticsPeriodProvider.notifier).state = p,
        ),
        const SizedBox(height: 4),
      ],
    );

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: appointmentsAsync.when(
          loading: () => _Frame(
            header: header,
            child: const Padding(
              padding: EdgeInsets.only(top: 60),
              child: Center(child: CircularProgressIndicator(color: AppColors.green)),
            ),
          ),
          error: (e, _) => _Frame(
            header: header,
            child: Padding(
              padding: const EdgeInsets.only(top: 40),
              child: Center(
                child: Text('${l?.tr('common_error_short') ?? 'Erreur'} : $e',
                    textAlign: TextAlign.center, style: AppText.muted(13.5)),
              ),
            ),
          ),
          data: (appointments) {
            final orders = ordersAsync.valueOrNull ?? [];
            return _StatisticsBody(
              header: header,
              appointments: appointments,
              orders: orders,
              currency: currency,
            );
          },
        ),
      ),
    );
  }

  /// Human label of the loaded range (wall-clock-UTC bounds, end exclusive).
  static String _rangeLabel(BuildContext context, StatisticsPeriod p,
      ({DateTime start, DateTime end}) r) {
    final lang = Localizations.localeOf(context).languageCode;
    final last = r.end.subtract(const Duration(days: 1));
    String cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
    switch (p) {
      case StatisticsPeriod.currentMonth:
        return cap(DateFormat.yMMMM(lang).format(r.start));
      case StatisticsPeriod.currentWeek:
      case StatisticsPeriod.last3Months:
        return '${DateFormat('d MMM', lang).format(r.start)} – ${DateFormat('d MMM yyyy', lang).format(last)}';
      case StatisticsPeriod.last6Months:
      case StatisticsPeriod.lastYear:
        return '${cap(DateFormat('MMM yyyy', lang).format(r.start))} – ${DateFormat('MMM yyyy', lang).format(last)}';
    }
  }
}

class _Frame extends StatelessWidget {
  const _Frame({required this.header, required this.child});
  final Widget header;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [header, child],
    );
    if (isWideLayout(context)) return DeskPage(child: content);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      child: content,
    );
  }
}

/// One line of the revenue breakdown (service or team member).
typedef _SplitEntry = ({String name, double revenue, int count});

const _splitPalette = <Color>[
  AppColors.green,
  Color(0xFFB8794F),
  Color(0xFFA8853A),
  Color(0xFF5C7590),
  AppColors.plumFg,
];

Color _splitColor(int i) =>
    i < _splitPalette.length ? _splitPalette[i] : AppColors.textDisabled;

class _StatisticsBody extends ConsumerStatefulWidget {
  const _StatisticsBody({
    required this.header,
    required this.appointments,
    required this.orders,
    required this.currency,
  });
  final Widget header;
  final List<AppointmentModel> appointments;
  final List<OrderModel> orders;
  final String currency;

  @override
  ConsumerState<_StatisticsBody> createState() => _StatisticsBodyState();
}

class _StatisticsBodyState extends ConsumerState<_StatisticsBody> {
  /// Revenue breakdown tab: 0 = by service, 1 = by team member.
  int _split = 0;

  // The appointments list is already server-filtered to the selected period
  // via [ownerStatisticsAppointmentsProvider]; no client-side filtering needed.
  List<AppointmentModel> get _filtered => widget.appointments;

  // Orders are still loaded in full — filter locally to match the current
  // statistics period (orders aren't yet paginated at the DB level).
  List<OrderModel> get _filteredOrders {
    final period = ref.watch(statisticsPeriodProvider);
    final r = resolveStatisticsRange(period);
    return widget.orders
        .where((o) =>
            !o.createdAt.isBefore(r.start) && o.createdAt.isBefore(r.end))
        .toList();
  }

  /// Full list (max 20 rows, as before) in a bottom sheet on phone, a
  /// centered dialog on tablet.
  /// Web dashboard: the dialog shows a [DeskTable] ([columns] + one cell
  /// list per line in [cells]) instead of the list rows.
  void _showListSheet(BuildContext context,
      {required String title,
      required List<Widget> rows,
      List<DeskCol>? columns,
      List<List<Widget>>? cells}) {
    final shown = rows.take(20).toList();
    if (columns != null && cells != null && isWideLayout(context)) {
      showAdaptiveSheet<void>(
        context,
        title: title,
        builder: (_) => Padding(
          // Room for the table card shadow.
          padding: const EdgeInsets.all(4),
          child: DeskTable<List<Widget>>(
            shrinkWrap: true,
            columns: columns,
            rows: cells.take(20).toList(),
            cells: (r) => r,
          ),
        ),
      );
      return;
    }
    showAdaptiveSheet<void>(
      context,
      title: title,
      builder: (_) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < shown.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: AppColors.divider),
            shown[i],
          ],
        ],
      ),
    );
  }

  String _money(double v) => CurrencyHelper.format(v, widget.currency);

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final lang = Localizations.localeOf(context).languageCode;
    final tablet = isTablet(context);
    final items = _filtered;
    final completed = items.where((a) => a.status == 'completed').toList();
    final cancelled = items.where((a) => a.status == 'cancelled').toList();
    final noShows = items.where((a) => a.status == 'no_show').toList();
    final salonTz = ref.watch(ownerSalonProvider).valueOrNull?.timezone;
    final wallNow = TimezoneHelper.salonWallClockNow(salonTz);
    // Truly upcoming only (past RDV not closed yet are not "to come").
    final upcoming = items
        .where((a) => a.status == 'upcoming' && a.dateTime.isAfter(wallNow))
        .toList();
    final totalRevenue = completed.fold<double>(0, (s, a) => s + a.price);
    final avgPrice =
        completed.isNotEmpty ? totalRevenue / completed.length : 0.0;

    // Services (count + revenue)
    final serviceCounts = <String, int>{};
    final serviceRevenue = <String, double>{};
    for (final a in completed) {
      serviceCounts[a.serviceName] = (serviceCounts[a.serviceName] ?? 0) + 1;
      serviceRevenue[a.serviceName] =
          (serviceRevenue[a.serviceName] ?? 0) + a.price;
    }

    // Activity breakdown — granularity adapts to the selected period.
    // Week / month / 3 months → daily grid. 6 months / 1 year → monthly grid.
    final period = ref.watch(statisticsPeriodProvider);
    final now = wallNow;
    final range = resolveStatisticsRange(period, salonTz);
    final bool isMonthly = period == StatisticsPeriod.last6Months ||
        period == StatisticsPeriod.lastYear;

    final int binCount;
    final List<DateTime> binStarts;
    if (isMonthly) {
      final monthCount = period == StatisticsPeriod.last6Months ? 6 : 12;
      binCount = monthCount;
      // Oldest month first → current month last. Start-of-month dates.
      binStarts = List.generate(monthCount,
          (i) => DateTime.utc(now.year, now.month - (monthCount - 1 - i), 1));
    } else {
      // Bins start where the loaded range starts (Monday / 1st of month /
      // 90 days ago) so the chart and the KPIs cover the same days.
      final start = range.start;
      final int dayCount = switch (period) {
        StatisticsPeriod.currentWeek => 7,
        StatisticsPeriod.currentMonth =>
          DateTime.utc(now.year, now.month + 1, 0).day,
        _ => 90,
      };
      binCount = dayCount;
      binStarts = List.generate(dayCount, (i) => start.add(Duration(days: i)));
    }
    final dayCounts = List.filled(binCount, 0);
    final dayRevenues = List.filled(binCount, 0.0);
    final startDate = binStarts.first;

    for (final a in items) {
      // Cancelled / no-show bookings are not activity.
      if (a.status == 'cancelled' || a.status == 'no_show') continue;
      int? bin;
      if (isMonthly) {
        // Match on (year, month).
        for (int i = 0; i < binStarts.length; i++) {
          if (a.dateTime.year == binStarts[i].year &&
              a.dateTime.month == binStarts[i].month) {
            bin = i;
            break;
          }
        }
      } else {
        final day =
            DateTime.utc(a.dateTime.year, a.dateTime.month, a.dateTime.day);
        final diff = day.isBefore(startDate)
            ? -1
            : day.difference(startDate).inHours ~/ 24;
        if (diff >= 0 && diff < binCount) bin = diff;
      }
      if (bin != null) {
        dayCounts[bin]++;
        if (a.status == 'completed') dayRevenues[bin] += a.price;
      }
    }

    // Peak hours
    final hourCounts = List.filled(24, 0);
    for (final a in completed) {
      hourCounts[a.dateTime.hour]++;
    }
    final peakHour =
        hourCounts.indexOf(hourCounts.reduce((a, b) => a > b ? a : b));

    // Member performance
    final memberCounts = <String, int>{};
    final memberRevenue = <String, double>{};
    for (final a in completed) {
      final name = a.assignedMemberName ??
          (l?.tr('statistics_unassigned') ?? 'Non assigné');
      memberCounts[name] = (memberCounts[name] ?? 0) + 1;
      memberRevenue[name] = (memberRevenue[name] ?? 0) + a.price;
    }

    // ── Client analytics ──
    final clientRevenue = <String, double>{};
    final clientVisits = <String, int>{};
    final clientNames = <String, String>{};
    final clientFirstDate = <String, DateTime>{};
    for (final a in completed) {
      // Walk-ins all share clientId "walk-in": key them by phone (or name)
      // so they don't merge into one fake top client.
      final cid = _clientKey(a);
      clientRevenue[cid] = (clientRevenue[cid] ?? 0) + a.price;
      clientVisits[cid] = (clientVisits[cid] ?? 0) + 1;
      clientNames[cid] = a.clientName ?? '—';
      if (clientFirstDate[cid] == null ||
          a.dateTime.isBefore(clientFirstDate[cid]!)) {
        clientFirstDate[cid] = a.dateTime;
      }
    }
    final topClients = clientRevenue.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final recurringClients = clientVisits.entries
        .where((e) => e.value >= 3)
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    // Share of the period's distinct clients that are recurring (3+ visits
    // in the period — same definition as the recurring list).
    final double? recurringShare = clientVisits.isEmpty
        ? null
        : recurringClients.length / clientVisits.length;
    // "New this month" = first visit EVER is this month (client summaries),
    // not first visit inside the loaded period.
    final thisMonthStart = DateTime.utc(now.year, now.month, 1);
    final newClientsThisMonth =
        (ref.watch(ownerClientSummariesProvider).valueOrNull ?? const [])
            .where((s) => !s.firstVisit.isBefore(thisMonthStart))
            .toList();

    // ── Boutique analytics ──
    final filteredOrders = _filteredOrders;
    final completedOrders = filteredOrders
        .where((o) => o.status == 'delivered' || o.status == 'confirmed')
        .toList();
    final boutiqueRevenue =
        completedOrders.fold<double>(0, (s, o) => s + o.grandTotal);
    final productSales = <String, int>{};
    final productRevenue = <String, double>{};
    for (final o in completedOrders) {
      for (final item in o.items) {
        productSales[item.name] = (productSales[item.name] ?? 0) + item.quantity;
        productRevenue[item.name] =
            (productRevenue[item.name] ?? 0) + item.total;
      }
    }
    final topProducts = productSales.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    // ── Revenue breakdown entries (sorted by revenue) ──
    List<_SplitEntry> entries(Map<String, double> rev, Map<String, int> cnt) =>
        [
          for (final e in rev.entries)
            (name: e.key, revenue: e.value, count: cnt[e.key] ?? 0)
        ]..sort((a, b) => b.revenue.compareTo(a.revenue));
    final serviceEntries = entries(serviceRevenue, serviceCounts);
    final memberEntries = entries(memberRevenue, memberCounts);

    // ── Hero + KPI tiles ──
    final peakLabel = completed.isNotEmpty
        ? '${DateFormat.Hm(lang).format(DateTime(2000, 1, 1, peakHour))} – ${DateFormat.Hm(lang).format(DateTime(2000, 1, 1, peakHour + 1))}'
        : '—';
    final hero = _RevenueHero(
      revenue: totalRevenue,
      currency: widget.currency,
      avgPrice: _money(avgPrice),
      peak: peakLabel,
    );
    final tiles = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: StatTile(
            icon: Icons.check_rounded,
            iconBg: AppColors.greenLight,
            iconFg: AppColors.greenOk,
            value: '${completed.length}',
            label: l?.tr('statistics_completed') ?? 'Terminés',
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: StatTile(
            icon: Icons.close_rounded,
            iconBg: AppColors.redBg,
            iconFg: AppColors.redFg,
            valueColor: AppColors.redFg,
            value: noShows.isEmpty
                ? '${cancelled.length}'
                : '${cancelled.length} + ${noShows.length}',
            label: noShows.isEmpty
                ? (l?.tr('statistics_cancelled') ?? 'Annulés')
                : (l?.tr('statistics_cancelled_no_show') ?? 'Annulés + absents'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: StatTile(
            icon: Icons.schedule,
            iconBg: AppColors.blueBg,
            iconFg: AppColors.blueFg,
            value: '${upcoming.length}',
            label: l?.tr('statistics_upcoming') ?? 'À venir',
          ),
        ),
      ],
    );

    // ── « Voir tout » tables (web dashboard dialogs) ──
    Widget tCell(String s, {bool strong = false}) => Text(s,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppText.body(13.5,
            w: strong ? FontWeight.w800 : FontWeight.w600));
    final caLabel = l?.tr('clients_stat_revenue') ?? 'CA';
    final clientCols = [
      DeskCol(l?.tr('statistics_col_rank') ?? 'Rang', flex: 2),
      DeskCol(l?.tr('agenda_client') ?? 'Client', flex: 10),
      DeskCol(l?.tr('clients_visits_count_short') ?? 'Visites', flex: 3, alignEnd: true),
      DeskCol(caLabel, flex: 4, alignEnd: true),
    ];
    List<Widget> clientCells(int rank, String cid, int visits, double revenue) {
      final name = clientNames[cid] ?? '—';
      return [
        tCell('$rank', strong: true),
        Row(children: [
          Avatar(name, size: 32),
          const SizedBox(width: 10),
          Expanded(child: tCell(name, strong: true)),
        ]),
        tCell('$visits'),
        tCell(_money(revenue), strong: true),
      ];
    }

    final splitCols = [
      DeskCol(l?.tr('salon_info_name') ?? 'Nom', flex: 10),
      DeskCol(l?.tr('nav_appointments') ?? 'RDV', flex: 3, alignEnd: true),
      const DeskCol('%', flex: 3, alignEnd: true),
      DeskCol(caLabel, flex: 4, alignEnd: true),
    ];
    List<Widget> splitCells(int i, _SplitEntry e) => [
          Row(children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(color: _splitColor(i), shape: BoxShape.circle),
            ),
            const SizedBox(width: 10),
            Expanded(child: tCell(e.name, strong: true)),
          ]),
          tCell('${e.count}'),
          tCell('${totalRevenue > 0 ? (e.revenue / totalRevenue * 100).round() : 0}%'),
          tCell(_money(e.revenue), strong: true),
        ];

    final productCols = [
      DeskCol(l?.tr('inventory_category_product') ?? 'Produit', flex: 10),
      DeskCol(l?.tr('inventory_quantity') ?? 'Quantité', flex: 4, alignEnd: true),
      DeskCol(caLabel, flex: 4, alignEnd: true),
    ];
    List<Widget> productCells(MapEntry<String, int> e) => [
          Row(children: [
            const IconTile(Icons.inventory_2_outlined,
                bg: AppColors.goldBg, fg: AppColors.goldFg, size: 32),
            const SizedBox(width: 10),
            Expanded(child: tCell(e.key, strong: true)),
          ]),
          tCell('${e.value}'),
          tCell(_money(productRevenue[e.key] ?? 0), strong: true),
        ];

    // ── Cards ──
    final activityCard = AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(l?.tr('statistics_activity') ?? 'Activité'),
          const SizedBox(height: 8),
          _ActivityChart(
            dayCounts: dayCounts,
            dayRevenues: dayRevenues,
            startDate: startDate,
            binStarts: binStarts,
            wallNow: wallNow,
            isWeek: period == StatisticsPeriod.currentWeek,
            isMonthly: isMonthly,
          ),
        ],
      ),
    );

    final splitList = _split == 0 ? serviceEntries : memberEntries;
    final splitTitle = l?.tr('statistics_revenue_split') ?? 'Répartition des revenus';
    final splitTabLabel = _split == 0
        ? (l?.tr('statistics_by_service') ?? 'Par prestation')
        : (l?.tr('statistics_by_member') ?? 'Par employé');
    final splitCard = AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(
            splitTitle,
            trailing: splitList.length > 5
                ? LinkText(
                    l?.tr('common_see_more') ?? 'Voir tout',
                    onTap: () => _showListSheet(
                      context,
                      title: '$splitTitle · $splitTabLabel',
                      rows: [
                        for (final (i, e) in splitList.indexed)
                          _SplitRow(
                            entry: e,
                            color: _splitColor(i),
                            total: totalRevenue,
                            currency: widget.currency,
                          ),
                      ],
                      columns: splitCols,
                      cells: [
                        for (final (i, e) in splitList.indexed) splitCells(i, e),
                      ],
                    ),
                  )
                : null,
          ),
          const SizedBox(height: 8),
          Segmented(
            items: [
              l?.tr('statistics_by_service') ?? 'Par prestation',
              l?.tr('statistics_by_member') ?? 'Par employé',
            ],
            selected: _split,
            bg: AppColors.beige,
            height: 38,
            onSelect: (i) => setState(() => _split = i),
          ),
          const SizedBox(height: 14),
          if (splitList.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Text(
                l?.tr('statistics_no_completed_service') ??
                    'Aucun service terminé',
                textAlign: TextAlign.center,
                style: AppText.muted(13.5),
              ),
            )
          else
            _RevenueSplit(
              entries: splitList,
              total: totalRevenue,
              currency: widget.currency,
              othersLabel: l?.tr('statistics_others') ?? 'Autres',
            ),
        ],
      ),
    );

    Widget clientRow(int rank, String cid, int visits, double revenue) =>
        _ClientRow(
          rank: rank,
          name: clientNames[cid] ?? '—',
          visits: visits,
          revenue: _money(revenue),
        );

    final topClientsTitle = l?.tr('statistics_top_clients') ?? 'Top clients';
    final topClientsCard = AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(
            topClientsTitle,
            trailing: topClients.length > 3
                ? LinkText(
                    l?.tr('common_see_more') ?? 'Voir tout',
                    onTap: () => _showListSheet(
                      context,
                      title: topClientsTitle,
                      rows: [
                        for (final (i, e) in topClients.indexed)
                          clientRow(i + 1, e.key, clientVisits[e.key] ?? 0,
                              e.value),
                      ],
                      columns: clientCols,
                      cells: [
                        for (final (i, e) in topClients.indexed)
                          clientCells(i + 1, e.key, clientVisits[e.key] ?? 0,
                              e.value),
                      ],
                    ),
                  )
                : null,
          ),
          for (final (i, e) in topClients.take(3).indexed)
            clientRow(i + 1, e.key, clientVisits[e.key] ?? 0, e.value),
        ],
      ),
    );

    final recurringTitle =
        l?.tr('statistics_recurring_clients') ?? 'Clients récurrents';
    final rate = _CancellationRate(
      // No-shows count as lost bookings in the rate.
      total: completed.length + cancelled.length + noShows.length,
      cancelled: cancelled.length + noShows.length,
    );
    final clienteleCard = AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(l?.tr('statistics_clientele') ?? 'Clientèle'),
          const SizedBox(height: 8),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _CreamTile(
                    value: recurringShare == null
                        ? '—'
                        : '${(recurringShare * 100).round()} %',
                    label: recurringTitle,
                    hint: l?.tr('statistics_recurring_hint') ??
                        '3 visites ou plus sur la période',
                    progress: recurringShare,
                    onTap: recurringClients.isEmpty
                        ? null
                        : () => _showListSheet(
                              context,
                              title: recurringTitle,
                              rows: [
                                for (final (i, e) in recurringClients.indexed)
                                  clientRow(i + 1, e.key, e.value,
                                      clientRevenue[e.key] ?? 0),
                              ],
                              columns: clientCols,
                              cells: [
                                for (final (i, e) in recurringClients.indexed)
                                  clientCells(i + 1, e.key, e.value,
                                      clientRevenue[e.key] ?? 0),
                              ],
                            ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _CreamTile(
                    value: '${newClientsThisMonth.length}',
                    label: l?.tr('statistics_new_clients_month') ??
                        'Nouveaux clients ce mois',
                  ),
                ),
              ],
            ),
          ),
          if (items.isNotEmpty) ...[
            const SizedBox(height: 12),
            rate,
          ],
        ],
      ),
    );

    final shopCard = AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(l?.tr('statistics_boutique_sales') ?? 'Ventes boutique'),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _BigKv(
                  value: _money(boutiqueRevenue),
                  label: l?.tr('statistics_boutique_revenue') ?? 'CA Boutique',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _BigKv(
                  value: '${completedOrders.length}',
                  label: l?.tr('statistics_orders') ?? 'Commandes',
                ),
              ),
            ],
          ),
          if (topProducts.isNotEmpty) ...[
            const Divider(height: 24, color: AppColors.divider),
            Row(
              children: [
                Expanded(
                  child: Text(
                    l?.tr('statistics_top_products') ?? 'Top produits vendus',
                    style: AppText.body(13, w: FontWeight.w700),
                  ),
                ),
                if (topProducts.length > 3)
                  LinkText(
                    l?.tr('common_see_more') ?? 'Voir tout',
                    onTap: () => _showListSheet(
                      context,
                      title: l?.tr('statistics_top_products') ??
                          'Top produits vendus',
                      rows: [
                        for (final e in topProducts)
                          _ProductRow(
                            name: e.key,
                            quantity: e.value,
                            revenue: _money(productRevenue[e.key] ?? 0),
                          ),
                      ],
                      columns: productCols,
                      cells: [for (final e in topProducts) productCells(e)],
                    ),
                  ),
              ],
            ),
            for (final e in topProducts.take(3))
              _ProductRow(
                name: e.key,
                quantity: e.value,
                revenue: _money(productRevenue[e.key] ?? 0),
              ),
          ],
        ],
      ),
    );

    final cards = <Widget>[
      activityCard,
      splitCard,
      if (topClients.isNotEmpty) topClientsCard,
      clienteleCard,
      shopCard,
    ];

    if (isWideLayout(context)) {
      // ── Web dashboard (Claude Design « Statistiques ») ──
      return DeskPage(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            widget.header,
            const SizedBox(height: 8),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 2, child: hero),
                  const SizedBox(width: 16),
                  Expanded(flex: 3, child: tiles),
                ],
              ),
            ),
            const SizedBox(height: 16),
            ResponsiveGrid(tabletColumns: 2, children: cards),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          widget.header,
          if (tablet)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 11, child: hero),
                  const SizedBox(width: 16),
                  Expanded(flex: 10, child: tiles),
                ],
              ),
            )
          else ...[
            hero,
            const SizedBox(height: 12),
            IntrinsicHeight(child: tiles),
          ],
          const SizedBox(height: 16),
          ResponsiveGrid(tabletColumns: 2, children: cards),
        ],
      ),
    );
  }
}

// ── Period selector ──────────────────────────────────────────────────────────

class _StatisticsPeriodChips extends StatelessWidget {
  const _StatisticsPeriodChips({
    required this.selected,
    required this.onSelect,
  });
  final StatisticsPeriod selected;
  final ValueChanged<StatisticsPeriod> onSelect;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    String label(StatisticsPeriod p) => switch (p) {
          StatisticsPeriod.currentWeek =>
            l?.tr('statistics_period_current_week') ?? 'Cette semaine',
          StatisticsPeriod.currentMonth =>
            l?.tr('statistics_period_current_month') ?? 'Ce mois',
          StatisticsPeriod.last3Months =>
            l?.tr('statistics_period_3m') ?? '3 mois',
          StatisticsPeriod.last6Months =>
            l?.tr('statistics_period_6m') ?? '6 mois',
          StatisticsPeriod.lastYear => l?.tr('statistics_period_1y') ?? '1 an',
        };

    return ChipRow(
      items: [for (final p in StatisticsPeriod.values) label(p)],
      selected: StatisticsPeriod.values.indexOf(selected),
      onSelect: (i) => onSelect(StatisticsPeriod.values[i]),
    );
  }
}

// ── Hero ─────────────────────────────────────────────────────────────────────

class _RevenueHero extends StatelessWidget {
  const _RevenueHero({
    required this.revenue,
    required this.currency,
    required this.avgPrice,
    required this.peak,
  });
  final double revenue;
  final String currency;
  final String avgPrice;
  final String peak;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    // Split the formatted amount so the currency symbol is set smaller.
    final formatted = CurrencyHelper.format(revenue, currency);
    final sym = CurrencyHelper.symbol(currency);
    final big = AppText.display(44, c: AppColors.cream);
    final small = AppText.display(21, c: AppColors.cream);
    final TextSpan amount;
    if (formatted.endsWith(' $sym')) {
      amount = TextSpan(
        text: formatted.substring(0, formatted.length - sym.length - 1),
        style: big,
        children: [TextSpan(text: ' $sym', style: small)],
      );
    } else if (formatted.startsWith(sym)) {
      amount = TextSpan(
        text: sym,
        style: small,
        children: [TextSpan(text: formatted.substring(sym.length), style: big)],
      );
    } else {
      amount = TextSpan(text: formatted, style: big);
    }

    Widget kv(String v, String label) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(v,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.body(18, w: FontWeight.w800, c: AppColors.cream)),
            Text(label,
                style: AppText.body(12,
                    w: FontWeight.w600,
                    c: AppColors.cream.withValues(alpha: .7))),
          ],
        );

    return HeroCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text((l?.tr('statistics_revenue') ?? 'Revenus').toUpperCase(),
              style: AppText.label(c: const Color(0xFFA9C79B))),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text.rich(amount),
          ),
          const SizedBox(height: 14),
          Divider(color: AppColors.cream.withValues(alpha: .14), height: 1),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                  child:
                      kv(avgPrice, l?.tr('statistics_avg_price') ?? 'Panier moyen')),
              const SizedBox(width: 12),
              Expanded(
                  child: kv(peak, l?.tr('statistics_peak_hour') ?? 'Heure de pointe')),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Activity chart ───────────────────────────────────────────────────────────

const _heatLevels = <Color>[
  Color(0xFFE8EFE2),
  Color(0xFFC5DBB8),
  Color(0xFF9CC98A),
  Color(0xFF6FA05C),
  AppColors.green,
];

class _ActivityChart extends StatelessWidget {
  const _ActivityChart({
    required this.dayCounts,
    required this.dayRevenues,
    required this.startDate,
    required this.wallNow,
    required this.isWeek,
    this.isMonthly = false,
    this.binStarts = const [],
  });
  final List<int> dayCounts;
  final List<double> dayRevenues;
  final DateTime startDate;
  // Salon wall-clock "now" (wall-clock-UTC), used to mark today.
  final DateTime wallNow;
  final bool isWeek;
  // When true, each cell aggregates a full calendar month.
  final bool isMonthly;
  // Start date of each bin (used for monthly view labels/tooltips).
  final List<DateTime> binStarts;

  int _level(int count, int max) {
    if (count <= 0 || max <= 0) return -1;
    return ((count / max) * _heatLevels.length).ceil().clamp(1, 5) - 1;
  }

  @override
  Widget build(BuildContext context) {
    final lang = Localizations.localeOf(context).languageCode;
    final l = AppLocalizations.of(context);
    final maxCount = dayCounts.fold<int>(0, (a, b) => a > b ? a : b);
    final today = DateTime.utc(wallNow.year, wallNow.month, wallNow.day);
    final int todayIndex = isMonthly
        ? binStarts.indexWhere(
            (d) => d.year == wallNow.year && d.month == wallNow.month)
        : today.difference(startDate).inHours ~/ 24;
    String countLabel(int c) =>
        (l?.tr('agenda_count') ?? '{count} RDV').replaceAll('{count}', '$c');

    if (isWeek) {
      // Bar chart for weekly view
      return SizedBox(
        height: 170,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: List.generate(dayCounts.length, (i) {
            final ratio = maxCount > 0 ? dayCounts[i] / maxCount : 0.0;
            final isToday = i == todayIndex;
            final barHeight = 8.0 + (ratio * 100);
            final date = startDate.add(Duration(days: i));
            return Expanded(
              child: Tooltip(
                message:
                    '${DateFormat('EEEE d MMM', lang).format(date)}: ${countLabel(dayCounts[i])}',
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (dayCounts[i] > 0)
                        Text('${dayCounts[i]}',
                            style: AppText.body(11,
                                w: FontWeight.w800,
                                c: isToday
                                    ? AppColors.greenDeep
                                    : AppColors.textMuted)),
                      const SizedBox(height: 4),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 400),
                        curve: Curves.easeOutCubic,
                        height: barHeight,
                        decoration: BoxDecoration(
                          color: isToday
                              ? AppColors.green
                              : (dayCounts[i] > 0
                                  ? AppColors.greenBar
                                  : AppColors.beige),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        DateFormat.E(lang).format(date).characters.first.toUpperCase(),
                        style: AppText.body(10.5,
                            w: isToday ? FontWeight.w800 : FontWeight.w700,
                            c: isToday ? AppColors.greenDeep : AppColors.textMuted),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
        ),
      );
    }

    Widget cell(int i) {
      final date = isMonthly ? binStarts[i] : startDate.add(Duration(days: i));
      final lvl = _level(dayCounts[i], maxCount);
      final isToday = i == todayIndex;
      final dark = lvl >= 3;
      final fg = lvl < 0
          ? AppColors.textDisabled
          : (dark ? Colors.white : AppColors.greenDeep);
      final tooltip = isMonthly
          ? '${DateFormat('MMMM yyyy', lang).format(date)}: ${countLabel(dayCounts[i])}'
          : '${DateFormat('d MMM', lang).format(date)}: ${countLabel(dayCounts[i])}';
      return Tooltip(
        message: tooltip,
        child: Container(
          decoration: BoxDecoration(
            color: lvl < 0 ? AppColors.beige : _heatLevels[lvl],
            borderRadius: BorderRadius.circular(isMonthly ? 10 : 7),
            border: isToday
                ? Border.all(color: AppColors.greenDark, width: 2)
                : null,
          ),
          alignment: Alignment.center,
          child: isMonthly
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      DateFormat('MMM', lang).format(date).replaceAll('.', ''),
                      maxLines: 1,
                      style: AppText.body(11, w: FontWeight.w800, c: fg),
                    ),
                    if (dayCounts[i] > 0)
                      Text('${dayCounts[i]}',
                          style: AppText.body(10, w: FontWeight.w600, c: fg)),
                  ],
                )
              : Text('${date.day}',
                  style: AppText.body(9.5,
                      w: isToday ? FontWeight.w800 : FontWeight.w600, c: fg)),
        ),
      );
    }

    final List<Widget> gridChildren;
    final int columns;
    final double aspect;
    if (isMonthly) {
      columns = 6;
      aspect = 1;
      gridChildren = [for (var i = 0; i < dayCounts.length; i++) cell(i)];
    } else {
      // Calendar layout: weekday header (Monday first) + leading blanks so
      // each day falls under its weekday.
      columns = 7;
      aspect = 1.3;
      final monday = DateTime.utc(2024, 1, 1); // a Monday
      gridChildren = [
        for (var d = 0; d < 7; d++)
          Center(
            child: Text(
              DateFormat.E(lang)
                  .format(monday.add(Duration(days: d)))
                  .characters
                  .first
                  .toUpperCase(),
              style: AppText.body(10.5, w: FontWeight.w700, c: AppColors.textMuted),
            ),
          ),
        for (var i = 0; i < startDate.weekday - 1; i++) const SizedBox(),
        for (var i = 0; i < dayCounts.length; i++) cell(i),
      ];
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GridView.count(
          crossAxisCount: columns,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          mainAxisSpacing: 5,
          crossAxisSpacing: 5,
          childAspectRatio: aspect,
          children: gridChildren,
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Text(l?.tr('statistics_legend_low') ?? 'Peu', style: AppText.muted(11)),
            const SizedBox(width: 4),
            for (final c in _heatLevels)
              Container(
                width: 12,
                height: 12,
                margin: const EdgeInsets.symmetric(horizontal: 2.5),
                decoration: BoxDecoration(
                    color: c, borderRadius: BorderRadius.circular(3)),
              ),
            const SizedBox(width: 4),
            Text(l?.tr('statistics_legend_high') ?? 'Beaucoup',
                style: AppText.muted(11)),
          ],
        ),
      ],
    );
  }
}

// ── Revenue split ────────────────────────────────────────────────────────────

class _RevenueSplit extends StatelessWidget {
  const _RevenueSplit({
    required this.entries,
    required this.total,
    required this.currency,
    required this.othersLabel,
  });
  final List<_SplitEntry> entries;
  final double total;
  final String currency;
  final String othersLabel;

  @override
  Widget build(BuildContext context) {
    // Top 5 + an aggregated "Others" line so the bar sums to 100 %.
    final shown = entries.take(5).toList();
    final rest = entries.skip(5).toList();
    final rows = <(_SplitEntry, Color)>[
      for (final (i, e) in shown.indexed) (e, _splitColor(i)),
      if (rest.isNotEmpty)
        (
          (
            name: othersLabel,
            revenue: rest.fold<double>(0, (s, e) => s + e.revenue),
            count: rest.fold<int>(0, (s, e) => s + e.count),
          ),
          AppColors.textDisabled,
        ),
    ];
    int flex(double rev) =>
        total > 0 ? ((rev / total) * 1000).round().clamp(1, 1000) : 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            height: 12,
            child: Row(
              children: [
                for (final (i, r) in rows.indexed)
                  Expanded(
                    flex: flex(r.$1.revenue),
                    child: Container(
                      margin: EdgeInsetsDirectional.only(
                          end: i < rows.length - 1 ? 2 : 0),
                      color: r.$2,
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        for (final r in rows)
          _SplitRow(entry: r.$1, color: r.$2, total: total, currency: currency),
      ],
    );
  }
}

class _SplitRow extends StatelessWidget {
  const _SplitRow({
    required this.entry,
    required this.color,
    required this.total,
    required this.currency,
  });
  final _SplitEntry entry;
  final Color color;
  final double total;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final pct = total > 0 ? (entry.revenue / total * 100).round() : 0;
    return Container(
      constraints: const BoxConstraints(minHeight: 50),
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: AppColors.divider))),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body(14, w: FontWeight.w700)),
                Text(
                  (l?.tr('agenda_count') ?? '{count} RDV')
                      .replaceAll('{count}', '${entry.count}'),
                  style: AppText.muted(11.5),
                ),
              ],
            ),
          ),
          Text('$pct%',
              style: AppText.body(12.5,
                  w: FontWeight.w600, c: AppColors.textMuted)),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 84),
            child: Text(
              CurrencyHelper.format(entry.revenue, currency),
              textAlign: TextAlign.end,
              style: AppText.body(14, w: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Client row ───────────────────────────────────────────────────────────────

class _ClientRow extends StatelessWidget {
  const _ClientRow({
    required this.rank,
    required this.name,
    required this.visits,
    required this.revenue,
  });
  final int rank;
  final String name;
  final int visits;
  final String revenue;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return ListRow(
      padding: const EdgeInsets.symmetric(vertical: 6),
      leading: Stack(
        clipBehavior: Clip.none,
        children: [
          Avatar(name, size: 40),
          PositionedDirectional(
            end: -3,
            bottom: -3,
            child: Container(
              constraints: const BoxConstraints(minWidth: 18),
              height: 18,
              padding: const EdgeInsets.symmetric(horizontal: 3),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.greenDark,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: Colors.white, width: 2),
              ),
              child: Text('$rank',
                  style: AppText.body(9.5, w: FontWeight.w800, c: AppColors.cream)),
            ),
          ),
        ],
      ),
      title: name,
      subtitle: (l?.tr('clients_visits_count') ?? '{count} visite(s)')
          .replaceAll('{count}', '$visits'),
      trailing: Text(revenue, style: AppText.body(14, w: FontWeight.w800)),
    );
  }
}

// ── Product row ──────────────────────────────────────────────────────────────

class _ProductRow extends StatelessWidget {
  const _ProductRow({
    required this.name,
    required this.quantity,
    required this.revenue,
  });
  final String name;
  final int quantity;
  final String revenue;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return ListRow(
      padding: const EdgeInsets.symmetric(vertical: 4),
      minHeight: 48,
      leading: const IconTile(Icons.inventory_2_outlined,
          bg: AppColors.goldBg, fg: AppColors.goldFg, size: 36),
      title: name,
      subtitle: (l?.tr('statistics_sold_count') ?? '{count} vendu(s)')
          .replaceAll('{count}', '$quantity'),
      trailing: Text(revenue, style: AppText.body(14, w: FontWeight.w800)),
    );
  }
}

// ── Small blocks ─────────────────────────────────────────────────────────────

class _CreamTile extends StatelessWidget {
  const _CreamTile({
    required this.value,
    required this.label,
    this.hint,
    this.progress,
    this.onTap,
  });
  final String value;
  final String label;
  final String? hint;
  final double? progress;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.cream,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(value, style: AppText.display(26)),
                    ),
                  ),
                  if (onTap != null)
                    const Icon(Icons.chevron_right_rounded,
                        size: 18, color: AppColors.textMuted),
                ],
              ),
              const SizedBox(height: 4),
              Text(label, style: AppText.muted(12)),
              if (hint != null)
                Text(hint!, style: AppText.body(10.5, c: AppColors.textDisabled)),
              if (progress != null) ...[
                const SizedBox(height: 6),
                ProgressBar(progress!, height: 6),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _BigKv extends StatelessWidget {
  const _BigKv({required this.value, required this.label});
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(value, style: AppText.display(24)),
          ),
          const SizedBox(height: 2),
          Text(label, style: AppText.muted(12)),
        ],
      );
}

// ── Cancellation rate ────────────────────────────────────────────────────────

class _CancellationRate extends StatelessWidget {
  const _CancellationRate({required this.total, required this.cancelled});
  final int total;
  final int cancelled;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final rate = total > 0 ? (cancelled / total * 100) : 0.0;
    final isLow = rate < 15;
    final bg = isLow ? AppColors.greenSoft : const Color(0xFFFBF1EE);
    final fg = isLow ? AppColors.greenOk : AppColors.redFg;
    final titleColor = isLow ? AppColors.greenDeep : const Color(0xFF7A2F22);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      l?.tr('statistics_cancellation_rate') ?? "Taux d'annulation",
                      style: AppText.body(13.5, w: FontWeight.w700, c: titleColor),
                    ),
                    Pill(
                      isLow
                          ? (l?.tr('statistics_excellent') ?? 'Excellent !')
                          : (l?.tr('statistics_watch') ?? 'À surveiller'),
                      bg: Colors.white.withValues(alpha: .7),
                      fg: fg,
                      height: 22,
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  (l?.tr('statistics_cancellation_detail_short') ??
                          'Absents inclus · {cancelled} sur {total} RDV')
                      .replaceAll('{cancelled}', '$cancelled')
                      .replaceAll('{total}', '$total'),
                  style: AppText.body(12, c: fg),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text('${rate.toStringAsFixed(0)} %',
              style: AppText.display(28, c: fg)),
        ],
      ),
    );
  }
}

// Walk-ins all share clientId "walk-in": key them by phone digits (or name)
// so they don't merge into one fake "top client".
String _clientKey(AppointmentModel a) {
  if (a.clientId != 'walk-in') return a.clientId;
  final digits = (a.clientPhone ?? '').replaceAll(RegExp(r'\D'), '');
  if (digits.isNotEmpty) return 'walk-in:$digits';
  return 'walk-in:${(a.clientName ?? '').trim().toLowerCase()}';
}
