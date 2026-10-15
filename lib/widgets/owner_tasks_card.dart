import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/auth_providers.dart';
import '../providers/owner_providers.dart';
import '../providers/owner_tasks_provider.dart';
import '../screens/conversations_screen.dart';
import '../screens/owner_boutique_screen.dart';
import '../screens/owner_inventory_screen.dart';
import '../screens/owner_no_show_risks_screen.dart';
import '../screens/owner_promotions_screen.dart';
import '../services/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import 'ds/ui.dart';

class OwnerTasksCard extends ConsumerStatefulWidget {
  const OwnerTasksCard({super.key, this.framed = false});

  /// Web dashboard: header and rows inside one card.
  final bool framed;

  @override
  ConsumerState<OwnerTasksCard> createState() => _OwnerTasksCardState();
}

class _OwnerTasksCardState extends ConsumerState<OwnerTasksCard> {
  bool _collapsed = false;
  static const _prefsKey = 'ownerTasksCollapsed';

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
    final tasks = ref.watch(ownerTasksProvider);
    if (tasks.isEmpty) return const SizedBox.shrink();

    final l = AppLocalizations.of(context);

    if (widget.framed) {
      return AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
            onTap: _toggleCollapsed,
            borderRadius: BorderRadius.circular(10),
            child: SectionLabel(
              l?.tr('owner_tasks_title') ?? 'Tâches à faire',
              count: tasks.length,
              trailing: Icon(
                _collapsed ? Icons.keyboard_arrow_down_rounded : Icons.keyboard_arrow_up_rounded,
                color: AppColors.textMuted,
                size: 22,
              ),
            ),
          ),
          if (!_collapsed)
            for (var i = 0; i < tasks.length; i++) ...[
              if (i > 0) const Divider(height: 1, color: AppColors.divider),
              _TaskTile(task: tasks[i]),
            ],
        ]),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header (tap to collapse/expand)
        InkWell(
          onTap: _toggleCollapsed,
          borderRadius: BorderRadius.circular(10),
          child: SectionLabel(
            l?.tr('owner_tasks_title') ?? 'Tâches à faire',
            count: tasks.length,
            trailing: Icon(
              _collapsed
                  ? Icons.keyboard_arrow_down_rounded
                  : Icons.keyboard_arrow_up_rounded,
              color: AppColors.textMuted,
              size: 22,
            ),
          ),
        ),
        if (!_collapsed) ...[
          const SizedBox(height: 8),
          // Tasks list
          DividedList(
            children: [for (final task in tasks) _TaskTile(task: task)],
          ),
        ],
      ],
    );
  }
}

class _TaskTile extends ConsumerWidget {
  const _TaskTile({required this.task});
  final OwnerTask task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final meta = _taskMeta(task.type, task.count, l);

