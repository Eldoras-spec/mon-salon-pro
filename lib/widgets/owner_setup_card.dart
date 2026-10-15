import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/owner_providers.dart';
import '../providers/setup_tasks_provider.dart';
import '../screens/owner_boutique_screen.dart';
import '../screens/owner_promotions_screen.dart';
import '../screens/owner_salon_screen.dart';
import '../screens/owner_services_screen.dart';
import '../screens/owner_set_location_screen.dart';
import '../screens/owner_team_screen.dart';
import '../services/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../utils/page_transitions.dart';
import 'ds/ui.dart';

class OwnerSetupCard extends ConsumerStatefulWidget {
  const OwnerSetupCard({super.key, this.columns = 1});

  /// 2 on the web dashboard: tasks laid out in two columns, titles only.
  final int columns;

  @override
  ConsumerState<OwnerSetupCard> createState() => _OwnerSetupCardState();
}

class _OwnerSetupCardState extends ConsumerState<OwnerSetupCard> {
  bool _collapsed = false;
  static const _prefsKey = 'ownerSetupCollapsed';

  @override
  void initState() {
    super.initState();
    _loadCollapsed();
  }

  Future<void> _loadCollapsed() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() => _collapsed = prefs.getBool(_prefsKey) ?? false);
    }
  }

  Future<void> _toggleCollapsed() async {
    setState(() => _collapsed = !_collapsed);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefsKey, _collapsed);
  }

  @override
  Widget build(BuildContext context) {
    final tasks = ref.watch(setupTasksProvider);
    if (tasks.isEmpty) return const SizedBox.shrink();
    final l = AppLocalizations.of(context);

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header (tap to collapse/expand)
          InkWell(
            onTap: _toggleCollapsed,
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: AppSpace.minTouch),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l?.tr('owner_setup_title') ?? 'Configurer votre salon',
                      style: AppText.body(17, w: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 8),
                  CountBadge(tasks.length, bg: AppColors.goldBg, fg: AppColors.goldFg),
                  const SizedBox(width: 6),
                  Icon(
                    _collapsed
                        ? Icons.keyboard_arrow_down_rounded
                        : Icons.keyboard_arrow_up_rounded,
                    color: AppColors.textMuted,
                    size: 22,
                  ),
                ],
              ),
            ),
          ),
          if (!_collapsed) ...[
            const SizedBox(height: 4),
            if (widget.columns <= 1)
              for (final task in tasks) _SetupTile(task: task)
            else
              for (var i = 0; i < tasks.length; i += widget.columns)
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (var j = 0; j < widget.columns; j++) ...[
                    if (j > 0) const SizedBox(width: 24),
                    Expanded(
                      child: i + j < tasks.length
                          ? DecoratedBox(
                              decoration: const BoxDecoration(
                                  border: Border(bottom: BorderSide(color: AppColors.divider))),
                              child: _SetupTile(task: tasks[i + j], compact: true),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ]),
          ],
        ],
      ),
    );
  }
}

class _SetupTile extends ConsumerWidget {
  const _SetupTile({required this.task, this.compact = false});
  final SetupTask task;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final meta = _meta(task.key, l);
    // Location is required (a salon must be findable) → not dismissible.
    final dismissible = task.key != SetupTaskKey.location;

