// Offre gratuite = 100 RDV finalisés (2026-11-25, maquette Claude Design
// « Mon Salon Pro · Limite 100 RDV », option A).
//
// - [FreeLimitNearBanner] : accueil propriétaire, de 80 à 99 RDV finalisés.
// - [FreeLimitBlockedBanner] : bandeau rouge en haut des écrans quand le
//   salon est bloqué (avec « Voir les forfaits » pour le propriétaire).
// - [guardFreeLimit] : à appeler avant toute création de RDV.
// - [FreeLimitPaywallScreen] : écran d'abonnement au blocage (téléphone :
//   achat store + restaurer ; web : carte + Wafacash / virement / cash).
//
// Le blocage réel est appliqué côté serveur (règles Firestore
// `salonBookable`) ; ici on n'affiche que l'état.
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/salon_model.dart';
import '../providers/owner_providers.dart';
import '../providers/team_providers.dart';
import '../screens/owner_subscription_web.dart';
import '../screens/owner_upgrade_screen.dart';
import '../screens/privacy_policy_screen.dart';
import '../screens/terms_screen.dart';
import '../services/app_localizations.dart';
import '../services/plan_config.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../utils/currency_helper.dart';
import 'ds/ui.dart';

/// WhatsApp Mon Salon (support + paiement Wafacash / virement / cash).
const String kMonSalonWhatsapp = '212663322420';

String _tr(BuildContext context, String key, String fallback) =>
    AppLocalizations.of(context)?.tr(key) ?? fallback;

/// Propriétaire = ni gérant ni employé (même logique que l'accueil).
bool isSalonOwnerProfile(BuildContext context) {
  final member = ProviderScope.containerOf(context, listen: false)
      .read(activeTeamMemberProvider);
  return member == null || (member.role != 'gerant' && member.role != 'member');
}

Future<void> _openWhatsapp(String message) async {
  final uri = Uri.parse(
      'https://wa.me/$kMonSalonWhatsapp?text=${Uri.encodeComponent(message)}');
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// Ouvre l'écran des forfaits (propriétaire).
Future<void> openFreeLimitPlans(BuildContext context) {
  return Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => const FreeLimitPaywallScreen()),
  );
}

/// Bloque la création de RDV quand le salon a épuisé ses 100 RDV gratuits.
/// Renvoie `true` si on peut continuer.
bool guardFreeLimit(BuildContext context, SalonModel? salon) {
  if (salon == null || !salon.isFreeLimitBlocked) return true;
  showFreeLimitCreateSheet(context);
  return false;
}

/// Feuille « Création de rendez-vous désactivée ».
Future<void> showFreeLimitCreateSheet(BuildContext context) {
  final owner = isSalonOwnerProfile(context);
  final navigator = Navigator.of(context);
  return showContentSheet<void>(
    context,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Container(
            width: 44,
            height: 44,
            decoration: const BoxDecoration(
                color: AppColors.redBg, shape: BoxShape.circle),
            child: const Icon(Icons.lock_outline_rounded,
                color: AppColors.redFg, size: 22),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          _tr(context, 'fl_sheet_title', 'Création de rendez-vous désactivée'),
          style: AppText.title(23),
        ),
        const SizedBox(height: 10),
        Text(
          owner
              ? _tr(context, 'fl_sheet_body',
                  'Vos 100 rendez-vous gratuits sont atteints. Prenez un forfait pour créer de nouveaux rendez-vous et réactiver la réservation en ligne. Votre agenda et vos rendez-vous déjà pris restent consultables.')
              : _tr(context, 'fl_sheet_body_staff',
                  'Les 100 rendez-vous gratuits du salon sont atteints. Contactez le propriétaire du salon pour réactiver la création de rendez-vous.'),
          style: AppText.body(14, c: AppColors.textMuted, h: 1.5),
        ),
        const SizedBox(height: 18),
        if (owner) ...[
          PrimaryButton(
            _tr(context, 'fl_see_plans', 'Voir les forfaits'),
            height: 50,
            onTap: () {
              navigator.pop();
              navigator.push(MaterialPageRoute(
                  builder: (_) => const FreeLimitPaywallScreen()));
            },
          ),
          const SizedBox(height: 8),
        ],
        SoftButton(
          _tr(context, 'fl_close', 'Fermer'),
          onTap: () => navigator.pop(),
        ),
      ],
    ),
  );
}

