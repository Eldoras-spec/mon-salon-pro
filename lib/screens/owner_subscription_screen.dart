import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/salon_model.dart';
import '../providers/owner_providers.dart';
import '../services/app_localizations.dart';
import '../services/plan_config.dart';
import '../services/revenue_cat_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../utils/currency_helper.dart';
import '../widgets/bot_quota_card.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import 'owner_subscription_web.dart';
import 'owner_upgrade_screen.dart';

/// "Mon abonnement" — central place for the owner to see current plan,
/// trial countdown, monthly revenue usage, and manage the subscription.
///
/// This screen is read-mostly; the upgrade/downgrade actions route to
/// `OwnerUpgradeScreen` (currently a dev bypass — real billing is wired
/// later via RevenueCat). Payment method management is handled natively
/// by the App Store / Play Store through RevenueCat, no Mon Salon UI needed.
class OwnerSubscriptionScreen extends ConsumerWidget {
  const OwnerSubscriptionScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final salonAsync = ref.watch(ownerSalonProvider);
    // Embedded in the tablet sidebar shell (root route) → no back button.
    final canPop = Navigator.of(context).canPop();
    final titleText = l?.tr('subscription.title') ?? 'Mon abonnement';
    final onBack = canPop ? () => Navigator.maybePop(context) : null;
    // Web dashboard (≥ 1100 px): dashboard header instead of the app title.
    final Widget title = isWideLayout(context)
        ? DeskHeader(titleText, onBack: onBack)
        : ScreenTitle(titleText, onBack: onBack);

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: salonAsync.when(
          data: (salon) {
            if (salon == null) {
              return _Loading(title: title);
            }
            return _Body(salon: salon, title: title);
          },
          loading: () => _Loading(title: title),
          error: (e, _) => Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            child: Column(children: [
              title,
              Expanded(child: Center(child: Text('$e', style: AppText.muted()))),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Loading extends StatelessWidget {
  final Widget title;
  const _Loading({required this.title});

  @override
  Widget build(BuildContext context) => Padding(
        padding: isWideLayout(context)
            ? const EdgeInsets.fromLTRB(28, 20, 28, 0)
            : const EdgeInsets.fromLTRB(20, 12, 20, 0),
        child: Column(children: [
          title,
          const Expanded(
            child: Center(
                child: CircularProgressIndicator(color: AppColors.green)),
          ),
        ]),
      );
}

/// Real monthly price of each paid plan, as the store will charge it
/// (RevenueCat `priceString`, e.g. "9.99 USD"). Empty on the web or when the
/// store can't be reached: the tiles then fall back to [PlanConfig.prices].
/// Same source as [OwnerUpgradeScreen], so both screens show one price.
final _storePricesProvider = FutureProvider.autoDispose<Map<String, String>>((ref) async {
  if (kIsWeb) return const {};
  try {
    final offerings = await Purchases.getOfferings();
    final current = offerings.current ?? offerings.all[RevenueCatService.defaultOfferingId];
    if (current == null) return const {};
    String? price(String packageId) =>
        current.availablePackages.where((p) => p.identifier == packageId).firstOrNull?.storeProduct.priceString;
    final ess = price(RevenueCatService.packageEssentielMonthly);
    final biz = price(RevenueCatService.packageBusinessMonthly);
    return {
      if (ess != null) PlanConfig.planEssentiel: ess,
      if (biz != null) PlanConfig.planBusiness: biz,
    };
  } catch (_) {
    return const {};
  }
});

class _Body extends ConsumerWidget {
  final SalonModel salon;
  final Widget title;
  const _Body({required this.salon, required this.title});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final storePrices = ref.watch(_storePricesProvider).valueOrNull ?? const <String, String>{};
    final tablet = isTablet(context);
    final showTrial = salon.isEssentiel &&
        salon.trialEndsAt != null &&
        salon.trialEndsAt!.isAfter(DateTime.now());

    // ── Plan tiles (current one highlighted, others carry the existing
    //    upgrade / downgrade actions) ─────────────────────────────────
    // Shared with OwnerUpgradeScreen so both screens use the same sentence.
    final essentielDesc = salon.isEssentiel
            ? (l?.tr('plan.essentialDesc') ?? 'Tout le Free + équipe illimitée.')
            : salon.isBusiness
                ? (l?.tr('subscription.downgrade_essentiel_desc') ??
                    'Équipe illimitée, sans assistante IA ni paiements en ligne')
                // No store trial anymore (Apple intro offer removed, Play
                // offer inactive, 2026-12-02): never promise a free month.
                : (l?.tr('subscription.upgrade_essentiel_desc_no_trial') ??
                    "Toute l'app, rendez-vous illimités");
    final businessDesc = salon.isBusiness
            ? (l?.tr('plan.businessDesc') ??
                'Tout l\'Essentiel + outils avancés pro.')
            : (l?.tr('subscription.upgrade_business_desc') ??
                'Vidéos, vérif WhatsApp, chatbot WhatsApp IA');
    final tiles = <Widget>[
      _PlanTile(
        name: l?.tr('plan.free') ?? 'Free',
        desc: salon.isFree
            ? (l?.tr('plan.freeDesc') ??
                'Toutes les fonctionnalités sauf l\'assistante Zayna, jusqu\'à 5 employés.')
            : (l?.tr('subscription.downgrade_free_desc') ??
                'Gratuit, équipe limitée à 5 membres'),
        price: l?.tr('plan.freePrice') ?? 'Gratuit',
        current: salon.isFree,
        vertical: tablet,
        onTap: salon.isFree ? null : () => _confirmCancelToFree(context),
      ),
      _PlanTile(
        name: l?.tr('plan.essential') ?? 'Essentiel',
        desc: essentielDesc,
        price: _priceLabel(context, PlanConfig.planEssentiel, salon.currency, storePrices),
        current: salon.isEssentiel,
        vertical: tablet,
        onTap: salon.isEssentiel
            ? null
            : () => kIsWeb
                ? webChangePlan(context, salon, PlanConfig.planEssentiel)
                : _goToUpgrade(context, PlanConfig.planEssentiel, essentielDesc),
      ),
      // Business is not sold while Zayna is « bientôt disponible »; a salon
      // already on it still sees its own plan.
      if (PlanConfig.zaynaAvailable || salon.isBusiness) _PlanTile(
        name: l?.tr('plan.business') ?? 'Business',
        desc: businessDesc,
        price: _priceLabel(context, PlanConfig.planBusiness, salon.currency, storePrices),
        current: salon.isBusiness,
        vertical: tablet,
        onTap: salon.isBusiness
            ? null
            : () => kIsWeb
                ? webChangePlan(context, salon, PlanConfig.planBusiness)
                : _goToUpgrade(context, PlanConfig.planBusiness, businessDesc),
      ),
    ];

    final content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            title,
            const SizedBox(height: 16),
            _CurrentPlanCard(salon: salon),
            const SizedBox(height: 12),
            if (showTrial) ...[
              _TrialCard(trialEndsAt: salon.trialEndsAt!),
              const SizedBox(height: 12),
            ],
            // Web dashboard: billing portal of a plan bought on the web.
            if (kIsWeb && !salon.isFree) const WebManageRow(),
            _FeaturesCard(salon: salon),
            const SizedBox(height: 16),
            // ── Upgrade / Downgrade actions ────────────────────────
            SectionLabel(
                l?.tr('subscription.change_plan') ?? 'Changer de plan'),
            const SizedBox(height: 4),
            if (tablet)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < tiles.length; i++) ...[
                      if (i > 0) const SizedBox(width: 12),
                      Expanded(child: tiles[i]),
                    ],
                  ],
                ),
              )
            else
              for (final t in tiles)
                Padding(padding: const EdgeInsets.only(bottom: 10), child: t),
            if (tablet) const SizedBox(height: 12),
            // Was only reachable from the upgrade checkout. Store purchases
            // only — a web subscription is tied to the account itself.
            if (!kIsWeb) AppCard(
              padding: EdgeInsets.zero,
              child: ListRow(
                leading: const IconTile(Icons.restore_rounded,
                    bg: AppColors.beige, fg: AppColors.greenDeep, size: 36),
                title: l?.tr('upgrade.restore') ?? 'Restaurer mes achats',
                subtitle: l?.tr('subscription.restore_desc') ??
                    'Abonnement déjà payé sur ce compte Apple / Google',
                chevron: true,
                onTap: () => _restorePurchases(context),
              ),
            ),
            const SizedBox(height: 16),
            // ── Bot Zayna message quota (Business plan only) ──────
            if (salon.isBusiness && PlanConfig.zaynaAvailable) ...[
              SectionLabel(l?.tr('subscription.bot_section_title') ??
                  'Assistante WhatsApp Zayna'),
              const SizedBox(height: 4),
              BotQuotaCard(salonId: salon.id),
              const SizedBox(height: 16),
            ],
          ],
        );

    // Web dashboard: 860 px settings column.
    if (isWideLayout(context)) {
      return DeskPage(maxWidth: 860, child: content);
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      child: MaxWidth(
        width: tablet ? 860 : 720,
        child: content,
      ),
    );
  }

  String _priceLabel(BuildContext context, String plan, String currency, Map<String, String> storePrices) {
    final l = AppLocalizations.of(context);
    final perMonth = l?.tr('plan.perMonth') ?? '/mois';
    // The store price is what will actually be charged; the static grid is
    // only a fallback (web, store unreachable).
    final store = storePrices[plan];
    if (store != null) return '$store$perMonth';
    final price = PlanConfig.priceFor(plan, currency);
    return '${CurrencyHelper.format(price.toDouble(), currency)}$perMonth';
  }

  void _goToUpgrade(BuildContext context, String targetPlan, String description) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => OwnerUpgradeScreen(targetPlan: targetPlan, description: description),
      ),
    );
  }

  Future<void> _confirmCancelToFree(BuildContext context) async {
    final l = AppLocalizations.of(context);
    // Web dashboard: a plan bought on the web is cancelled in its billing
    // portal; a store plan keeps the store instructions below.
    if (kIsWeb && await webCancelToFree(context)) return;
    if (!context.mounted) return;

    // Detect the store where the subscription actually lives (via RevenueCat),
    // so cross-platform owners are pointed to the RIGHT store. A sub bought on
    // the App Store can't be cancelled from Google Play and vice-versa — a
    // subscriber who moved iPhone → Android (or the reverse) would otherwise be
    // sent to the wrong store and never find their subscription. Fall back to
    // the current device platform if the RevenueCat lookup fails.
    bool onGoogle = !kIsWeb && Platform.isAndroid;
    try {
      final info = await Purchases.getCustomerInfo();
      final active = info.entitlements.active.values;
      if (active.any((e) => e.store == Store.appStore)) {
        onGoogle = false;
      } else if (active.any((e) => e.store == Store.playStore)) {
        onGoogle = true;
      }
    } catch (_) {
      // keep the platform-based fallback
    }
    if (!context.mounted) return;

    final bodyKey = onGoogle
        ? 'subscription.cancel_to_free_body_android'
        : 'subscription.cancel_to_free_body';
    final failedKey = onGoogle
        ? 'subscription.cancel_to_free_open_failed_android'
        : 'subscription.cancel_to_free_open_failed';
    final bodyFallback = onGoogle
        ? 'Pour passer au plan Free, résiliez votre abonnement via Play Store → Profil → Paiements et abonnements → Abonnements. Votre plan actuel reste actif jusqu\'à la fin du cycle de facturation, puis bascule automatiquement en Free.'
        : 'Pour passer au plan Free, résiliez votre abonnement via Réglages → Apple ID → Abonnements. Votre plan actuel reste actif jusqu\'à la fin du cycle de facturation, puis bascule automatiquement en Free.';
    final failedFallback = onGoogle
        ? 'Impossible d\'ouvrir Play Store. Allez manuellement dans Play Store → Profil → Paiements et abonnements → Abonnements.'
        : 'Impossible d\'ouvrir Réglages. Allez manuellement dans Réglages → Apple ID → Abonnements.';

    final confirmed = await showConfirm(
      context,
      icon: Icons.arrow_downward_rounded,
      title: l?.tr('subscription.cancel_to_free_title') ??
          'Passer au plan Free ?',
      text: l?.tr(bodyKey) ?? bodyFallback,
      confirm: l?.tr('subscription.cancel_to_free_open_settings') ??
          'Ouvrir Réglages',
      cancel: l?.tr('common_cancel') ?? 'Annuler',
      tone: AppColors.green,
      toneBg: AppColors.greenLight,
    );
    if (confirmed != true || !context.mounted) return;

    final uri = Uri.parse(
      onGoogle
          ? 'https://play.google.com/store/account/subscriptions'
          : 'https://apps.apple.com/account/subscriptions',
    );
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l?.tr(failedKey) ?? failedFallback)),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(
              '${l?.tr('common_error_short') ?? 'Erreur'} : $e')),
        );
      }
    }
  }
}

