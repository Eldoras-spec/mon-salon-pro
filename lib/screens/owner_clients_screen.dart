import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../models/client_summary_model.dart';
import '../models/salon_model.dart';
import '../providers/owner_providers.dart';
import '../services/app_localizations.dart';
import '../services/database_service.dart';
import '../utils/currency_helper.dart';
import '../widgets/client_detail_sheet.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';

/// Medal tones for the top-3 clients (by revenue): gold, silver, bronze.
const _medals = [
  (AppColors.gold, Color(0xFF5E4714)),
  (Color(0xFFD9DCD6), Color(0xFF4A5148)),
  (Color(0xFFE3B48F), Color(0xFF6B3E20)),
];

class OwnerClientsScreen extends ConsumerWidget {
  const OwnerClientsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final summariesAsync = ref.watch(ownerClientSummariesProvider);
    final salonAsync = ref.watch(ownerSalonProvider);

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: summariesAsync.when(
          loading: () => const Center(
              child: CircularProgressIndicator(color: AppColors.green)),
          error: (e, _) => Center(child: Text('${l?.tr('common_error_short') ?? 'Erreur'} : $e')),
          data: (summaries) => _ClientsBody(
            summaries: summaries,
            salon: salonAsync.valueOrNull,
            salonId: salonAsync.valueOrNull?.id ?? '',
            currency: salonAsync.valueOrNull?.currency ?? 'MAD',
          ),
        ),
      ),
    );
  }
}

class _ClientsBody extends ConsumerStatefulWidget {
  const _ClientsBody({required this.summaries, required this.salon, required this.salonId, required this.currency});
  final List<ClientSummaryModel> summaries;
  final SalonModel? salon;
  final String salonId;
  final String currency;

  @override
  ConsumerState<_ClientsBody> createState() => _ClientsBodyState();
}

class _ClientsBodyState extends ConsumerState<_ClientsBody> {
  String _search = '';
  bool _showWalkIn = false;
  final _searchCtrl = TextEditingController();

  /// Tablet master-detail: id of the client shown in the right panel.
  String? _selectedId;

  /// Web dashboard: the fiche panel was closed (no default selection).
  bool _deskPanelClosed = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tablet = isTablet(context);

    var clients = widget.summaries
        .where((c) => _showWalkIn ? c.isWalkIn : !c.isWalkIn)
        .toList();

    if (_search.isNotEmpty) {
      final q = _search.toLowerCase();
      clients = clients
          .where((c) =>
              c.clientName.toLowerCase().contains(q) ||
              c.clientPhone.toLowerCase().contains(q))
          .toList();
      // + résultats serveur (clientes hors des pages chargées).
      final seen = {for (final c in clients) c.id};
      final remote = ref.watch(clientSearchProvider(_search.trim())).valueOrNull ?? const [];
      clients.addAll(remote.where((c) => (_showWalkIn ? c.isWalkIn : !c.isWalkIn) && seen.add(c.id)));
    }

    // Sort by totalSpent descending — same visual ranking as before.
    clients.sort((a, b) => b.totalSpent.compareTo(a.totalSpent));

    if (!tablet) {
      return _buildMaster(context, clients, tablet: false, selected: null);
    }

    if (isWideLayout(context)) return _desktop(context, clients);