// ───────────────────────────────────────────────────────────────────────
// Widget « Limite bientôt atteinte » (80–99)
// ───────────────────────────────────────────────────────────────────────

class FreeLimitNearBanner extends StatelessWidget {
  const FreeLimitNearBanner({super.key, required this.salon});
  final SalonModel salon;

  @override
  Widget build(BuildContext context) {
    final count = salon.completedAppointmentsCount;
    const limit = SalonModel.freeAppointmentLimit;
    final left = limit - count;
    final urgent = count >= 95;
    final bg = urgent ? AppColors.redBg : AppColors.amberBg;
    final fg = urgent ? AppColors.redFg : AppColors.amberFg;
    final border = urgent ? const Color(0xFFEFC9C1) : const Color(0xFFF1DDB5);
    final title = urgent
        ? (left == 1
            ? _tr(context, 'fl_near_urgent_title_one', 'Plus qu\'un rendez-vous')
            : _tr(context, 'fl_near_urgent_title', 'Plus que {n} rendez-vous')
                .replaceAll('{n}', '$left'))
        : _tr(context, 'fl_near_title', 'Limite bientôt atteinte');
    final counter = _tr(context, 'fl_counter', '{count} / 100 rendez-vous gratuits')
        .replaceAll('{count}', '$count');
    final body = _tr(context, 'fl_near_body',
        'À 100 rendez-vous, la réservation en ligne sera suspendue jusqu\'à la prise d\'un forfait. Vos rendez-vous déjà pris sont conservés.');
    final cta = PrimaryButton(
      _tr(context, 'fl_see_plans', 'Voir les forfaits'),
      color: fg,
      height: 44,
      expand: false,
      onTap: () => openFreeLimitPlans(context),
    );
    final gauge = ProgressBar(count / limit,
        color: fg, height: 6, bg: Colors.white.withValues(alpha: .7));

    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 760;
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(AppRadius.card),
          border: Border.all(color: border),
        ),
        child: wide
            ? Row(children: [
                Icon(Icons.warning_amber_rounded, color: fg, size: 24),
                const SizedBox(width: 14),
                Expanded(
                  flex: 5,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: AppText.body(15, w: FontWeight.w700, c: fg)),
                      const SizedBox(height: 3),
                      Text(body, style: AppText.body(13, c: fg, h: 1.4)),
                    ],
                  ),
                ),
                const SizedBox(width: 20),
                SizedBox(
                  width: 200,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(counter,
                          style: AppText.body(13, w: FontWeight.w700, c: fg)),
                      const SizedBox(height: 6),
                      gauge,
                    ],
                  ),
                ),
                const SizedBox(width: 20),
                cta,
              ])
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.warning_amber_rounded, color: fg, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title,
                                style: AppText.body(15,
                                    w: FontWeight.w700, c: fg)),
                            const SizedBox(height: 2),
                            Text(counter,
                                style: AppText.body(13,
                                    w: FontWeight.w600, c: fg)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  gauge,
                  const SizedBox(height: 12),
                  Text(body, style: AppText.body(13, c: fg, h: 1.45)),
                  const SizedBox(height: 14),
                  cta,
                ],
              ),
      );
    });
  }
}

// ───────────────────────────────────────────────────────────────────────
// Bandeau rouge « Réservation en ligne suspendue »
// ───────────────────────────────────────────────────────────────────────

class FreeLimitBlockedBanner extends StatelessWidget {
  const FreeLimitBlockedBanner({super.key, required this.owner});
  final bool owner;