    return ListRow(
      leading: IconTile(meta.icon, bg: meta.bg, fg: meta.fg, size: 36),
      title: meta.title,
      subtitle: meta.subtitle,
      chevron: true,
      minHeight: 56,
      onTap: () => _navigate(context, ref, task.type),
    );
  }

  void _navigate(BuildContext context, WidgetRef ref, OwnerTaskType type) {
    final salon = ref.read(ownerSalonProvider).valueOrNull;
    final uid = ref.read(authStateProvider).valueOrNull?.uid ?? '';
    if (salon == null) return;

    switch (type) {
      case OwnerTaskType.messages:
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ConversationsScreen(
              currentUserId: uid,
              isClient: false,
              salonId: salon.id,
            ),
          ),
        );
        break;
      case OwnerTaskType.pendingOrders:
      case OwnerTaskType.ordersToDeliver:
        Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => const OwnerBoutiqueScreen(initialTab: OwnerBoutiqueScreen.tabOrders)),
        );
        break;
      case OwnerTaskType.noShowRisk:
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const OwnerNoShowRisksScreen()),
        );
        break;
      case OwnerTaskType.badReviews:
        // No dedicated reply screen yet — just surface guidance.
        _showBadReviewsInfo(context);
        break;
      case OwnerTaskType.pendingRewards:
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const OwnerPromotionsScreen()),
        );
        break;
      case OwnerTaskType.lowStock:
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const OwnerInventoryScreen()),
        );
        break;
    }
  }

  void _showBadReviewsInfo(BuildContext context) {
    final l = AppLocalizations.of(context);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const IconTile(Icons.thumb_down_outlined,
                bg: AppColors.redBg, fg: AppColors.redFg, size: 36, radius: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                l?.tr('owner_tasks_bad_reviews_dialog_title') ?? 'Avis négatifs',
                style: AppText.title(20),
              ),
            ),
          ],
        ),
        content: Text(
          l?.tr('owner_tasks_bad_reviews_dialog_body') ??
              'Contactez directement les clients non satisfaits pour comprendre le souci et trouver une solution. Cela peut transformer un avis négatif en client fidèle.',
          style: AppText.body(14, c: AppColors.textMuted, h: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l?.tr('common_ok') ?? 'OK'),
          ),
        ],
      ),
    );
  }

  _TaskMeta _taskMeta(
      OwnerTaskType type, int count, AppLocalizations? l) {
    switch (type) {
      case OwnerTaskType.messages:
        return _TaskMeta(
          icon: Icons.chat_bubble_outline_rounded,
          fg: AppColors.greenOk,
          bg: AppColors.greenLight,
          title:
              (l?.tr('owner_tasks_messages_title') ?? '{count} message(s) non lu(s)')
                  .replaceAll('{count}', '$count'),
          subtitle: l?.tr('owner_tasks_messages_sub') ??
              'Messages clients et demandes personnalisées',
        );
      case OwnerTaskType.pendingOrders:
        return _TaskMeta(
          icon: Icons.shopping_bag_outlined,
          fg: AppColors.goldFg,
          bg: AppColors.goldBg,
          title: (l?.tr('owner_tasks_orders_title') ??
                  '{count} commande(s) à confirmer')
              .replaceAll('{count}', '$count'),
          subtitle: l?.tr('owner_tasks_orders_sub') ?? 'Boutique — attente validation',
        );
      case OwnerTaskType.ordersToDeliver:
        return _TaskMeta(
          icon: Icons.local_shipping_outlined,
          fg: AppColors.goldFg,
          bg: AppColors.goldBg,
          title: (l?.tr('owner_tasks_orders_to_deliver_title') ??
                  '{count} commande(s) à livrer')
              .replaceAll('{count}', '$count'),
          subtitle: l?.tr('owner_tasks_orders_to_deliver_sub') ??
              'Boutique — confirmées, en attente d\'expédition',
        );
      case OwnerTaskType.noShowRisk:
        return _TaskMeta(
          icon: Icons.warning_amber_rounded,
          fg: AppColors.redFg,
          bg: AppColors.redBg,
          title: (l?.tr('owner_tasks_noshow_title') ??
                  '{count} RDV à risque d\'annulation')
              .replaceAll('{count}', '$count'),
          subtitle: l?.tr('owner_tasks_noshow_sub') ??
              'Clients au taux d\'annulation élevé — confirmer',
        );
      case OwnerTaskType.badReviews:
        return _TaskMeta(
          icon: Icons.thumb_down_outlined,
          fg: AppColors.redFg,
          bg: AppColors.redBg,
          title: (l?.tr('owner_tasks_bad_reviews_title') ??
                  '{count} avis négatif(s) récent(s)')
              .replaceAll('{count}', '$count'),
          subtitle: l?.tr('owner_tasks_bad_reviews_sub') ??
              'Avis ≤ 2 étoiles des 7 derniers jours',
        );
      case OwnerTaskType.pendingRewards:
        return _TaskMeta(
          icon: Icons.star_outline_rounded,
          fg: AppColors.goldFg,
          bg: AppColors.goldBg,
          title: (l?.tr('owner_tasks_rewards_title') ??
                  '{count} avis Google à valider')
              .replaceAll('{count}', '$count'),
          subtitle: l?.tr('owner_tasks_rewards_sub') ??
              'Clients en attente de leur code promo',
        );
      case OwnerTaskType.lowStock:
        return _TaskMeta(
          icon: Icons.inventory_2_outlined,
          fg: AppColors.goldFg,
          bg: AppColors.goldBg,
          title: (l?.tr('owner_tasks_stock_title') ??
                  '{count} produit(s) en stock faible')
              .replaceAll('{count}', '$count'),
          subtitle:
              l?.tr('owner_tasks_stock_sub') ?? 'Réapprovisionnement conseillé',
        );
    }
  }
}

class _TaskMeta {
  _TaskMeta({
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