    // Tablet: keep the selection if still in the filtered list, else the
    // first client.
    ClientSummaryModel? selected;
    for (final c in clients) {
      if (c.id == _selectedId) selected = c;
    }
    selected ??= clients.isNotEmpty ? clients.first : null;
    final salon = widget.salon;

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 380, child: _buildMaster(context, clients, tablet: true, selected: selected)),
          const SizedBox(width: 20),
          Expanded(
            child: selected == null || salon == null
                ? const SizedBox()
                : SingleChildScrollView(
                    padding: const EdgeInsets.only(bottom: 24),
                    child: AppCard(
                      padding: const EdgeInsets.all(22),
                      child: ClientDetailSheet(
                        key: ValueKey('detail_${selected.id}'),
                        client: selected,
                        salon: salon,
                        embedded: true,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildMaster(BuildContext context, List<ClientSummaryModel> clients,
      {required bool tablet, required ClientSummaryModel? selected}) {
    final l = AppLocalizations.of(context);
    final current = ref.watch(clientsPeriodProvider);
    const periods = [ClientsPeriod.last6Months, ClientsPeriod.lastYear, ClientsPeriod.all];

    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ScreenTitle(
          l?.tr('clients_title') ?? 'Mes clients',
          // Tablet: the screen lives inside the sidebar shell (not pushed).
          onBack: tablet ? null : () => Navigator.pop(context),
          actions: [
            SoftButton(
              l?.tr('clients_blacklist') ?? 'Blacklist',
              icon: Icons.block,
              iconColor: AppColors.redFg,
              bg: AppColors.white,
              height: 40,
              expand: false,
              onTap: () => _openBlacklist(context),
            ),
          ],
        ),
        const SizedBox(height: 12),
        ChipRow(
          items: [
            l?.tr('clients_period_6m') ?? '6 mois',
            l?.tr('clients_period_1y') ?? '1 an',
            l?.tr('clients_period_all') ?? 'Tous',
          ],
          selected: periods.indexOf(current),
          onSelect: (i) => ref.read(clientsPeriodProvider.notifier).state = periods[i],
        ),
        Segmented(
          items: [
            l?.tr('clients_app') ?? 'Clients app',
            l?.tr('clients_walkin') ?? 'Réservations site',
          ],
          selected: _showWalkIn ? 1 : 0,
          onSelect: (i) => setState(() => _showWalkIn = i == 1),
        ),
        const SizedBox(height: 10),
        AppField(
          controller: _searchCtrl,
          hint: l?.tr('clients_search_hint') ?? 'Rechercher un client…',
          icon: Icons.search,
          onChanged: (v) => setState(() => _search = v),
        ),
        const SizedBox(height: 10),
        Text(
          (l?.tr('clients_count_sorted') ?? "{count} clients · triés par chiffre d'affaires")
              .replaceAll('{count}', '${clients.length}'),
          style: AppText.body(13, w: FontWeight.w600, c: AppColors.textMuted),
        ),
        const SizedBox(height: 10),
      ],
    );

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(tablet ? 0 : 20, tablet ? 0 : 12, tablet ? 0 : 20, 0),
          sliver: SliverToBoxAdapter(child: header),
        ),
        if (clients.isEmpty)
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: tablet ? 0 : 20),
            sliver: SliverToBoxAdapter(
              child: EmptyState(
                icon: Icons.people_outline_rounded,
                title: _search.isNotEmpty
                    ? l?.tr('clients_not_found') ?? 'Aucun client trouvé'
                    : l?.tr('clients_empty') ?? 'Aucun client pour le moment',
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(tablet ? 0 : 20, 0, tablet ? 0 : 20, 32),
            sliver: SliverList.builder(
              itemCount: clients.length,
              itemBuilder: (_, i) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _ClientCard(
                  key: ValueKey(clients[i].id),
                  client: clients[i],
                  rank: i + 1,
                  salonId: widget.salonId,
                  currency: widget.currency,
                  selected: tablet && selected?.id == clients[i].id,
                  onSelect: tablet ? () => setState(() => _selectedId = clients[i].id) : null,
                ),
              ),
            ),
          ),
        if (_hasMore)
          SliverToBoxAdapter(
            child: Padding(padding: const EdgeInsets.only(bottom: 32), child: _loadMoreButton(context)),
          ),
      ],
    );
  }

  /// Une page pleine laisse supposer d'autres clientes à charger.
  bool get _hasMore => _search.isEmpty && widget.summaries.length >= ref.watch(clientsPageLimitProvider);

  Widget _loadMoreButton(BuildContext context) => Center(
        child: TextButton.icon(
          onPressed: () => ref.read(clientsPageLimitProvider.notifier).state += clientsPageSize,
          style: TextButton.styleFrom(foregroundColor: AppColors.green),
          icon: const Icon(Icons.expand_more_rounded),
          label: Text(AppLocalizations.of(context)?.tr('clients_load_more') ?? 'Charger plus'),
        ),
      );

  /// Web dashboard: header, filters on one line, clients table on the left
  /// and the client fiche in a 480 px panel on the right.
  Widget _desktop(BuildContext context, List<ClientSummaryModel> clients) {
    final l = AppLocalizations.of(context);
    final current = ref.watch(clientsPeriodProvider);
    const periods = [ClientsPeriod.last6Months, ClientsPeriod.lastYear, ClientsPeriod.all];
    final salon = widget.salon;

    // Same default as tablet (first client), unless the panel was closed.
    ClientSummaryModel? selected = clients.where((c) => c.id == _selectedId).firstOrNull;
    if (selected == null && !_deskPanelClosed && clients.isNotEmpty) selected = clients.first;

    final ranks = {for (var i = 0; i < clients.length; i++) clients[i].id: i + 1};

    Widget table() {
      if (clients.isEmpty) {
        return Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(AppRadius.card),
            boxShadow: AppShadows.card,
          ),
          child: Center(
            child: EmptyState(
              icon: Icons.people_outline_rounded,
              boxed: false,
              title: _search.isNotEmpty
                  ? l?.tr('clients_not_found') ?? 'Aucun client trouvé'
                  : l?.tr('clients_empty') ?? 'Aucun client pour le moment',
            ),
          ),
        );
      }
      return DeskTable<ClientSummaryModel>(
        columns: [
          DeskCol(l?.tr('clients_col_rank') ?? 'Rang', flex: 6),
          DeskCol(l?.tr('appt_col_client') ?? 'Client', flex: 22),
          DeskCol(l?.tr('clients_visits_count_short') ?? 'Visites', flex: 8),
          DeskCol(l?.tr('clients_stat_revenue') ?? 'CA', flex: 13),
          DeskCol(l?.tr('client_detail_fav_service') ?? 'Service favori', flex: 14),
          DeskCol(l?.tr('client_detail_last_visit') ?? 'Dernière visite', flex: 13),
        ],
        rows: clients,
        selected: (c) => c.id == selected?.id,
        onTap: (c) => setState(() {
          _selectedId = c.id;
          _deskPanelClosed = false;
        }),
        cells: (c) => [
          _RankBadge(ranks[c.id] ?? 0),
          Row(children: [
            Avatar(c.clientName.isNotEmpty ? c.clientName : '?', size: 32),
            const SizedBox(width: 10),
            Expanded(child: DeskCell2(c.clientName, c.clientPhone)),
          ]),
          Text('${c.visitCount}', style: AppText.body(13.5, w: FontWeight.w600)),
          Text(CurrencyHelper.format(c.totalSpent, widget.currency),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body(13.5, w: FontWeight.w700)),
          Text(c.favoriteService,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body(13.5, w: FontWeight.w600)),
          Text(_lastVisitText(l, c.lastVisit),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body(13, w: FontWeight.w600, c: AppColors.textMuted)),
        ],
        trailingWidth: 44,
        trailing: (c) => PopupMenuButton<String>(
          onSelected: (value) => _clientMenuAction(context, value, c, widget.salonId),
          icon: const Icon(Icons.more_horiz, color: AppColors.textMuted),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          itemBuilder: (_) => _clientMenuItems(l, c),
        ),
      );
    }

    Widget panel() {
      if (selected == null || salon == null) {
        return DeskPanelEmpty(
          icon: Icons.touch_app_outlined,
          title: l?.tr('clients_select_prompt') ?? 'Sélectionnez un client',
        );
      }
      return DeskPanel(
        onClose: () => setState(() {
          _selectedId = null;
          _deskPanelClosed = true;
        }),
        child: ClientDetailSheet(
          key: ValueKey('detail_${selected.id}'),
          client: selected,
          salon: salon,
          embedded: true,
        ),
      );
    }

    return CallbackShortcuts(
      bindings: {
        // Échap ferme la fiche.
        const SingleActivator(LogicalKeyboardKey.escape): () => setState(() {
              _selectedId = null;
              _deskPanelClosed = true;
            }),
      },
      child: Focus(
        autofocus: true,
        child: DeskPage(
          scroll: false,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            DeskHeader(
              l?.tr('clients_title') ?? 'Mes clients',
              subtitle: (l?.tr('clients_count_sorted') ?? "{count} clients · triés par chiffre d'affaires")
                  .replaceAll('{count}', '${clients.length}'),
              actions: [
                SoftButton(
                  l?.tr('clients_blacklist') ?? 'Blacklist',
                  icon: Icons.block,
                  iconColor: AppColors.redFg,
                  bg: AppColors.white,
                  height: 44,
                  expand: false,
                  onTap: () => _openBlacklist(context),
                ),
              ],
            ),
            const SizedBox(height: 16),
            // Filters on one line.
            Row(children: [
              for (var i = 0; i < periods.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                AppChip(
                  [
                    l?.tr('clients_period_6m') ?? '6 mois',
                    l?.tr('clients_period_1y') ?? '1 an',
                    l?.tr('clients_period_all') ?? 'Tous',
                  ][i],
                  active: periods[i] == current,
                  onTap: () => ref.read(clientsPeriodProvider.notifier).state = periods[i],
                ),
              ],
              const SizedBox(width: 16),
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: SizedBox(
                  width: 340,
                  child: Segmented(
                    height: 34,
                    items: [
                      l?.tr('clients_app') ?? 'Clients app',
                      l?.tr('clients_walkin') ?? 'Réservations site',
                    ],
                    selected: _showWalkIn ? 1 : 0,
                    onSelect: (i) => setState(() => _showWalkIn = i == 1),
                  ),
                ),
              ),
              const Spacer(),
              SizedBox(
                width: 280,
                child: AppField(
                  controller: _searchCtrl,
                  hint: l?.tr('clients_search_hint') ?? 'Rechercher un client…',
                  icon: Icons.search,
                  onChanged: (v) => setState(() => _search = v),
                ),
              ),
            ]),
            const SizedBox(height: 16),
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(
                  child: Column(children: [
                    Expanded(child: table()),
                    if (_hasMore) Padding(padding: const EdgeInsets.only(top: 8), child: _loadMoreButton(context)),
                  ]),
                ),
                const SizedBox(width: 16),
                panel(),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  void _openBlacklist(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _BlacklistScreen(salonId: widget.salonId),
      ),
    );
  }
}