  @override
  Widget build(BuildContext context) {
    final title =
        _tr(context, 'fl_blocked_title', 'Réservation en ligne suspendue');
    final sub = owner
        ? _tr(context, 'fl_blocked_owner_sub', 'Prenez un forfait pour la réactiver')
        : _tr(context, 'fl_blocked_staff_sub', 'Contactez le propriétaire du salon');
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title,
            style: AppText.body(14.5, w: FontWeight.w700, c: AppColors.redFg)),
        const SizedBox(height: 2),
        Text(sub, style: AppText.body(13, c: AppColors.redFg)),
      ],
    );
    final cta = owner
        ? PrimaryButton(
            _tr(context, 'fl_see_plans', 'Voir les forfaits'),
            color: AppColors.redFg,
            height: 42,
            expand: false,
            onTap: () => openFreeLimitPlans(context),
          )
        : null;
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 640;
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: AppColors.redBg,
          borderRadius: BorderRadius.circular(AppRadius.card),
          border: Border.all(color: const Color(0xFFEFC9C1)),
        ),
        child: wide
            ? Row(children: [
                const Icon(Icons.block_rounded, color: AppColors.redFg, size: 20),
                const SizedBox(width: 10),
                Expanded(child: texts),
                if (cta != null) ...[const SizedBox(width: 12), cta],
              ])
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 1),
                        child: Icon(Icons.block_rounded,
                            color: AppColors.redFg, size: 20),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: texts),
                    ],
                  ),
                  if (cta != null) ...[const SizedBox(height: 10), cta],
                ],
              ),
      );
    });
  }
}

/// Bandeau rouge + écran sous le bandeau, sans double marge de la barre
/// d'état (téléphone).
class FreeLimitBlockedFrame extends StatelessWidget {
  const FreeLimitBlockedFrame({
    super.key,
    required this.salon,
    required this.owner,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 4),
  });
  final SalonModel? salon;
  final bool owner;
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    if (salon == null || !salon!.isFreeLimitBlocked) return child;
    return Material(
      color: AppColors.cream,
      child: Column(children: [
      SafeArea(
        bottom: false,
        child: Padding(
          padding: padding,
          child: FreeLimitBlockedBanner(owner: owner),
        ),
      ),
      Expanded(
        child: MediaQuery.removePadding(
          context: context,
          removeTop: true,
          child: child,
        ),
      ),
    ]),
    );
  }
}

// ───────────────────────────────────────────────────────────────────────
// Écran d'abonnement au blocage
// ───────────────────────────────────────────────────────────────────────

class FreeLimitPaywallScreen extends ConsumerStatefulWidget {
  const FreeLimitPaywallScreen({super.key});

  @override
  ConsumerState<FreeLimitPaywallScreen> createState() =>
      _FreeLimitPaywallScreenState();
}

