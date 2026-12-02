import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:intl/intl.dart' show DateFormat;
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/salon_model.dart';
import '../services/app_localizations.dart';
import '../services/plan_config.dart';
import '../services/revenue_cat_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../utils/currency_helper.dart';
import '../config/site_config.dart';
import '../widgets/ds/ui.dart';
import '../widgets/free_limit.dart' show kMonSalonWhatsapp;

/// « Mon abonnement » on the web dashboard — RevenueCat Web Billing, paid
/// by card through Stripe. Same entitlements (`essentiel` / `business`) and
/// the same `onRevenueCatEvent` webhook as the App Store / Play Store, so
/// `salon.plan` stays server-controlled.
///
/// A subscription belongs to the store it was bought on: a sub from the
/// iPhone / Android app can't be changed here (and buying here would bill
/// twice), a web sub is changed or cancelled in the RevenueCat billing
/// portal (`managementURL`).

const _mobileStores = {Store.appStore, Store.macAppStore, Store.playStore};
const _webStores = {Store.rcBilling, Store.stripe};

Future<CustomerInfo?> _customerInfo() async {
  if (!RevenueCatService.isConfigured) return null;
  try {
    return await Purchases.getCustomerInfo();
  } catch (_) {
    return null;
  }
}

/// Active entitlement bought on the web (null when none / on a mobile store).
EntitlementInfo? _webEntitlement(CustomerInfo? info) => info?.entitlements.active.values
    .where((e) => _webStores.contains(e.store))
    .firstOrNull;

void _snack(BuildContext context, String text, {bool error = false}) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(text),
    backgroundColor: error ? AppColors.redFg : null,
  ));
}

Future<void> _openManagement(BuildContext context, CustomerInfo? info) async {
  final l = AppLocalizations.of(context);
  final url = info?.managementURL;
  if (url == null || url.isEmpty) {
    _snack(context, l?.tr('common_error_retry') ?? 'Une erreur est survenue. Réessayez.', error: true);
    return;
  }
  await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
}

Future<void> _showOtherStoreDialog(BuildContext context, Store store) async {
  final l = AppLocalizations.of(context);
  final onApple = store != Store.playStore;
  await showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 56,
              height: 56,
              decoration: const BoxDecoration(color: AppColors.blueBg, shape: BoxShape.circle),
              child: const Icon(Icons.phone_iphone_rounded, color: AppColors.blueFg),
            ),
            const SizedBox(height: 12),
            Text(l?.tr('upgrade.manage_title') ?? 'Abonnement géré sur un autre store',
                textAlign: TextAlign.center, style: AppText.title(21)),
            const SizedBox(height: 8),
            Text(
              onApple
                  ? (l?.tr('upgrade.manage_on_apple') ??
                      'Votre abonnement est géré sur l\'App Store. Modifiez-le depuis votre iPhone.')
                  : (l?.tr('upgrade.manage_on_google') ??
                      'Votre abonnement est géré sur Google Play. Modifiez-le depuis un appareil Android.'),
              textAlign: TextAlign.center,
              style: AppText.body(14, c: const Color(0xFF5E6B57), h: 1.5),
            ),
            const SizedBox(height: 18),
            PrimaryButton(l?.tr('upgrade.manage_ok') ?? 'Compris', height: 50, onTap: () => Navigator.pop(ctx)),
          ]),
        ),
      ),
    ),
  );
}

/// Tap on the Essentiel / Business tile.
Future<void> webChangePlan(BuildContext context, SalonModel salon, String targetPlan) async {
  final l = AppLocalizations.of(context);
  if (!RevenueCatService.isConfigured) {
    _snack(context, l?.tr('websub_not_ready') ?? 'Le paiement en ligne n\'est pas encore disponible. Réessayez dans un instant.',
        error: true);
    return;
  }
  final info = await _customerInfo();
  if (!context.mounted) return;
  final mobile = info?.entitlements.active.values.where((e) => _mobileStores.contains(e.store)).firstOrNull;
  if (mobile != null) {
    await _showOtherStoreDialog(context, mobile.store);
    return;
  }
  // Already subscribed on the web: plan changes happen in the billing portal.
  if (_webEntitlement(info) != null) {
    await _openManagement(context, info);
    return;
  }
  final done = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _WebUpgradeDialog(salon: salon, targetPlan: targetPlan),
  );
  if (done == true && context.mounted) {
    await _showActivated(context, targetPlan);
  }
}