// ─── Blacklist Screen ─────────────────────────────────────────────────────────

class _BlacklistScreen extends StatefulWidget {
  const _BlacklistScreen({required this.salonId});
  final String salonId;

  @override
  State<_BlacklistScreen> createState() => _BlacklistScreenState();
}

class _BlacklistScreenState extends State<_BlacklistScreen> {
  List<Map<String, dynamic>> _blacklist = [];
  bool _loading = true;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _loadBlacklist();
  }

  Future<void> _loadBlacklist() async {
    final list = await DatabaseService().getBlacklist(widget.salonId);
    if (!mounted) return;
    setState(() {
      _blacklist = list;
      _loading = false;
    });
  }

  Future<void> _removeFromBlacklist(Map<String, dynamic> entry) async {
    final l = AppLocalizations.of(context);
    final confirm = await showConfirm(
      context,
      icon: Icons.lock_open_rounded,
      title: l?.tr('clients_bl_remove_title') ?? 'Débloquer ce client ?',
      text: (l?.tr('clients_bl_remove_msg') ?? '{name} pourra à nouveau réserver.')
          .replaceAll('{name}', entry['name'] ?? entry['phone'] ?? ''),
      confirm: l?.tr('clients_bl_unblock') ?? 'Débloquer',
      cancel: l?.tr('common_cancel') ?? 'Annuler',
      tone: AppColors.green,
      toneBg: AppColors.greenSoft,
    );

    if (confirm) {
      await DatabaseService().removeFromBlacklist(widget.salonId, entry);
      _loadBlacklist();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);

    final filtered = _search.isEmpty
        ? _blacklist
        : _blacklist.where((entry) {
            final q = _search.toLowerCase();
            final name = (entry['name'] ?? '').toString().toLowerCase();
            final phone = (entry['phone'] ?? '').toString().toLowerCase();
            return name.contains(q) || phone.contains(q);
          }).toList();

    if (isWideLayout(context)) return _desktop(context, l, filtered);

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: MaxWidth(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            children: [
              ScreenTitle(
                l?.tr('clients_blacklist') ?? 'Blacklist',
                subtitle: _loading
                    ? null
                    : (l?.tr('clients_bl_count') ?? '{count} client(s) bloqué(s)')
                        .replaceAll('{count}', '${_blacklist.length}'),
                onBack: () => Navigator.pop(context),
              ),
              const SizedBox(height: 14),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.only(top: 40),
                  child: Center(child: CircularProgressIndicator(color: AppColors.green)),
                )
              else if (_blacklist.isEmpty)
                EmptyState(
                  icon: Icons.check_circle_outline,
                  title: l?.tr('clients_bl_empty') ?? 'Aucun client bloqué',
                )
              else ...[
                AppField(
                  hint: l?.tr('clients_search_hint') ?? 'Rechercher…',
                  icon: Icons.search,
                  onChanged: (v) => setState(() => _search = v),
                ),
                const SizedBox(height: 12),
                if (filtered.isEmpty)
                  EmptyState(
                    icon: Icons.check_circle_outline,
                    title: l?.tr('clients_bl_empty') ?? 'Aucun client bloqué',
                  )
                else
                  DividedList(
                    children: [
                      for (final entry in filtered) _blacklistRow(l, entry),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Web dashboard: blacklist as a table (Client · Téléphone · Bloqué le ·
  /// Débloquer).
  Widget _desktop(BuildContext context, AppLocalizations? l, List<Map<String, dynamic>> filtered) {
    final empty = EmptyState(
      icon: Icons.check_circle_outline,
      title: l?.tr('clients_bl_empty') ?? 'Aucun client bloqué',
    );
    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: DeskPage(
          maxWidth: 860,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            DeskHeader(
              l?.tr('clients_blacklist') ?? 'Blacklist',
              subtitle: _loading
                  ? null
                  : (l?.tr('clients_bl_count') ?? '{count} client(s) bloqué(s)')
                      .replaceAll('{count}', '${_blacklist.length}'),
              onBack: () => Navigator.pop(context),
              actions: [
                if (!_loading && _blacklist.isNotEmpty)
                  SizedBox(
                    width: 260,
                    child: AppField(
                      hint: l?.tr('clients_search_hint') ?? 'Rechercher…',
                      icon: Icons.search,
                      onChanged: (v) => setState(() => _search = v),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            if (_loading)
              const Padding(
                padding: EdgeInsets.only(top: 40),
                child: Center(child: CircularProgressIndicator(color: AppColors.green)),
              )
            else if (filtered.isEmpty)
              empty
            else
              DeskTable<Map<String, dynamic>>(
                shrinkWrap: true,
                columns: [
                  DeskCol(l?.tr('appt_col_client') ?? 'Client', flex: 14),
                  DeskCol(l?.tr('appointments_client_phone') ?? 'Téléphone', flex: 10),
                  DeskCol(l?.tr('clients_bl_since') ?? 'Bloqué le', flex: 8),
                  const DeskCol('', flex: 8, alignEnd: true),
                ],
                rows: filtered,
                cells: (entry) {
                  final String name = entry['name'] ?? '—';
                  final String phone = entry['phone'] ?? '';
                  final blockedAt = entry['blockedAt'] != null
                      ? (entry['blockedAt'] as Timestamp).toDate()
                      : null;
                  final muted = AppText.body(13.5, w: FontWeight.w600, c: AppColors.textMuted);
                  return [
                    Row(children: [
                      Avatar(name, size: 32, tone: (AppColors.redBg, AppColors.redFg)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(name,
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body(13.5, w: FontWeight.w700)),
                      ),
                    ]),
                    Text(phone, maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
                    Text(blockedAt == null ? '' : '${blockedAt.day}/${blockedAt.month}/${blockedAt.year}', style: muted),
                    SoftButton(
                      l?.tr('clients_bl_unblock') ?? 'Débloquer',
                      bg: AppColors.greenSoft,
                      fg: AppColors.greenOk,
                      height: 36,
                      expand: false,
                      onTap: () => _removeFromBlacklist(entry),
                    ),
                  ];
                },
              ),
          ]),
        ),
      ),
    );
  }

  Widget _blacklistRow(AppLocalizations? l, Map<String, dynamic> entry) {
    final String name = entry['name'] ?? '—';
    final String phone = entry['phone'] ?? '';
    final blockedAt = entry['blockedAt'] != null
        ? (entry['blockedAt'] as Timestamp).toDate()
        : null;
    final sub = [
      if (phone.isNotEmpty) phone,
      if (blockedAt != null)
        '${l?.tr('clients_bl_since') ?? 'Bloqué le'} ${blockedAt.day}/${blockedAt.month}/${blockedAt.year}',
    ].join(' · ');

    return ListRow(
      key: ValueKey('bl_${entry['id'] ?? phone}'),
      leading: Avatar(name, size: 42, tone: (AppColors.redBg, AppColors.redFg)),
      title: name,
      subtitle: sub.isEmpty ? null : sub,
      trailing: SoftButton(
        l?.tr('clients_bl_unblock') ?? 'Débloquer',
        bg: AppColors.greenSoft,
        fg: AppColors.greenOk,
        height: 36,
        expand: false,
        onTap: () => _removeFromBlacklist(entry),
      ),
    );
  }
}

// ─── Client Card ──────────────────────────────────────────────────────────────

class _ClientCard extends StatelessWidget {
  const _ClientCard({
    super.key,
    required this.client,
    required this.rank,
    required this.salonId,
    required this.currency,
    this.selected = false,
    this.onSelect,
  });
  final ClientSummaryModel client;
  final int rank;
  final String salonId;
  final String currency;
  final bool selected;

  /// Tablet: select into the right panel. Null on phone → bottom sheet.
  final VoidCallback? onSelect;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final daysSinceLast =
        DateTime.now().difference(client.lastVisit).inDays;
    final lastVisitLabel = daysSinceLast == 0
        ? l?.tr('clients_today') ?? "Aujourd'hui"
        : daysSinceLast == 1
            ? l?.tr('clients_yesterday') ?? 'Hier'
            : (l?.tr('clients_days_ago') ?? 'Il y a {days} jours').replaceAll('{days}', '$daysSinceLast');

    // Tapping anywhere (other than the trailing popup-menu button — which
    // Flutter routes first) opens the client detail: bottom sheet on
    // phone, right-hand panel on tablet.
    return Consumer(builder: (context, ref, _) {
      return AppCard(
        border: selected ? AppColors.green : null,
        padding: const EdgeInsets.all(14),
        onTap: () {
          if (onSelect != null) {
            onSelect!();
            return;
          }
          final salon = ref.read(ownerSalonProvider).valueOrNull;
          if (salon == null) return;
          showClientDetailSheet(context, client: client, salon: salon);
        },
        child: _buildCard(context, l, lastVisitLabel),
      );
    });
  }

  Widget _buildLeading() {
    if (rank <= 3) {
      final medal = _medals[rank - 1];
      return Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: medal.$1, shape: BoxShape.circle),
            child: Icon(Icons.star_rounded, color: medal.$2),
          ),
          Positioned(
            right: -3,
            bottom: -3,
            child: Container(
              width: 18,
              height: 18,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.greenDark,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.white, width: 2),
              ),
              child: Text('$rank', style: AppText.body(9.5, w: FontWeight.w800, c: AppColors.cream)),
            ),
          ),
        ],
      );
    }
    return Avatar(client.clientName.isNotEmpty ? client.clientName : '?');
  }

  Widget _buildCard(BuildContext context, AppLocalizations? l, String lastVisitLabel) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header row
        Row(
          children: [
            _buildLeading(),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    client.clientName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body(15, w: FontWeight.w700),
                  ),
                  if (client.clientPhone.isNotEmpty)
                    Text(client.clientPhone, style: AppText.muted(12.5)),
                ],
              ),
            ),
            PopupMenuButton<String>(
              onSelected: (value) => _handleMenuAction(context, value),
              icon: const Icon(Icons.more_horiz, color: AppColors.textMuted),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              itemBuilder: (_) => _clientMenuItems(l, client),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.cream,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Expanded(flex: 8, child: _kv('${client.visitCount}', l?.tr('clients_visits_count_short') ?? 'Visites')),
              Expanded(flex: 10, child: _kv(CurrencyHelper.format(client.totalSpent, currency), l?.tr('clients_stat_revenue') ?? 'CA')),
              Expanded(flex: 13, child: _kv(client.favoriteService, l?.tr('client_detail_fav_service') ?? 'Service favori')),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          (l?.tr('clients_last_visit') ?? 'Dernière visite : {label}').replaceAll('{label}', lastVisitLabel),
          style: AppText.muted(12.5),
        ),
      ],
    );
  }

  Widget _kv(String value, String label) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body(14.5, w: FontWeight.w800)),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.muted(11)),
        ],
      );

  void _handleMenuAction(BuildContext context, String action) =>
      _clientMenuAction(context, action, client, salonId);
}