class _FreeLimitPaywallScreenState
    extends ConsumerState<FreeLimitPaywallScreen> {
  bool _restoring = false;
  String _webPlan = PlanConfig.planEssentiel;

  SalonModel? get _salon => ref.watch(ownerSalonProvider).valueOrNull;

  String _price(String plan, String currency) {
    final price = PlanConfig.priceFor(plan, currency);
    return CurrencyHelper.format(price.toDouble(), currency);
  }

  void _choose(SalonModel salon, String plan) {
    if (kIsWeb) {
      webChangePlan(context, salon, plan);
    } else {
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => OwnerUpgradeScreen(targetPlan: plan)));
    }
  }

  Future<void> _restore() async {
    setState(() => _restoring = true);
    try {
      final info = await Purchases.restorePurchases();
      if (!mounted) return;
      final ok = info.entitlements.active.isNotEmpty;
      showToast(
          context,
          ok
              ? _tr(context, 'upgrade.restore_success', 'Achats restaurés avec succès')
              : _tr(context, 'upgrade.restore_empty',
                  'Aucun achat à restaurer sur ce compte'));
      if (ok) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        showToast(context, '${_tr(context, 'common_error_short', 'Erreur')} : $e');
      }
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final salon = _salon;
    // Forfait pris (ici ou ailleurs) : l'écran n'a plus lieu d'être.
    if (salon != null && !salon.isFreeLimitBlocked && !salon.isFree) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      });
    }
    final currency = salon?.currency ?? 'MAD';
    final perMonth = _tr(context, 'plan.perMonth', '/mois');

    Widget check(bool ok, String title, [String? sub]) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 22,
                height: 22,
                margin: const EdgeInsets.only(top: 1),
                decoration: BoxDecoration(
                  color: ok ? AppColors.greenLight : AppColors.redBg,
                  shape: BoxShape.circle,
                ),
                child: Icon(ok ? Icons.check_rounded : Icons.close_rounded,
                    size: 14, color: ok ? AppColors.greenOk : AppColors.redFg),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: AppText.body(14.5, w: FontWeight.w600)),
                    if (sub != null) ...[
                      const SizedBox(height: 2),
                      Text(sub, style: AppText.muted(13)),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );

    final summary = Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
        boxShadow: AppShadows.card,
      ),
      child: Column(children: [
        check(
          false,
          _tr(context, 'fl_paywall_booking_off', 'Réservation en ligne suspendue'),
          _tr(context, 'fl_paywall_booking_off_sub',
              'Les clientes ne peuvent plus réserver sur l\'app et le site.'),
        ),
        check(false,
            _tr(context, 'fl_paywall_create_off', 'Création de rendez-vous désactivée')),
        const Divider(height: 8, color: AppColors.divider),
        check(
            true,
            _tr(context, 'fl_paywall_kept',
                'Agenda et rendez-vous déjà pris toujours consultables')),
      ]),
    );

    Widget planCard(String plan, String name, String desc, String cta, Color color) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(AppRadius.card),
          boxShadow: AppShadows.card,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: AppText.body(17, w: FontWeight.w700)),
                    const SizedBox(height: 3),
                    Text(desc, style: AppText.muted(13)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(_price(plan, currency), style: AppText.title(21)),
                    Text(perMonth, style: AppText.muted(12)),
                  ],
                ),
              ),
            ]),
            const SizedBox(height: 14),
            PrimaryButton(cta,
                color: color,
                height: 48,
                onTap: salon == null ? null : () => _choose(salon, plan)),
          ],
        ),
      );
    }

    final essName = _tr(context, 'plan.essential', 'Essentiel');
    final bizName = _tr(context, 'plan.business', 'Business');
    final essDesc = _tr(context, 'fl_plan_ess_desc',
        'Toute l\'app : agenda, équipe, clientes, réservation en ligne');
    final bizDesc =
        _tr(context, 'fl_plan_biz_desc', 'Essentiel + Zayna, l\'assistante WhatsApp');

    final phonePlans = [
      planCard(PlanConfig.planEssentiel, essName, essDesc,
          _tr(context, 'fl_choose_ess', 'Choisir Essentiel'), AppColors.green),
      // Business is not sold while Zayna is « bientôt disponible ».
      if (PlanConfig.zaynaAvailable) ...[
        const SizedBox(height: 12),
        planCard(PlanConfig.planBusiness, bizName, bizDesc,
            _tr(context, 'fl_choose_biz', 'Choisir Business'),
            AppColors.greenDark),
      ],
      const SizedBox(height: 14),
      Center(
        child: _restoring
            ? const Padding(
                padding: EdgeInsets.all(12),
                child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AppColors.green)),
              )
            : LinkText(_tr(context, 'upgrade.restore', 'Restaurer mes achats'),
                onTap: _restore),
      ),
      Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          LinkText(
            _tr(context, 'upgrade.privacy', 'Politique de confidentialité'),
            color: AppColors.textMuted,
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const PrivacyPolicyScreen())),
          ),
          Text('  ·  ', style: AppText.muted()),
          LinkText(
            _tr(context, 'upgrade.terms', 'Conditions d\'utilisation'),
            color: AppColors.textMuted,
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const TermsScreen())),
          ),
        ],
      ),
    ];

    Widget radio(String plan, String name, String desc) {
      final on = _webPlan == plan;
      return InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => setState(() => _webPlan = plan),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
                color: on ? AppColors.green : AppColors.border,
                width: on ? 2 : 1),
          ),
          child: Row(children: [
            Icon(on ? Icons.radio_button_checked : Icons.radio_button_off,
                color: on ? AppColors.green : AppColors.textDisabled),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: AppText.body(15.5, w: FontWeight.w700)),
                  Text(desc, style: AppText.muted(12.5)),
                ],
              ),
            ),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text('${_price(plan, currency)} $perMonth',
                  style: AppText.body(14, w: FontWeight.w700)),
            ),
          ]),
        ),
      );
    }

    final webPlanName = _webPlan == PlanConfig.planBusiness ? bizName : essName;
    final webPlans = [
      radio(PlanConfig.planEssentiel, essName, essDesc),
      if (PlanConfig.zaynaAvailable) ...[
        const SizedBox(height: 10),
        radio(PlanConfig.planBusiness, bizName, bizDesc),
      ],
      const SizedBox(height: 16),
      PrimaryButton(
        _tr(context, 'fl_pay_card', 'Payer par carte'),
        icon: Icons.credit_card_rounded,
        height: 50,
        onTap: salon == null ? null : () => _choose(salon, _webPlan),
      ),
      const SizedBox(height: 10),
      Row(children: [
        const Expanded(child: Divider(color: AppColors.border)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Text(_tr(context, 'fl_or', 'ou'), style: AppText.muted(13)),
        ),
        const Expanded(child: Divider(color: AppColors.border)),
      ]),
      const SizedBox(height: 10),
      PrimaryButton(
        _tr(context, 'fl_pay_cash', 'Payer par Wafacash, virement ou cash'),
        icon: Icons.chat_rounded,
        color: AppColors.whatsapp,
        height: 50,
        onTap: () => _openWhatsapp(_tr(context, 'fl_pay_cash_message',
                'Bonjour, je souhaite payer le forfait {plan} pour le salon {salon} par Wafacash / virement / cash.')
            .replaceAll('{plan}', webPlanName)
            .replaceAll('{salon}', salon?.name ?? '')),
      ),
      const SizedBox(height: 10),
      Text(
        _tr(context, 'fl_pay_cash_note',
            'Votre forfait est activé dès réception du paiement.'),
        textAlign: TextAlign.center,
        style: AppText.body(13, w: FontWeight.w600, c: AppColors.greenOk),
      ),
    ];

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
              children: [
                Row(children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: const BoxDecoration(
                        color: AppColors.redBg, shape: BoxShape.circle),
                    child: const Icon(Icons.lock_outline_rounded,
                        color: AppColors.redFg, size: 22),
                  ),
                  const Spacer(),
                  RoundIconButton(
                    icon: Icons.close_rounded,
                    size: 42,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ]),
                const SizedBox(height: 18),
                Text(
                  _tr(context, 'fl_paywall_title',
                      'Vos 100 rendez-vous gratuits sont atteints'),
                  style: AppText.title(28),
                ),
                const SizedBox(height: 18),
                summary,
                const SizedBox(height: 22),
                SectionLabel(_tr(context, 'fl_paywall_choose', 'CHOISISSEZ VOTRE FORFAIT')),
                const SizedBox(height: 10),
                ...(kIsWeb ? webPlans : phonePlans),
                const SizedBox(height: 6),
                Center(
                  child: TextButton.icon(
                    onPressed: () => _openWhatsapp(_tr(context, 'fl_help_message',
                            'Bonjour, j\'ai une question sur les forfaits Mon Salon pour le salon {salon}.')
                        .replaceAll('{salon}', salon?.name ?? '')),
                    icon: const Icon(Icons.chat_bubble_outline_rounded,
                        size: 18, color: AppColors.whatsapp),
                    label: Text(
                      _tr(context, 'fl_help_whatsapp', 'Besoin d\'aide ? WhatsApp'),
                      style: AppText.body(14, w: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
