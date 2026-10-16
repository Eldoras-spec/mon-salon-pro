import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../models/salon_model.dart';
import '../models/team_member_model.dart';
import '../providers/owner_providers.dart';
import '../services/app_localizations.dart';
import '../utils/number_format.dart';
import 'package:firebase_storage/firebase_storage.dart';
import '../services/database_service.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import '../widgets/member_avatar.dart';
import '../widgets/service_form_dialog.dart';
import '../utils/currency_helper.dart';

/// Strips the trailing " *" some legacy labels carry, so the required
/// marker can be drawn by [FieldLabel] instead.
String _stripStar(String s) => s.replaceAll(RegExp(r'\s*\*\s*$'), '');

class OwnerServicesScreen extends ConsumerStatefulWidget {
  const OwnerServicesScreen({super.key, this.initialTab = 0});

  /// Tab to open on: 0 = Services, 1 = Packs, 2 = Priority.
  final int initialTab;

  @override
  ConsumerState<OwnerServicesScreen> createState() => _OwnerServicesScreenState();
}

class _OwnerServicesScreenState extends ConsumerState<OwnerServicesScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  List<Map<String, dynamic>> _services = [];
  List<Map<String, dynamic>> _packs = [];
  bool _loading = false;
  bool _initialized = false;
  String? _categoryFilter; // null = all
  bool _showPersonalized = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
    );
    _tabController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _initFromSalon(SalonModel salon) {
    if (_initialized) return;
    _services = List<Map<String, dynamic>>.from(
        salon.services.map((s) => Map<String, dynamic>.from(s)));
    _packs = List<Map<String, dynamic>>.from(
        salon.servicePacks.map((p) => Map<String, dynamic>.from(p)));
    _initialized = true;
  }

  Map<String, Set<String>> _buildServiceMemberMap(List<TeamMemberModel> members) {
    final map = <String, Set<String>>{};
    for (final m in members) {
      for (final sName in m.assignedServiceNames) {
        map.putIfAbsent(sName, () => {}).add(m.name);
      }
    }
    return map;
  }

  Future<void> _save(SalonModel salon) async {
    setState(() => _loading = true);
    try {
      final categories = _services
          .map((s) => s['category'] as String? ?? '')
          .where((c) => c.isNotEmpty)
          .toSet()
          .toList();

      final updated = salon.copyWith(
        services: _services,
        serviceCategories: categories,
        servicePacks: _packs,
      );
      await DatabaseService().saveSalon(updated);

      // Update team member assignments
      final hasAssignments = _services.any((s) =>
          (s['assignedMembers'] as List?)?.isNotEmpty == true);
      if (hasAssignments) {
        final teamMembers = ref.read(ownerTeamProvider).valueOrNull ?? [];
        for (final member in teamMembers) {
          final assignedServices = _services
              .where((s) {
                final members = List<String>.from(s['assignedMembers'] ?? []);
                return members.contains(member.name);
              })
              .map((s) => s['name'] as String)
              .toList();
          await DatabaseService().updateTeamMember(
            salon.id, member.id, {'assignedServiceNames': assignedServices},
          );
        }
      }

      if (mounted) {
        ref.invalidate(ownerSalonProvider);
        showToast(context, AppLocalizations.of(context)?.tr('common_saved') ?? 'Sauvegardé');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context)?.tr('common_error_retry') ?? 'Une erreur est survenue. Réessayez.'),
            backgroundColor: AppColors.redFg,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final salonAsync = ref.watch(ownerSalonProvider);
    final salon = salonAsync.valueOrNull;

    if (salon != null) _initFromSalon(salon);

    final tab = _tabController.index;
    final canPop = Navigator.of(context).canPop();

    if (isWideLayout(context)) return _desktop(l, salon, tab, canPop);

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.screen, 10, AppSpace.screen, 0),
              child: ScreenTitle(
                l?.tr('services_title') ?? 'Services & Packs',
                onBack: canPop ? () => Navigator.pop(context) : null,
                actions: [
                  if (_loading)
                    const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.green),
                    ),
                  if (tab < 2)
                    RoundIconButton(
                      icon: Icons.add_rounded,
                      bg: AppColors.green,
                      fg: Colors.white,
                      onTap: () {
                        if (_tabController.index == 0) {
                          _showServiceDialog(null, salon);
                        } else {
                          _showPackDialog(null, salon);
                        }
                      },
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.screen),
              child: MaxWidth(
                width: 460,
                child: Segmented(
                  items: [
                    '${l?.tr('services_tab') ?? 'Services'} (${_services.length})',
                    '${l?.tr('packs_tab') ?? 'Packs'} (${_packs.length})',
                    l?.tr('services_priority_tab') ?? 'Priorité',
                  ],
                  selected: tab,
                  onSelect: (i) => _tabController.animateTo(i),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: salon == null
                  ? const Center(child: CircularProgressIndicator(color: AppColors.green))
                  : TabBarView(
                      controller: _tabController,
                      children: [
                        _buildServicesList(l, salon),
                        _buildPacksList(l, salon),
                        _buildPriorityTab(l, salon),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  /// Number of grid columns on tablet, from the width actually available
  /// (the screen is rendered next to the sidebar).
  int _tabletCols(double width, {int max = 3}) => width >= 900 ? max : 2;

  Widget _empty(IconData icon, String title) => ListView(
        padding: const EdgeInsets.fromLTRB(AppSpace.screen, 12, AppSpace.screen, 32),
        children: [MaxWidth(width: 520, child: EmptyState(icon: icon, title: title))],
      );

  // ── Large-screen layout (web dashboard, window ≥ 1100 px) ─────
  //
  // Same data / actions as the phone & tablet layout; only the
  // presentation changes: no swipeable TabBarView (the Segmented drives
  // the tab), services in a table, packs and priorities in 3-col grids.

  Widget _desktop(AppLocalizations? l, SalonModel? salon, int tab, bool canPop) {
    Widget content;
    if (salon == null) {
      content = const Padding(
        padding: EdgeInsets.only(top: 60),
        child: Center(child: CircularProgressIndicator(color: AppColors.green)),
      );
    } else if (tab == 0) {
      content = _deskServices(l, salon);
    } else if (tab == 1) {
      content = _deskPacks(l, salon);
    } else {
      content = _deskPriority(l, salon);
    }

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        child: DeskPage(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DeskHeader(
                l?.tr('services_title') ?? 'Services & Packs',
                onBack: canPop ? () => Navigator.pop(context) : null,
                actions: [
                  if (_loading)
                    const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.green),
                    ),
                  if (tab < 2)
                    Tooltip(
                      message: tab == 0
                          ? (l?.tr('salon_service_form_new') ?? 'Nouveau service')
                          : (l?.tr('pack_new') ?? 'Nouveau pack'),
                      child: RoundIconButton(
                        icon: Icons.add_rounded,
                        bg: AppColors.green,
                        fg: Colors.white,
                        onTap: () {
                          if (_tabController.index == 0) {
                            _showServiceDialog(null, salon);
                          } else {
                            _showPackDialog(null, salon);
                          }
                        },
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: SizedBox(
                  width: 520,
                  child: Segmented(
                    items: [
                      '${l?.tr('services_tab') ?? 'Services'} (${_services.length})',
                      '${l?.tr('packs_tab') ?? 'Packs'} (${_packs.length})',
                      l?.tr('services_priority_tab') ?? 'Priorité',
                    ],
                    selected: tab,
                    onSelect: (i) => _tabController.index = i,
                  ),
                ),
              ),
              const SizedBox(height: 18),
              content,
            ],
          ),
        ),
      ),
    );
  }

  Widget _deskEmpty(IconData icon, String title) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Center(child: SizedBox(width: 520, child: EmptyState(icon: icon, title: title))),
      );

  Widget _deskServices(AppLocalizations? l, SalonModel salon) {
    if (_services.isEmpty) {
      return _deskEmpty(Icons.content_cut, l?.tr('services_empty') ?? 'Aucun service');
    }

    final categories = _services
        .where((s) => s['visibleTo'] == null)
        .map((s) => s['category'] as String? ?? '')
        .where((c) => c.isNotEmpty)
        .toSet()
        .toList();
    final hasPersonalized = _services.any((s) => s['visibleTo'] != null);
    final filtered = _services.where((s) {
      final isPersonalized = s['visibleTo'] != null;
      if (_showPersonalized) return isPersonalized;
      if (isPersonalized) return false;
      if (_categoryFilter != null && s['category'] != _categoryFilter) return false;
      return true;
    }).toList();

    final team = ref.watch(ownerTeamProvider).valueOrNull ?? const <TeamMemberModel>[];
    final teamByName = {for (final m in team) m.name: m};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Category chips wrap on large screens (no horizontal swipe).
        Wrap(spacing: 8, runSpacing: 8, children: [
          AppChip(
            l?.tr('common_all') ?? 'Tous',
            active: _categoryFilter == null && !_showPersonalized,
            onTap: () => setState(() {
              _categoryFilter = null;
              _showPersonalized = false;
            }),
          ),
          for (final c in categories)
            AppChip(
              c,
              active: _categoryFilter == c,
              onTap: () => setState(() {
                _categoryFilter = c;
                _showPersonalized = false;
              }),
            ),
          if (hasPersonalized)
            AppChip(
              l?.tr('services_personalized') ?? 'Personnalisé',
              active: _showPersonalized,
              onTap: () => setState(() {
                _showPersonalized = true;
                _categoryFilter = null;
              }),
            ),
        ]),
        const SizedBox(height: 16),
        if (filtered.isEmpty)
          _deskEmpty(Icons.content_cut, l?.tr('services_empty') ?? 'Aucun service')
        else
          DeskTable<Map<String, dynamic>>(
            shrinkWrap: true,
            columns: [
              DeskCol(_stripStar(l?.tr('salon_service_form_name') ?? 'Nom du service'), flex: 16),
              DeskCol(_stripStar(l?.tr('salon_service_form_category') ?? 'Catégorie'), flex: 10),
              DeskCol(_stripStar(l?.tr('salon_service_form_duration') ?? 'Durée'), flex: 7),
              DeskCol(_stripStar(l?.tr('salon_service_form_price') ?? 'Prix'), flex: 7),
              DeskCol(_stripStar(l?.tr('salon_service_form_assigned') ?? 'Réalisé par'), flex: 15),
            ],
            rows: filtered,
            onTap: (svc) => _showServiceDialog(_services.indexOf(svc), salon),
            cells: (svc) => _deskServiceCells(svc, l, salon, teamByName),
            trailing: (svc) => Row(mainAxisSize: MainAxisSize.min, children: [
              Tooltip(
                message: l?.tr('common_edit') ?? 'Modifier',
                child: RoundIconButton(
                  icon: Icons.edit_outlined,
                  bg: AppColors.beige,
                  size: 36,
                  onTap: () => _showServiceDialog(_services.indexOf(svc), salon),
                ),
              ),
              const SizedBox(width: 6),
              Tooltip(
                message: l?.tr('common_delete') ?? 'Supprimer',
                child: RoundIconButton(
                  icon: Icons.delete_outline,
                  bg: AppColors.redBg,
                  fg: AppColors.redFg,
                  size: 36,
                  onTap: () => _deleteService(_services.indexOf(svc), l, salon),
                ),
              ),
            ]),
          ),
      ],
    );
  }

  List<Widget> _deskServiceCells(
    Map<String, dynamic> svc,
    AppLocalizations? l,
    SalonModel salon,
    Map<String, TeamMemberModel> teamByName,
  ) {
    final name = '${svc['name'] ?? 'Service'}';
    final category = '${svc['category'] ?? ''}';
    final duration = svc['duration'] ?? 30;
    final price = (svc['price'] as num?)?.toDouble() ?? 0;
    final isComplex = svc['isComplex'] == true;
    final assignedMembers = List<String>.from(svc['assignedMembers'] ?? []);
    final shown = assignedMembers.take(4).toList();

    return [
      Row(children: [
        Flexible(
          child: Text(name,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body(13.5, w: FontWeight.w700)),
        ),
        if (isComplex) ...[
          const SizedBox(width: 6),
          Pill(l?.tr('services_options_badge') ?? 'Options', bg: AppColors.blueBg, fg: AppColors.blueFg, height: 22),
        ],
      ]),
      Text(category.isEmpty ? '—' : category,
          maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body(13, w: FontWeight.w600, c: AppColors.textMuted)),
      Text('$duration min', style: AppText.body(13, w: FontWeight.w600, c: AppColors.textMuted)),
      Text(CurrencyHelper.format(price, salon.currency), style: AppText.body(13.5, w: FontWeight.w800)),
      if (shown.isEmpty)
        Text('—', style: AppText.muted(12.5))
      else
        Row(children: [
          SizedBox(
            width: 28.0 + 18.0 * (shown.length - 1),
            height: 28,
            child: Stack(children: [
              for (var i = 0; i < shown.length; i++)
                PositionedDirectional(
                  start: 18.0 * i,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white),
                    child: MemberAvatar(
                      name: shown[i],
                      photoUrl: teamByName[shown[i]]?.photoUrl,
                      radius: 12,
                      fontSize: 9.5,
                    ),
                  ),
                ),
            ]),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              assignedMembers.join(', '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.muted(12.5),
            ),
          ),
        ]),
    ];
  }

  Widget _deskGrid(List<Widget> children) => ResponsiveGrid(tabletColumns: 3, gap: 16, children: children);

  Widget _deskPacks(AppLocalizations? l, SalonModel salon) {
    if (_packs.isEmpty) {
      return _deskEmpty(Icons.layers_outlined, l?.tr('packs_empty') ?? 'Aucun pack');
    }
    return _deskGrid([for (var i = 0; i < _packs.length; i++) _packCard(i, l, salon)]);
  }

  Widget _deskPriority(AppLocalizations? l, SalonModel salon) {
    if (_services.isEmpty) {
      return _deskEmpty(Icons.content_cut, l?.tr('services_empty') ?? 'Aucun service');
    }
    final cards = _priorityCards(salon);
    if (cards.isEmpty) {
      return _deskEmpty(Icons.groups_outlined, l?.tr('team_no_services') ?? 'Aucun service avec membres assignés');
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
        l?.tr('team_priority_hint') ?? 'Classez les employés par ordre de priorité pour l\'auto-assignation.',
        style: AppText.muted(13),
      ),
      const SizedBox(height: 12),
      _deskGrid(cards),
    ]);
  }

  // ── Services tab ──────────────────────────────────────────────

  Widget _buildServicesList(AppLocalizations? l, SalonModel salon) {
    if (_services.isEmpty) {
      return _empty(Icons.content_cut, l?.tr('services_empty') ?? 'Aucun service');
    }

    // Categories
    final categories = _services
        .where((s) => s['visibleTo'] == null)
        .map((s) => s['category'] as String? ?? '')
        .where((c) => c.isNotEmpty)
        .toSet()
        .toList();
    final hasPersonalized = _services.any((s) => s['visibleTo'] != null);

    // Filtered list
    final filtered = _services.where((s) {
      final isPersonalized = s['visibleTo'] != null;
      if (_showPersonalized) return isPersonalized;
      if (isPersonalized) return false;
      if (_categoryFilter != null && s['category'] != _categoryFilter) return false;
      return true;
    }).toList();

    final team = ref.watch(ownerTeamProvider).valueOrNull ?? const <TeamMemberModel>[];
    final teamByName = {for (final m in team) m.name: m};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Filter row
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(AppSpace.screen, 8, AppSpace.screen, 0),
          child: Row(children: [
            _filterChip(l?.tr('common_all') ?? 'Tous', _categoryFilter == null && !_showPersonalized, () => setState(() { _categoryFilter = null; _showPersonalized = false; })),
            ...categories.map((c) => _filterChip(c, _categoryFilter == c, () => setState(() { _categoryFilter = c; _showPersonalized = false; }))),
            if (hasPersonalized)
              _filterChip(l?.tr('services_personalized') ?? 'Personnalisé', _showPersonalized, () => setState(() { _showPersonalized = true; _categoryFilter = null; })),
          ]),
        ),
        // List
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) => ListView(
              padding: const EdgeInsets.fromLTRB(AppSpace.screen, 4, AppSpace.screen, 32),
              children: [
                ResponsiveGrid(
                  tabletColumns: _tabletCols(constraints.maxWidth),
                  gap: 12,
                  children: [
                    for (final svc in filtered)
                      _serviceCard(
                        svc,
                        realIndex: _services.indexOf(svc),
                        salon: salon,
                        l: l,
                        teamByName: teamByName,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _serviceCard(
    Map<String, dynamic> svc, {
    required int realIndex,
    required SalonModel salon,
    required AppLocalizations? l,
    required Map<String, TeamMemberModel> teamByName,
  }) {
    final name = svc['name'] ?? 'Service';
    final category = svc['category'] ?? '';
    final duration = svc['duration'] ?? 30;
    final price = (svc['price'] as num?)?.toDouble() ?? 0;
    final isComplex = svc['isComplex'] == true;
    final assignedMembers = List<String>.from(svc['assignedMembers'] ?? []);
    final shown = assignedMembers.take(4).toList();

    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('$name', style: AppText.body(15.5, w: FontWeight.w700)),
                        if (isComplex)
                          Pill(l?.tr('services_options_badge') ?? 'Options',
                              bg: AppColors.blueBg, fg: AppColors.blueFg, height: 22),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [if ('$category'.isNotEmpty) '$category', '$duration min'].join(' · '),
                      style: AppText.muted(12.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(CurrencyHelper.format(price, salon.currency), style: AppText.display(18)),
            ],
          ),
          const Divider(height: 22, color: AppColors.divider),
          Row(
            children: [
              if (shown.isNotEmpty) ...[
                SizedBox(
                  width: 30.0 + 22.0 * (shown.length - 1),
                  height: 30,
                  child: Stack(children: [
                    for (var i = 0; i < shown.length; i++)
                      Positioned(
                        left: 22.0 * i,
                        child: Container(
                          padding: const EdgeInsets.all(2),
                          decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white),
                          child: MemberAvatar(
                            name: shown[i],
                            photoUrl: teamByName[shown[i]]?.photoUrl,
                            radius: 13,
                            fontSize: 10,
                          ),
                        ),
                      ),
                  ]),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    assignedMembers.join(', '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.muted(12),
                  ),
                ),
              ] else
                const Spacer(),
              const SizedBox(width: 8),
              RoundIconButton(
                icon: Icons.edit_outlined,
                bg: AppColors.beige,
                size: 40,
                onTap: () => _showServiceDialog(realIndex, salon),
              ),
              const SizedBox(width: 6),
              RoundIconButton(
                icon: Icons.delete_outline,
                bg: AppColors.redBg,
                fg: AppColors.redFg,
                size: 40,
                onTap: () => _deleteService(realIndex, l, salon),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _filterChip(String label, bool selected, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 8, bottom: 8),
      child: AppChip(label, active: selected, onTap: onTap),
    );
  }

  void _showServiceDialog(int? index, SalonModel? salon) {
    if (salon == null) return;
    final teamMembers = ref.read(ownerTeamProvider).valueOrNull ?? [];
    final serviceMemberMap = _buildServiceMemberMap(teamMembers);

    final isNew = index == null;
    final existing = isNew ? null : _services[index];

    Set<String> currentAssigned = {};
    if (existing != null) {
      final fromData = existing['assignedMembers'];
      if (fromData != null) {
        currentAssigned = Set<String>.from(fromData);
      } else {
        currentAssigned = serviceMemberMap[existing['name']] ?? {};
      }
    }

    // Full screen on phone, centered dialog (max 600 px) on tablet.
    ServiceFormDialog.open(
      context,
      ServiceFormDialog(
        existing: existing,
        assignedMembers: currentAssigned,
        teamMembers: teamMembers,
        salonId: salon.id,
        salonType: salon.salonType,
        isPremium: salon.isPremium,
        galleryStorageUsed: salon.galleryStorageUsed,
        currency: salon.currency,
        onSave: (entry) {
          setState(() {
            if (isNew) {
              _services.add(entry);
            } else {
              _services[index] = entry;
            }
          });
          _save(salon);
        },
      ),
    );
  }

  /// Generic confirm dialog used before any destructive item removal
  /// (service or pack). Returns true when the user explicitly accepts.
  Future<bool> _confirmDelete(
    AppLocalizations? l, {
    required String title,
    required String message,
  }) {
    return showConfirm(
      context,
      icon: Icons.delete_outline,
      title: title,
      text: message,
      confirm: l?.tr('common_delete') ?? 'Supprimer',
      cancel: l?.tr('common_cancel') ?? 'Annuler',
    );
  }

  Future<void> _deleteService(int index, AppLocalizations? l, [SalonModel? salon]) async {
    final serviceName = _services[index]['name'] as String? ?? '';
    final packUsingService = _packs.where((pack) {
      final packServices = List<String>.from(pack['services'] ?? []);
      return packServices.contains(serviceName);
    }).toList();

    if (packUsingService.isNotEmpty) {
      final packName = packUsingService.first['name'] ?? 'Pack';
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const IconTile(Icons.layers_outlined, bg: AppColors.amberBg, fg: AppColors.amberFg, size: 52, radius: 26),
          title: Text(l?.tr('common_error_short') ?? 'Erreur', textAlign: TextAlign.center),
          content: Text(
            (l?.tr('salon_service_delete_pack_error') ?? 'Ce service fait partie du pack "{pack}". Supprimez d\'abord le pack.')
                .replaceAll('{pack}', packName),
            textAlign: TextAlign.center,
            style: AppText.body(14, h: 1.5),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l?.tr('common_ok') ?? 'OK')),
          ],
        ),
      );
      return;
    }

    final confirmed = await _confirmDelete(
      l,
      title: l?.tr('salon_service_delete_title') ?? 'Supprimer ce service ?',
      message: (l?.tr('salon_service_delete_message') ??
              'Vous êtes sur le point de supprimer « {name} ». Cette action est définitive.')
          .replaceAll('{name}', serviceName),
    );
    if (!confirmed) return;
    if (!mounted) return;

    // Clean up gallery files from Storage
    final service = _services[index];
    if (service['isComplex'] == true && service['options'] != null) {
      for (final step in (service['options'] as List)) {
        for (final choice in (step['choices'] as List? ?? [])) {
          if (choice['isGallery'] == true && choice['galleryItems'] != null) {
            for (final item in (choice['galleryItems'] as List)) {
              final url = item['url'] as String?;
              final thumbUrl = item['thumbnailUrl'] as String?;
              if (url != null && url.isNotEmpty) {
                try { FirebaseStorage.instance.refFromURL(url).delete(); } catch (_) {}
              }
              if (thumbUrl != null && thumbUrl.isNotEmpty) {
                try { FirebaseStorage.instance.refFromURL(thumbUrl).delete(); } catch (_) {}
              }
            }
          }
        }
      }
    }
    setState(() => _services.removeAt(index));
    if (salon != null) _save(salon);
  }

  // ── Packs tab ─────────────────────────────────────────────────

  Widget _buildPacksList(AppLocalizations? l, SalonModel salon) {
    if (_packs.isEmpty) {
      return _empty(Icons.layers_outlined, l?.tr('packs_empty') ?? 'Aucun pack');
    }

    return LayoutBuilder(
      builder: (context, constraints) => ListView(
        padding: const EdgeInsets.fromLTRB(AppSpace.screen, 12, AppSpace.screen, 32),
        children: [
          ResponsiveGrid(
            tabletColumns: _tabletCols(constraints.maxWidth, max: 2),
            gap: 12,
            children: [
              for (var i = 0; i < _packs.length; i++) _packCard(i, l, salon),
            ],
          ),
        ],
      ),
    );
  }

  Widget _packCard(int i, AppLocalizations? l, SalonModel salon) {
    final pack = _packs[i];
    final name = pack['name'] ?? 'Pack';
    final packServices = List<String>.from(pack['services'] ?? []);
    final price = (pack['price'] as num?)?.toDouble() ?? 0;
    final originalPrice = (pack['originalPrice'] as num?)?.toDouble() ?? 0;
    final discount = originalPrice > 0 ? ((1 - price / originalPrice) * 100).round() : 0;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            const IconTile(Icons.layers_outlined, bg: AppColors.goldBg, fg: AppColors.goldFg, size: 40, radius: 13),
            const SizedBox(width: 10),
            Expanded(child: Text('$name', style: AppText.body(16, w: FontWeight.w700))),
            if (discount > 0) Pill('-$discount %', bg: AppColors.greenLight, fg: AppColors.greenOk),
          ]),
          if (packServices.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 6, runSpacing: 6, children: [for (final s in packServices) Pill(s, height: 26)]),
          ],
          const Divider(height: 24, color: AppColors.divider),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: 8,
                  children: [
                    Text(CurrencyHelper.format(price, salon.currency), style: AppText.display(22)),
                    if (discount > 0)
                      Text(
                        CurrencyHelper.format(originalPrice, salon.currency),
                        style: AppText.body(14, w: FontWeight.w600, c: AppColors.textDisabled)
                            .copyWith(decoration: TextDecoration.lineThrough),
                      ),
                  ],
                ),
              ),
              RoundIconButton(
                icon: Icons.edit_outlined,
                bg: AppColors.beige,
                size: 40,
                onTap: () => _showPackDialog(i, salon),
              ),
              const SizedBox(width: 6),
              RoundIconButton(
                icon: Icons.delete_outline,
                bg: AppColors.redBg,
                fg: AppColors.redFg,
                size: 40,
                onTap: () async {
                  final confirmed = await _confirmDelete(
                    l,
                    title: l?.tr('salon_pack_delete_title') ?? 'Supprimer ce pack ?',
                    message: (l?.tr('salon_pack_delete_message') ??
                            'Vous êtes sur le point de supprimer « {name} ». Cette action est définitive.')
                        .replaceAll('{name}', '$name'),
                  );
                  if (!confirmed || !mounted) return;
                  setState(() => _packs.removeAt(i));
                  _save(salon);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Priority tab ───────────────────────────────────────────────

  Widget _buildPriorityTab(AppLocalizations? l, SalonModel salon) {
    if (_services.isEmpty) {
      return _empty(Icons.content_cut, l?.tr('services_empty') ?? 'Aucun service');
    }

    final serviceWidgets = _priorityCards(salon);

    if (serviceWidgets.isEmpty) {
      return _empty(Icons.groups_outlined, l?.tr('team_no_services') ?? 'Aucun service avec membres assignés');
    }

    return LayoutBuilder(
      builder: (context, constraints) => ListView(
        padding: const EdgeInsets.fromLTRB(AppSpace.screen, 12, AppSpace.screen, 32),
        children: [
          Text(
            l?.tr('team_priority_hint') ?? 'Classez les employés par ordre de priorité pour l\'auto-assignation.',
            style: AppText.muted(13),
          ),
          const SizedBox(height: 12),
          ResponsiveGrid(
            tabletColumns: _tabletCols(constraints.maxWidth, max: 2),
            gap: 12,
            children: serviceWidgets,
          ),
        ],
      ),
    );
  }

  /// One priority card per service that has active assigned members.
  List<Widget> _priorityCards(SalonModel salon) {
    final teamMembers = ref.watch(ownerTeamProvider).valueOrNull ?? [];
    final serviceWidgets = <Widget>[];
    for (final svc in _services) {
      final svcName = (svc['name'] ?? svc['title'] ?? '') as String;
      final duration = svc['duration'] ?? 30;
      final category = svc['category'] ?? '';

      final assignedMembers = teamMembers
          .where((m) => m.isActive && m.assignedServiceNames.contains(svcName))
          .toList();

      if (assignedMembers.isEmpty) continue;

      final priorityList = List<String>.from(svc['memberPriority'] ?? []);
      final sortedMembers = List<TeamMemberModel>.from(assignedMembers);
      sortedMembers.sort((a, b) {
        final ai = priorityList.indexOf(a.id);
        final bi = priorityList.indexOf(b.id);
        if (ai >= 0 && bi >= 0) return ai.compareTo(bi);
        if (ai >= 0) return -1;
        if (bi >= 0) return 1;
        return 0;
      });

      serviceWidgets.add(AppCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(svcName, style: AppText.body(15, w: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(
                        [if ('$category'.isNotEmpty) '$category', '$duration min'].join(' · '),
                        style: AppText.muted(12.5),
                      ),
                    ],
                  ),
                ),
                CountBadge(sortedMembers.length, bg: AppColors.greenLight, fg: AppColors.greenOk),
              ],
            ),
            const SizedBox(height: 10),
            ...sortedMembers.asMap().entries.map((entry) {
              final idx = entry.key;
              final member = entry.value;
              final isFirst = idx == 0;
              final isLast = idx == sortedMembers.length - 1;

              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                height: 52,
                padding: const EdgeInsets.only(left: 12, right: 4),
                decoration: BoxDecoration(
                  color: isFirst ? AppColors.greenSoft : AppColors.cream,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 22,
                      child: Text('${idx + 1}',
                          style: AppText.body(13, w: FontWeight.w800, c: isFirst ? AppColors.green : AppColors.textMuted)),
                    ),
                    MemberAvatar(name: member.name, photoUrl: member.photoUrl, radius: 15, fontSize: 11),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        member.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.body(14, w: isFirst ? FontWeight.w700 : FontWeight.w600),
                      ),
                    ),
                    _arrowButton(
                      Icons.keyboard_arrow_up_rounded,
                      isFirst ? null : () => _movePriority(svcName, sortedMembers, idx, -1, salon),
                    ),
                    _arrowButton(
                      Icons.keyboard_arrow_down_rounded,
                      isLast ? null : () => _movePriority(svcName, sortedMembers, idx, 1, salon),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ));
    }
    return serviceWidgets;
  }

  Widget _arrowButton(IconData icon, VoidCallback? onTap) {
    return SizedBox(
      width: 40,
      height: 44,
      child: onTap == null
          ? null
          : InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onTap,
              child: Icon(icon, size: 22, color: AppColors.greenDeep),
            ),
    );
  }

  void _movePriority(String serviceName, List<TeamMemberModel> currentOrder, int fromIdx, int direction, SalonModel salon) {
    final toIdx = fromIdx + direction;
    if (toIdx < 0 || toIdx >= currentOrder.length) return;

    final temp = currentOrder[fromIdx];
    currentOrder[fromIdx] = currentOrder[toIdx];
    currentOrder[toIdx] = temp;

    final newPriority = currentOrder.map((m) => m.id).toList();

    for (final svc in _services) {
      final name = (svc['name'] ?? svc['title'] ?? '') as String;
      if (name == serviceName) {
        svc['memberPriority'] = newPriority;
        break;
      }
    }

    setState(() {});

    // Save silently — transactional write of memberPriority onto a fresh
    // read of the services array (never rewrites it from the local copy).
    DatabaseService().updateServicePriorities(salon.id, {serviceName: newPriority});
  }

  void _showPackDialog(int? index, SalonModel? salon) {
    if (salon == null) return;
    final isNew = index == null;
    final existing = isNew ? null : _packs[index];

    showDialog(
      context: context,
      builder: (_) => _PackFormDialog(
        existing: existing,
        availableServices: _services,
        currency: salon.currency,
        onSave: (entry) {
          setState(() {
            if (isNew) {
              _packs.add(entry);
            } else {
              _packs[index] = entry;
            }
          });
          _save(salon);
        },
      ),
    );
  }
}

