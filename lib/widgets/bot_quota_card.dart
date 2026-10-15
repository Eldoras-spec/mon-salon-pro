import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:io' show Platform;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import 'ds/ui.dart';

const String _kBotBillingUrl = 'https://monsalon.web.app/bot-billing.html';

/// Live read of the salon's `botMessageQuota` map; renders a usage bar +
/// sub badge. On desktop only, also exposes a button to manage the bot
/// subscription via the external Stripe-backed billing page. Mobile hides
/// this button entirely to comply with App Store Guideline 3.1.1 / Google
/// Play payments policy (no in-app steering toward external payment for
/// digital services).
///
/// Reused by:
/// - `owner_subscription_screen.dart` (Mon abonnement) — standalone card
/// - `owner_bot_settings_screen.dart` (Assistante Zayna) — `embedded: true`,
///   rendered inside the Zayna header card ("Messages ce mois").
///
/// Bypasses `SalonModel` because the quota fields are billing-only
/// (managed by Stripe webhook + monthly reset CF) and don't belong in the
/// canonical model used across all screens.
class BotQuotaCard extends StatelessWidget {
  final String salonId;

  /// When true, renders the content without its own card container
  /// (compact "Messages ce mois  used / allocated" header) so it can sit
  /// inside another card.
  final bool embedded;
  const BotQuotaCard({super.key, required this.salonId, this.embedded = false});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('salons')
          .doc(salonId)
          .snapshots(),
      builder: (context, snap) {
        if (!snap.hasData || snap.data == null || !snap.data!.exists) {
          return SizedBox(
            height: embedded ? 40 : 80,
            child: const Center(
                child: CircularProgressIndicator(color: AppColors.green)),
          );
        }
        final data = snap.data!.data()!;
        final rawQuota = data['botMessageQuota'];
        final q = rawQuota is Map
            ? Map<String, dynamic>.from(rawQuota)
            : <String, dynamic>{};
        final allocated = (q['monthlyAllocated'] as num?)?.toInt() ?? 1000;
        final used = (q['monthlyUsed'] as num?)?.toInt() ?? 0;
        final oneShot = (q['oneShotRemaining'] as num?)?.toInt() ?? 0;
        final pct =
            allocated > 0 ? (used / allocated).clamp(0.0, 1.0) : 0.0;
        final rawSub = q['bonusSubscription'];
        final Map<String, dynamic>? sub = rawSub is Map
            ? Map<String, dynamic>.from(rawSub)
            : null;
        final subTier = (sub?['tier'] as num?)?.toInt();
        final cancelAtEnd = sub?['cancelAtPeriodEnd'] == true;

        Color barColor = AppColors.green;
        if (pct >= 0.9) {
          barColor = AppColors.redFg;
        } else if (pct >= 0.7) {
          barColor = AppColors.orangeFg;
        }
        final unit = l?.tr('bot_quota_msg_unit') ?? 'msg';

        final header = embedded
            ? Row(
                children: [
                  Expanded(
                    child: Text(
                      l?.tr('zayna_messages_this_month') ??
                          'Messages ce mois',
                      style: AppText.body(12.5,
                          w: FontWeight.w700, c: AppColors.textMuted),
                    ),
                  ),
                  Text(
                    '$used / $allocated',
                    style: AppText.body(12.5,
                        w: FontWeight.w700,
                        c: pct >= 0.7 ? barColor : AppColors.greenDeep),
                  ),
                ],
              )
            : Row(
                children: [
                  IconTile(Icons.bolt_rounded,
                      bg: barColor.withValues(alpha: 0.12),
                      fg: barColor,
                      size: 36),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        style: AppText.display(22),
                        children: [
                          TextSpan(text: '$used '),
                          TextSpan(
                            text: '/ $allocated $unit',
                            style: AppText.body(13,
                                w: FontWeight.w600, c: AppColors.textMuted),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );

        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            header,
            SizedBox(height: embedded ? 6 : 12),
            ProgressBar(pct, color: barColor),
            const SizedBox(height: 10),
            Row(
              children: [
                const Icon(Icons.inventory_2_outlined,
                    size: 14, color: AppColors.textMuted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    (l?.tr('bot_quota_oneshot_left') ??
                            'Envois ponctuels restants : {n}')
                        .replaceAll('{n}', '$oneShot'),
                    style: AppText.muted(12),
                  ),
                ),
              ],
            ),
            if (subTier != null) ...[
              const SizedBox(height: 12),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: cancelAtEnd ? AppColors.amberBg : AppColors.greenSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(Icons.subscriptions_rounded,
                        size: 16,
                        color: cancelAtEnd
                            ? AppColors.amberFg
                            : AppColors.greenOk),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        cancelAtEnd
                            ? (l?.tr('bot_quota_bonus_ending') ??
                                    'Bonus +{n} msg/mois — annulation programmée')
                                .replaceAll('{n}', '$subTier')
                            : (l?.tr('bot_quota_bonus_active') ??
                                    'Abonnement bonus actif : +{n} msg/mois')
                                .replaceAll('{n}', '$subTier'),
                        style: AppText.body(12.5,
                            w: FontWeight.w700,
                            c: cancelAtEnd
                                ? AppColors.amberFg
                                : AppColors.greenOk),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            // Desktop only: Apple AND Google Play forbid linking to an
            // external payment page for a digital service inside the app.
            if (kIsWeb || Platform.isWindows || Platform.isMacOS || Platform.isLinux) ...[
              const SizedBox(height: 14),
              PrimaryButton(
                l?.tr('bot_quota_manage') ?? 'Gérer mon abonnement bot',
                icon: Icons.open_in_new_rounded,
                height: 48,
                onTap: () => _openBilling(context),
              ),
            ],
          ],
        );

        if (embedded) return content;
        return AppCard(child: content);
      },
    );
  }

  Future<void> _openBilling(BuildContext context) =>
      openBotBillingPage(context);
}

/// Opens the external Stripe-backed bot billing page. Desktop only — callers
/// must hide the entry point on mobile (App Store 3.1.1 / Play payments).
/// Shared with the Zayna screen's usage card.
Future<void> openBotBillingPage(BuildContext context) async {
  final uri = Uri.parse(_kBotBillingUrl);
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(AppLocalizations.of(context)?.tr('bot_quota_billing_error') ??
              "Impossible d'ouvrir la page de facturation.")),
    );
  }
}