/// Tap on the Free tile when the plan was bought on the web. Returns false
/// when the subscription isn't a web one (the caller keeps the store flow).
Future<bool> webCancelToFree(BuildContext context) async {
  final l = AppLocalizations.of(context);
  final info = await _customerInfo();
  if (!context.mounted || _webEntitlement(info) == null) return false;
  final ok = await showConfirm(
    context,
    icon: Icons.arrow_downward_rounded,
    title: l?.tr('subscription.cancel_to_free_title') ?? 'Passer au plan Free ?',
    text: l?.tr('websub_cancel_body') ??
        'Résiliez votre abonnement depuis l\'espace de gestion. Votre plan reste actif jusqu\'à la fin de la période payée, puis passe automatiquement en Free.',
    confirm: l?.tr('websub_open_manage') ?? 'Ouvrir la gestion',
    cancel: l?.tr('common_cancel') ?? 'Annuler',
    tone: AppColors.green,
    toneBg: AppColors.greenLight,
  );
  if (ok && context.mounted) await _openManagement(context, info);
  return true;
}

Future<void> _showActivated(BuildContext context, String plan) async {
  final l = AppLocalizations.of(context);
  final name = plan == PlanConfig.planBusiness ? (l?.tr('plan.business') ?? 'Business') : (l?.tr('plan.essential') ?? 'Essentiel');
  await showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 56,
              height: 56,
              decoration: const BoxDecoration(color: AppColors.greenLight, shape: BoxShape.circle),
              child: const Icon(Icons.verified_rounded, color: AppColors.greenOk),
            ),
            const SizedBox(height: 12),
            Text(l?.tr('upgrade.success') ?? 'Plan activé 🎉', textAlign: TextAlign.center, style: AppText.title(21)),
            const SizedBox(height: 8),
            Text(
              (l?.tr('websub_success_body') ?? 'Vous êtes maintenant sur le plan {plan}.').replaceAll('{plan}', name),
              textAlign: TextAlign.center,
              style: AppText.body(14, c: const Color(0xFF5E6B57), h: 1.5),
            ),
            const SizedBox(height: 18),
            PrimaryButton(l?.tr('websub_continue') ?? 'Continuer', height: 50, onTap: () => Navigator.pop(ctx)),
          ]),
        ),
      ),
    ),
  );
}

/// « Finaliser l'upgrade » — 520 px dialog: chosen plan, free month (Essentiel
/// only, when the account never had a trial), Stripe note, CTA. The card form
/// itself is RevenueCat's hosted checkout, opened by `purchasePackage`.
class _WebUpgradeDialog extends StatefulWidget {
  const _WebUpgradeDialog({required this.salon, required this.targetPlan});
  final SalonModel salon;
  final String targetPlan;

  @override
  State<_WebUpgradeDialog> createState() => _WebUpgradeDialogState();
}

class _WebUpgradeDialogState extends State<_WebUpgradeDialog> {
  Package? _package;
  bool _loading = true;
  bool _error = false;
  bool _paying = false;