class _CurrentPlanCard extends StatelessWidget {
  final SalonModel salon;
  const _CurrentPlanCard({required this.salon});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final label = salon.isBusiness
        ? l?.tr('plan.business') ?? 'Business'
        : salon.isEssentiel
            ? l?.tr('plan.essential') ?? 'Essentiel'
            : l?.tr('plan.free') ?? 'Free';
    final price = PlanConfig.priceFor(salon.plan, salon.currency);

    return HeroCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  (l?.tr('subscription.current_plan_label') ?? 'Plan actuel')
                      .toUpperCase(),
                  style: AppText.label(c: AppColors.greenMint),
                ),
                const SizedBox(height: 6),
                Text(label, style: AppText.display(34, c: AppColors.cream)),
                if (price > 0)
                  Text(
                    '${CurrencyHelper.format(price.toDouble(), salon.currency)}${l?.tr('plan.perMonth') ?? '/mois'}',
                    style: AppText.body(14,
                        c: AppColors.cream.withValues(alpha: .8)),
                  ),
              ],
            ),
          ),
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: AppColors.cream.withValues(alpha: .1),
              shape: BoxShape.circle,
            ),
            child: Icon(
              salon.isBusiness
                  ? Icons.auto_awesome
                  : Icons.workspace_premium_outlined,
              color: AppColors.greenMint,
            ),
          ),
        ],
      ),
    );
  }
}