/// Items of the client ⋯ menu (card on phone / tablet, table row on the
/// web dashboard).
List<PopupMenuEntry<String>> _clientMenuItems(AppLocalizations? l, ClientSummaryModel client) => [
      if (client.clientPhone.isNotEmpty)
        PopupMenuItem(
          value: 'whatsapp',
          child: Row(
            children: [
              Icon(FontAwesomeIcons.whatsapp.data, size: 16, color: AppColors.whatsapp),
              const SizedBox(width: 10),
              Text(
                l?.tr('clients_whatsapp') ?? 'Contacter sur WhatsApp',
                style: AppText.body(14, w: FontWeight.w700),
              ),
            ],
          ),
        ),
      PopupMenuItem(
        value: 'block',
        child: Row(
          children: [
            const Icon(Icons.block, size: 16, color: AppColors.redFg),
            const SizedBox(width: 10),
            Text(
              l?.tr('clients_block') ?? 'Bloquer',
              style: AppText.body(14, w: FontWeight.w700, c: AppColors.redFg),
            ),
          ],
        ),
      ),
    ];

/// ⋯ menu actions of a client.
void _clientMenuAction(BuildContext context, String action, ClientSummaryModel client, String salonId) {
  if (action == 'whatsapp' && client.clientPhone.isNotEmpty) {
    // The clientPhone field semantically holds the WhatsApp number
    // since the SMS→WA migration. Open wa.me deeplink instead of tel:.
    final digits = client.clientPhone.replaceAll(RegExp(r'\D'), '');
    launchUrl(
      Uri.parse('https://wa.me/$digits'),
      mode: LaunchMode.externalApplication,
    );
  } else if (action == 'block') {
    _blockClient(context, client, salonId);
  }
}