// ── Pack Form Dialog ────────────────────────────────────────────────────────────

class _PackFormDialog extends StatefulWidget {
  const _PackFormDialog({
    this.existing,
    required this.availableServices,
    required this.onSave,
    required this.currency,
  });
  final Map<String, dynamic>? existing;
  final List<Map<String, dynamic>> availableServices;
  final void Function(Map<String, dynamic>) onSave;
  final String currency;

  @override
  State<_PackFormDialog> createState() => _PackFormDialogState();
}

class _PackFormDialogState extends State<_PackFormDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _priceCtrl;
  late final TextEditingController _descCtrl;
  late Set<String> _selectedServices;
  String? _serviceCategoryFilter; // null = all categories

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?['name'] ?? '');
    _priceCtrl = TextEditingController(
      text: e != null && (e['price'] as num?) != null ? formatDecimal(e['price'] as num) : '',
    );
    _descCtrl = TextEditingController(text: e?['description'] ?? '');
    _selectedServices = Set<String>.from(e?['services'] ?? []);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _priceCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  double get _originalPrice {
    return _selectedServices.fold(0.0, (sum, sName) {
      final svc = widget.availableServices.firstWhere(
        (s) => (s['name'] ?? s['title']) == sName,
        orElse: () => <String, dynamic>{},
      );
      return sum + ((svc['price'] as num?)?.toDouble() ?? 0);
    });
  }

  void _submit() {
    final l = AppLocalizations.of(context);
    if (_nameCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l?.tr('pack_name_required') ?? 'Le nom du pack est requis')),
      );
      return;
    }
    if (_selectedServices.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l?.tr('pack_services_required') ?? 'Sélectionnez au moins un service')),
      );
      return;
    }

    final entry = <String, dynamic>{
      'name': _nameCtrl.text.trim(),
      'description': _descCtrl.text.trim(),
      'services': _selectedServices.toList(),
      'price': parseDecimal(_priceCtrl.text) ?? 0.0,
      'originalPrice': _originalPrice,
    };
    Navigator.pop(context);
    widget.onSave(entry);
  }

  Widget _categoryChip(String label, bool selected, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: AppChip(label, active: selected, onTap: onTap),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final isEdit = widget.existing != null;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85, maxWidth: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 20, 18, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      isEdit ? (l?.tr('pack_edit') ?? 'Modifier le pack') : (l?.tr('pack_new') ?? 'Nouveau pack'),
                      style: AppText.title(23),
                    ),
                  ),
                  RoundIconButton(icon: Icons.close_rounded, bg: AppColors.beige, size: 40, onTap: () => Navigator.pop(context)),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 4, 22, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppField(
                      label: _stripStar(l?.tr('pack_name') ?? 'Nom du pack *'),
                      required: true,
                      controller: _nameCtrl,
                      hint: 'ex. Pack Mariée',
                    ),
                    const SizedBox(height: 16),
                    FieldLabel(_stripStar(l?.tr('pack_select_services') ?? 'Services inclus *'), required: true),
                    Builder(builder: (context) {
                      final categories = widget.availableServices
                          .map((s) => (s['category'] as String? ?? '').trim())
                          .where((c) => c.isNotEmpty)
                          .toSet()
                          .toList()
                        ..sort();
                      final visibleServices =
                          widget.availableServices.where((s) {
                        if (_serviceCategoryFilter == null) return true;
                        return (s['category'] as String? ?? '').trim() ==
                            _serviceCategoryFilter;
                      }).toList();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (categories.length > 1) ...[
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(children: [
                                _categoryChip(
                                  l?.tr('common_all') ?? 'Tous',
                                  _serviceCategoryFilter == null,
                                  () => setState(
                                      () => _serviceCategoryFilter = null),
                                ),
                                ...categories.map((c) => _categoryChip(
                                      c,
                                      _serviceCategoryFilter == c,
                                      () => setState(
                                          () => _serviceCategoryFilter = c),
                                    )),
                              ]),
                            ),
                            const SizedBox(height: 10),
                          ],
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: visibleServices.map((svc) {
                              final name =
                                  (svc['name'] ?? svc['title'] ?? '') as String;
                              final isSelected =
                                  _selectedServices.contains(name);
                              return _SelectChip(
                                label: name,
                                selected: isSelected,
                                onTap: () => setState(() {
                                  if (isSelected) {
                                    _selectedServices.remove(name);
                                  } else {
                                    _selectedServices.add(name);
                                  }
                                }),
                              );
                            }).toList(),
                          ),
                        ],
                      );
                    }),
                    if (_selectedServices.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        '${l?.tr('pack_original_price') ?? 'Prix original'} : ${CurrencyHelper.format(_originalPrice, widget.currency)}',
                        style: AppText.muted(12.5),
                      ),
                    ],
                    const SizedBox(height: 16),
                    AppField(
                      label: _stripStar(l?.tr('pack_price') ?? 'Prix du pack (${CurrencyHelper.symbol(widget.currency)}) *'),
                      required: true,
                      controller: _priceCtrl,
                      hint: '0',
                      keyboard: const TextInputType.numberWithOptions(decimal: true),
                      suffix: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(CurrencyHelper.symbol(widget.currency), style: AppText.body(14, w: FontWeight.w700, c: AppColors.textMuted)),
                      ),
                    ),
                    const SizedBox(height: 16),
                    AppField(
                      label: l?.tr('pack_description') ?? 'Description (optionnel)',
                      controller: _descCtrl,
                      hint: 'Description...',
                      maxLines: 2,
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 20),
              child: Row(
                children: [
                  Expanded(
                    child: SoftButton(l?.tr('common_cancel') ?? 'Annuler', height: 50, onTap: () => Navigator.pop(context)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: PrimaryButton(
                      isEdit ? (l?.tr('common_save') ?? 'Enregistrer') : (l?.tr('common_add') ?? 'Ajouter'),
                      height: 50,
                      onTap: _submit,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Selectable chip with a check mark (pack services selection).
class _SelectChip extends StatelessWidget {
  const _SelectChip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: selected ? AppColors.greenLight : Colors.white,
        shape: StadiumBorder(side: BorderSide(color: selected ? AppColors.green : AppColors.border)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (selected) ...[
                const Icon(Icons.check_rounded, size: 16, color: AppColors.greenOk),
                const SizedBox(width: 6),
              ],
              Text(label, style: AppText.body(13, w: FontWeight.w700, c: selected ? AppColors.greenOk : AppColors.greenDeep)),
            ]),
          ),
        ),
      );
}