class _TrialCard extends StatelessWidget {
  final DateTime trialEndsAt;
  const _TrialCard({required this.trialEndsAt});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final now = DateTime.now();
    final remaining = trialEndsAt.difference(now);
    final daysLeft = remaining.inDays;
    final progress = (1 -
            (remaining.inSeconds /
                (PlanConfig.essentielTrialDays * 24 * 3600)))
        .clamp(0.0, 1.0);
    final isUrgent = daysLeft <= 7;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                isUrgent ? Icons.warning_amber_rounded : Icons.timer_outlined,
                size: 18,
                color: isUrgent ? AppColors.amberFg : AppColors.green,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  (l?.tr('subscription.trial_days_left') ??
                          'Plus que {days} jours d\'essai gratuit')
                      .replaceAll('{days}', daysLeft.toString()),
                  style: AppText.body(15, w: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 8),
              Pill(
                (l?.tr('subscription.days_left_pill') ?? '{days} jours restants')
                    .replaceAll('{days}', daysLeft.toString()),
                bg: isUrgent ? AppColors.amberBg : AppColors.goldBg,
                fg: isUrgent ? AppColors.amberFg : AppColors.goldFg,
              ),
            ],
          ),
          const SizedBox(height: 12),
          ProgressBar(
            progress,
            color: isUrgent ? AppColors.amberFg : AppColors.green,
          ),
          const SizedBox(height: 10),
          Text(
            (l?.tr('subscription.trial_ends_on') ?? 'Expire le {date}')
                .replaceAll(
              '{date}',
              '${trialEndsAt.day.toString().padLeft(2, '0')}/${trialEndsAt.month.toString().padLeft(2, '0')}/${trialEndsAt.year}',
            ),
            style: AppText.muted(13),
          ),
        ],
      ),
    );
  }
}