    return ListRow(
      padding: const EdgeInsets.symmetric(vertical: 6),
      leading: IconTile(meta.icon, bg: meta.bg, fg: meta.fg, size: compact ? 32 : 38),
      title: meta.title,
      subtitle: compact ? null : meta.subtitle,
      chevron: !dismissible,
      onTap: () => _navigate(context, ref, task.key),
      trailing: dismissible
          ? TextButton(
              onPressed: () async {
                final salon = ref.read(ownerSalonProvider).valueOrNull;
                if (salon == null) return;
                await dismissSetupTask(salon.id, task.key);
              },
              child: Text(
                l?.tr('owner_setup_dismiss') ?? 'Masquer',
                style: AppText.body(12, w: FontWeight.w700, c: AppColors.textMuted),
              ),
            )
          : null,
    );
  }

  void _navigate(BuildContext context, WidgetRef ref, SetupTaskKey key) {
    switch (key) {
      case SetupTaskKey.location:
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => OwnerSetLocationScreen(
                salon: ref.read(ownerSalonProvider).valueOrNull),
          ),
        );
        break;
      case SetupTaskKey.googleReview:
      case SetupTaskKey.firstPromo:
      case SetupTaskKey.loyalty:
      case SetupTaskKey.smartPromotions:
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const OwnerPromotionsScreen()),
        );
        break;
      case SetupTaskKey.firstProduct:
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const OwnerBoutiqueScreen()),
        );
        break;
      case SetupTaskKey.firstPack:
        Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => const OwnerServicesScreen(initialTab: 1)),
        );
        break;
      case SetupTaskKey.salonImages:
      case SetupTaskKey.beforeAfter:
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const OwnerSalonScreen()),
        );
        break;
      case SetupTaskKey.team:
        Navigator.of(context).pushSlide(const OwnerTeamScreen());
        break;
      case SetupTaskKey.classifyEmployees:
        Navigator.of(context)
            .pushSlide(const OwnerTeamScreen(initialShowByService: true));
        break;
    }
  }

  _TileMeta _meta(SetupTaskKey key, AppLocalizations? l) {
    switch (key) {
      case SetupTaskKey.location:
        return _TileMeta(
          icon: Icons.location_on_outlined,
          fg: AppColors.redFg,
          bg: AppColors.redBg,
          title: l?.tr('owner_setup_location_title') ??
              'Ajoutez la localisation de votre salon',
          subtitle: l?.tr('owner_setup_location_sub') ??
              'Indispensable pour que vos clients vous trouvent',
        );
      case SetupTaskKey.googleReview:
        return _TileMeta(
          icon: Icons.star_outline_rounded,
          fg: AppColors.goldFg,
          bg: AppColors.goldBg,
          title: l?.tr('owner_setup_google_title') ??
              'Activer les récompenses avis Google',
          subtitle: l?.tr('owner_setup_google_sub') ??
              'Obtenez plus d\'avis en offrant une réduction',
        );
      case SetupTaskKey.firstPromo:
        return _TileMeta(
          icon: Icons.local_offer_outlined,
          fg: AppColors.goldFg,
          bg: AppColors.goldBg,
          title:
              l?.tr('owner_setup_promo_title') ?? 'Créer votre première promo',
          subtitle: l?.tr('owner_setup_promo_sub') ??
              'Attirez de nouveaux clients avec une offre',
        );
      case SetupTaskKey.firstProduct:
        return _TileMeta(
          icon: Icons.shopping_bag_outlined,
          fg: AppColors.goldFg,
          bg: AppColors.goldBg,
          title: l?.tr('owner_setup_product_title') ??
              'Ajouter vos premiers produits',
          subtitle:
              l?.tr('owner_setup_product_sub') ?? 'Vendez via votre boutique',
        );
      case SetupTaskKey.firstPack:
        return _TileMeta(
          icon: Icons.inventory_2_outlined,
          fg: AppColors.goldFg,
          bg: AppColors.goldBg,
          title: l?.tr('owner_setup_pack_title') ??
              'Créer votre premier pack',
          subtitle: l?.tr('owner_setup_pack_sub') ??
              'Regroupez des prestations à prix réduit',
        );
      case SetupTaskKey.salonImages:
        return _TileMeta(
          icon: Icons.photo_library_outlined,
          fg: AppColors.goldFg,
          bg: AppColors.goldBg,
          title: l?.tr('owner_setup_images_title') ??
              'Ajouter des photos de votre salon',
          subtitle: l?.tr('owner_setup_images_sub') ??
              'Au moins 3 photos recommandées',
        );
      case SetupTaskKey.team:
        return _TileMeta(
          icon: Icons.groups_outlined,
          fg: AppColors.goldFg,
          bg: AppColors.goldBg,
          title: l?.tr('owner_setup_team_title') ??
              'Ajouter des membres à votre équipe',
          subtitle: l?.tr('owner_setup_team_sub') ??
              'Permettez à vos collaborateurs d\'accéder à l\'app',
        );
      case SetupTaskKey.loyalty:
        return _TileMeta(
          icon: Icons.card_giftcard_rounded,
          fg: AppColors.goldFg,
          bg: AppColors.goldBg,
          title: l?.tr('owner_setup_loyalty_title') ??
              'Activer la fidélité',
          subtitle: l?.tr('owner_setup_loyalty_sub') ??
              'Fidélisez vos clients avec des points',
        );
      case SetupTaskKey.smartPromotions:
        return _TileMeta(
          icon: Icons.auto_awesome_rounded,
          fg: AppColors.goldFg,
          bg: AppColors.goldBg,
          title: l?.tr('owner_setup_smart_title') ??
              'Activer les Réductions intelligentes',
          subtitle: l?.tr('owner_setup_smart_sub') ??
              'L\'IA crée des promos ciblées automatiquement',
        );
      case SetupTaskKey.classifyEmployees:
        return _TileMeta(
          icon: Icons.leaderboard_outlined,
          fg: AppColors.goldFg,
          bg: AppColors.goldBg,
          title: l?.tr('owner_setup_classify_title') ??
              'Classez vos employés par prestation',
          subtitle: l?.tr('owner_setup_classify_sub') ??
              'Définissez l\'ordre de priorité pour l\'attribution auto',
        );
      case SetupTaskKey.beforeAfter:
        return _TileMeta(
          icon: Icons.compare_rounded,
          fg: AppColors.goldFg,
          bg: AppColors.goldBg,
          title: l?.tr('owner_setup_before_after_title') ??
              'Ajoutez des photos Avant/Après',
          subtitle: l?.tr('owner_setup_before_after_sub') ??
              'Mettez en avant vos meilleurs résultats',
        );
    }
  }
}

class _TileMeta {
  _TileMeta({
    required this.icon,
    required this.fg,
    required this.bg,
    required this.title,
    required this.subtitle,
  });
  final IconData icon;
  final Color fg;
  final Color bg;
  final String title;
  final String subtitle;
}