  bool get _business => widget.targetPlan == PlanConfig.planBusiness;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final offerings = await Purchases.getOfferings();
      final current = offerings.current ?? offerings.all[RevenueCatService.defaultOfferingId];
      final id = _business ? RevenueCatService.packageBusinessMonthly : RevenueCatService.packageEssentielMonthly;
      final pkg = current?.availablePackages.where((p) => p.identifier == id).firstOrNull;
      if (!mounted) return;
      setState(() {
        _package = pkg;
        _error = pkg == null;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = true;
        _loading = false;
      });
    }
  }

  Future<void> _pay() async {
    final pkg = _package;
    if (pkg == null || _paying) return;
    final l = AppLocalizations.of(context);
    setState(() => _paying = true);
    try {
      final result = await Purchases.purchasePackage(pkg);
      if (!mounted) return;
      final key = _business ? RevenueCatService.entitlementBusiness : RevenueCatService.entitlementEssentiel;
      if (result.customerInfo.entitlements.active.containsKey(key)) {
        Navigator.pop(context, true);
      } else {
        _snack(context, l?.tr('upgrade.pending') ??
            'Achat en cours de validation — votre plan sera actif dans quelques instants.');
        Navigator.pop(context, false);
      }
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() => _paying = false);
      if (PurchasesErrorHelper.getErrorCode(e) == PurchasesErrorCode.purchaseCancelledError) return;
      _snack(context, '${l?.tr('common_error_short') ?? 'Erreur'} : ${e.message ?? e.code}', error: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _paying = false);
      _snack(context, '${l?.tr('common_error_short') ?? 'Erreur'} : $e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final salon = widget.salon;
    final name = _business ? (l?.tr('plan.business') ?? 'Business') : (l?.tr('plan.essential') ?? 'Essentiel');
    final desc = _business
        ? (l?.tr('plan.businessDesc') ?? 'Tout l\'Essentiel + outils avancés pro.')
        : (l?.tr('plan.essentialDesc') ?? 'Tout le Free + équipe illimitée.');
    // Price as charged on the web (the RevenueCat product), else the app's
    // plan price.
    final price = _package?.storeProduct.priceString ??
        CurrencyHelper.format(PlanConfig.priceFor(widget.targetPlan, salon.currency).toDouble(), salon.currency);
    // Only when the web product really has a trial: the current one
    // (essentiel_monthly_web_v2, 2026-11-25) has none, so no « mois offert ».
    final freeMonth = !_business &&
        salon.isFree &&
        salon.isTrialEligible &&
        _package?.storeProduct.introductoryPrice != null;
    final trialEnd = DateTime.now().add(const Duration(days: 30));
    final locale = Localizations.localeOf(context).toLanguageTag();
    const rank = {PlanConfig.planFree: 0, PlanConfig.planEssentiel: 1, PlanConfig.planBusiness: 2};
    final upgrade = (rank[widget.targetPlan] ?? 0) > (rank[salon.plan] ?? 0);
    final cta = freeMonth
        ? (l?.tr('websub_cta_trial') ?? 'Démarrer le mois offert')
        : upgrade
            ? (l?.tr('websub_cta_upgrade') ?? 'Confirmer l\'upgrade')
            : (l?.tr('websub_cta_change') ?? 'Confirmer le changement de plan');

    Widget body;
    if (_loading) {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: CircularProgressIndicator(color: AppColors.green)),
      );
    } else if (_error) {
      body = Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(children: [
          const Icon(Icons.cloud_off_rounded, size: 34, color: AppColors.textMuted),
          const SizedBox(height: 10),
          Text(l?.tr('websub_load_error') ?? 'Impossible de charger l\'offre. Vérifiez votre connexion.',
              textAlign: TextAlign.center, style: AppText.body(14, c: AppColors.textMuted)),
          const SizedBox(height: 14),
          SoftButton(l?.tr('websub_retry') ?? 'Réessayer', icon: Icons.refresh_rounded, expand: false, onTap: _load),
        ]),
      );
    } else {
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(color: AppColors.beige, borderRadius: BorderRadius.circular(AppRadius.card)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text((l?.tr('websub_chosen_plan') ?? 'Plan choisi').toUpperCase(), style: AppText.label()),
            const SizedBox(height: 6),
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(child: Text(name, style: AppText.title(26))),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Text('$price${l?.tr('plan.perMonth') ?? '/mois'}', style: AppText.body(16, w: FontWeight.w800)),
              ),
            ]),
            const SizedBox(height: 4),
            Text(desc, style: AppText.muted(13)),
          ]),
        ),
        if (freeMonth) ...[
          const SizedBox(height: 12),
          InfoBox(
            icon: Icons.redeem_rounded,
            bg: AppColors.goldBg,
            fg: AppColors.goldFg,
            text: (l?.tr('upgrade.trial_banner') ?? '1 mois offert — aucun prélèvement avant {date}')
                .replaceAll('{date}', DateFormat.yMMMMd(locale).format(trialEnd)),
          ),
        ],
        const SizedBox(height: 12),
        Row(children: [
          const Icon(Icons.shield_outlined, size: 16, color: AppColors.textMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(l?.tr('websub_secure') ?? 'Paiement sécurisé par carte via Stripe.', style: AppText.muted(13)),
          ),
        ]),
        const SizedBox(height: 18),
        _paying
            ? const SizedBox(
                height: 54,
                child: Center(child: CircularProgressIndicator(color: AppColors.green)),
              )
            : PrimaryButton(cta, onTap: _pay),
        // Autre moyen : Wafacash / virement / cash via le WhatsApp Mon Salon
        // (même bouton que l'écran de limite Free, free_limit.dart).
        const SizedBox(height: 10),
        Row(children: [
          const Expanded(child: Divider(color: AppColors.border)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(l?.tr('fl_or') ?? 'ou', style: AppText.muted(13)),
          ),
          const Expanded(child: Divider(color: AppColors.border)),
        ]),
        const SizedBox(height: 10),
        PrimaryButton(
          l?.tr('fl_pay_cash') ?? 'Payer par Wafacash, virement ou cash',
          icon: Icons.chat_rounded,
          color: AppColors.whatsapp,
          onTap: _paying
              ? null
              : () {
                  final msg = (l?.tr('fl_pay_cash_message') ??
                          'Bonjour, je souhaite payer le forfait {plan} pour le salon {salon} par Wafacash / virement / cash.')
                      .replaceAll('{plan}', name)
                      .replaceAll('{salon}', salon.name);
                  launchUrl(
                    Uri.parse('https://wa.me/$kMonSalonWhatsapp?text=${Uri.encodeComponent(msg)}'),
                    mode: LaunchMode.externalApplication,
                  );
                },
        ),
        const SizedBox(height: 8),
        Text(l?.tr('fl_pay_cash_note') ?? 'Votre forfait est activé dès réception du paiement.',
            textAlign: TextAlign.center, style: AppText.body(13, w: FontWeight.w600, c: AppColors.greenOk)),
        const SizedBox(height: 10),
        Text(l?.tr('websub_cancel_anytime') ?? 'Résiliable à tout moment depuis Mon abonnement.',
            textAlign: TextAlign.center, style: AppText.muted(12.5)),
        const SizedBox(height: 6),
        Wrap(alignment: WrapAlignment.center, children: [
          _Link(l?.tr('upgrade.privacy') ?? 'Politique de confidentialité', '$kSiteOrigin/privacy.html'),
          Text('  ·  ', style: AppText.muted(12.5)),
          _Link(l?.tr('upgrade.terms') ?? 'Conditions d\'utilisation', '$kSiteOrigin/terms.html'),
        ]),
      ]);
    }

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 22),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(child: Text(l?.tr('websub_finalize_title') ?? 'Finaliser l\'upgrade', style: AppText.title(22))),
              RoundIconButton(
                icon: Icons.close_rounded,
                bg: AppColors.beige,
                size: 36,
                onTap: _paying ? null : () => Navigator.pop(context, false),
              ),
            ]),
            const SizedBox(height: 16),
            body,
          ]),
        ),
      ),
    );
  }
}

