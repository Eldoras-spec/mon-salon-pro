import 'package:flutter/material.dart';

import '../l10n/sub_ai_strings.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';

/// Badge « Abonnée » sur un RDV pris par une abonnée.
/// `compact: true` pour les blocs de l'agenda, `false` pour les listes et la fiche RDV.
class SubscriberBadge extends StatelessWidget {
  const SubscriberBadge({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) => Container(
        height: compact ? 15 : 24,
        padding: EdgeInsets.symmetric(horizontal: compact ? 5 : 9),
        decoration: BoxDecoration(color: AppColors.greenDark, borderRadius: BorderRadius.circular(AppRadius.pill)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (!compact) ...[const Icon(Icons.autorenew_rounded, size: 13, color: AppColors.greenMint), const SizedBox(width: 4)],
          Text(trS(context, 'sub.badge'), style: AppText.body(compact ? 9 : 11.5, w: FontWeight.w700, c: AppColors.greenMint, h: 1)),
        ]),
      );
}

/// Ligne « Inclus dans l'abonnement », à afficher à la place du prix dans le détail d'un RDV.
class IncludedInSubscriptionRow extends StatelessWidget {
  const IncludedInSubscriptionRow({super.key, required this.planName, this.onTap});
  final String planName;

  /// Ouvre la fiche abonnée.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: AppColors.greenLight,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: AppSpace.minTouch),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(children: [
                const Icon(Icons.autorenew_rounded, size: 18, color: AppColors.greenOk),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(trS(context, 'sub.included'), style: AppText.body(14.5, w: FontWeight.w700, c: AppColors.greenDark)),
                    const SizedBox(height: 2),
                    Text(planName, style: AppText.body(12.5)),
                  ]),
                ),
                if (onTap != null) Icon(Directionality.of(context) == TextDirection.rtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded, size: 18, color: AppColors.greenOk),
              ]),
            ),
          ),
        ),
      );
}