void _blockClient(BuildContext context, ClientSummaryModel client, String salonId) async {
  final l = AppLocalizations.of(context);
  final confirm = await showConfirm(
    context,
    icon: Icons.block_rounded,
    title: l?.tr('clients_block_title') ?? 'Bloquer ce client ?',
    text: (l?.tr('clients_block_msg') ?? '{name} ne pourra plus réserver dans votre salon.')
        .replaceAll('{name}', client.clientName),
    confirm: l?.tr('clients_block') ?? 'Bloquer',
    cancel: l?.tr('common_cancel') ?? 'Annuler',
  );

  if (confirm && context.mounted) {
    final entry = <String, dynamic>{
      'name': client.clientName,
      'blockedAt': Timestamp.now(),
    };
    if (client.clientPhone.isNotEmpty) {
      entry['phone'] = client.clientPhone;
    }
    if (!client.isWalkIn && client.clientId.isNotEmpty) {
      entry['userId'] = client.clientId;
    }

    await DatabaseService().addToBlacklist(salonId, entry);

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            (l?.tr('clients_blocked_success') ?? '{name} a été bloqué')
                .replaceAll('{name}', client.clientName),
          ),
          backgroundColor: AppColors.redFg,
        ),
      );
    }
  }
}

/// « Aujourd'hui » / « Hier » / « Il y a N jours ».
String _lastVisitText(AppLocalizations? l, DateTime lastVisit) {
  final days = DateTime.now().difference(lastVisit).inDays;
  if (days == 0) return l?.tr('clients_today') ?? "Aujourd'hui";
  if (days == 1) return l?.tr('clients_yesterday') ?? 'Hier';
  return (l?.tr('clients_days_ago') ?? 'Il y a {days} jours').replaceAll('{days}', '$days');
}

// ─── Web dashboard (window ≥ 1100 px) ─────────────────────────────────────────

/// Rank cell: gold / silver / bronze medal for the top 3, plain number after.
class _RankBadge extends StatelessWidget {
  const _RankBadge(this.rank);
  final int rank;
  @override
  Widget build(BuildContext context) {
    final medal = rank <= 3 ? _medals[rank - 1] : null;
    return Container(
      width: 28,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: medal?.$1, shape: BoxShape.circle),
      child: Text(
        '$rank',
        style: AppText.body(12, w: FontWeight.w800, c: medal?.$2 ?? AppColors.textMuted),
      ),
    );
  }
}