class _Link extends StatelessWidget {
  const _Link(this.label, this.url);
  final String label, url;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
        child: Text(label,
            style: AppText.body(12.5, w: FontWeight.w600, c: AppColors.green).copyWith(decoration: TextDecoration.underline)),
      );
}

/// « Gérer mon abonnement » — only for a plan bought on the web: opens the
/// RevenueCat billing portal (invoices, card, cancellation).
class WebManageRow extends StatefulWidget {
  const WebManageRow({super.key});

  @override
  State<WebManageRow> createState() => _WebManageRowState();
}

class _WebManageRowState extends State<WebManageRow> {
  late final Future<CustomerInfo?> _info = _customerInfo();

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return FutureBuilder<CustomerInfo?>(
      future: _info,
      builder: (context, snap) {
        final info = snap.data;
        if (_webEntitlement(info) == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: AppCard(
            padding: EdgeInsets.zero,
            child: ListRow(
              leading: const IconTile(Icons.manage_accounts_outlined, bg: AppColors.beige, fg: AppColors.greenDeep, size: 36),
              title: l?.tr('websub_manage') ?? 'Gérer mon abonnement',
              subtitle: l?.tr('websub_manage_sub') ?? 'Factures, carte, résiliation',
              trailing: const Icon(Icons.open_in_new_rounded, size: 18, color: AppColors.textMuted),
              onTap: () => _openManagement(context, info),
            ),
          ),
        );
      },
    );
  }
}