class _FeaturesCard extends StatelessWidget {
  final SalonModel salon;
  const _FeaturesCard({required this.salon});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final features = <_FeatureRow>[
      _FeatureRow(
        label: l?.tr('subscription.feat_bookings') ??
            'Réservations en ligne illimitées',
        enabled: true,
      ),
      _FeatureRow(
        label: l?.tr('subscription.feat_team') ??
            'Gestion d\'équipe + agenda',
        enabled: true,
      ),
      _FeatureRow(
        label: l?.tr('subscription.feat_ai') ??
            'Assistant IA + Réductions intelligentes',
        enabled: true,
      ),
      _FeatureRow(
        label: l?.tr('subscription.feat_unlimited_team') ??
            'Équipe illimitée',
        // No team cap on any plan anymore (2026-11-23).
        enabled: true,
      ),
      // Card payments are open on every plan; the all-inclusive rate
      // depends on the plan (existing plan.* copy).
      _FeatureRow(
        label: salon.isBusiness
            ? (l?.tr('plan.biz_f5') ?? 'Paiements par carte (6 % tout compris)')
            : salon.isEssentiel
                ? (l?.tr('plan.ess_f5') ??
                    'Paiements par carte (8 % tout compris)')
                : (l?.tr('plan.free_f14') ??
                    'Paiements par carte (10 % tout compris)'),
        enabled: true,
      ),
      _FeatureRow(
        label: l?.tr('subscription.feat_videos') ??
            'Vidéos dans la galerie et les services',
        enabled: salon.isBusiness,
      ),
      _FeatureRow(
        label: l?.tr('subscription.feat_sms') ??
            'Vérification par WhatsApp des réservations',
        enabled: salon.isBusiness,
      ),
      _FeatureRow(
        label: l?.tr('subscription.feat_chatbot') ??
            'Chatbot WhatsApp IA',
        enabled: salon.isBusiness,
      ),
    ];

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(l?.tr('subscription.features_label') ??
              'Fonctionnalités incluses'),
          for (final f in features)
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: Row(
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: f.enabled ? AppColors.greenLight : AppColors.beige,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      f.enabled ? Icons.check_rounded : Icons.close_rounded,
                      size: 13,
                      color: f.enabled
                          ? AppColors.greenOk
                          : AppColors.textDisabled,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      f.label,
                      style: AppText.body(14,
                          w: FontWeight.w600,
                          c: f.enabled
                              ? AppColors.greenDeep
                              : AppColors.textDisabled),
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

class _FeatureRow {
  final String label;
  final bool enabled;
  _FeatureRow({required this.label, required this.enabled});
}

/// One plan in the "Changer de plan" list. Horizontal row on phone,
/// vertical card on tablet (3 side by side).
class _PlanTile extends StatelessWidget {
  final String name;
  final String desc;
  final String price;
  final bool current;
  final bool vertical;
  final VoidCallback? onTap;

  const _PlanTile({
    required this.name,
    required this.desc,
    required this.price,
    required this.current,
    required this.vertical,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final nameRow = Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(name, style: AppText.body(15.5, w: FontWeight.w800)),
        if (current)
          Pill(
            l?.tr('subscription.current_badge') ?? 'Actuel',
            bg: AppColors.greenLight,
            fg: AppColors.greenOk,
            height: 22,
          ),
      ],
    );
    final priceText = Text(price, style: AppText.body(14, w: FontWeight.w800));

    final child = vertical
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              nameRow,
              const SizedBox(height: 6),
              Expanded(child: Text(desc, style: AppText.muted(12.5))),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: priceText),
                if (!current)
                  const Icon(Icons.chevron_right_rounded,
                      color: AppColors.textMuted),
              ]),
            ],
          )
        : Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    nameRow,
                    const SizedBox(height: 2),
                    Text(desc, style: AppText.muted(12.5)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              priceText,
              if (!current)
                const Icon(Icons.chevron_right_rounded,
                    color: AppColors.textMuted),
            ],
          );

    return AppCard(
      border: current ? AppColors.green : null,
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: child,
    );
  }
}

Future<void> _restorePurchases(BuildContext context) async {
  final l = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    final info = await Purchases.restorePurchases();
    final hasActive = info.entitlements.active.isNotEmpty;
    messenger.showSnackBar(SnackBar(
      content: Text(hasActive
          ? (l?.tr('upgrade.restore_success') ?? 'Achats restaurés avec succès')
          : (l?.tr('upgrade.restore_empty') ??
              'Aucun achat à restaurer sur ce compte')),
    ));
  } catch (_) {
    messenger.showSnackBar(SnackBar(
      content: Text(l?.tr('common_error_retry') ??
          'Une erreur est survenue. Réessayez.'),
      backgroundColor: AppColors.redFg,
    ));
  }
}
