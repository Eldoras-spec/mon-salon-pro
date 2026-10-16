import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/salon_model.dart';
import '../providers/owner_providers.dart';
import '../services/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../utils/currency_helper.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import 'owner_set_location_screen.dart';

// Stripe Connect API codes (snake.dot.case) → human-readable i18n keys.
// Falls back to the raw code if no translation exists, so unknown new
// Stripe codes surface as the raw string instead of being silently dropped.
String _translateDisabledReason(String code, AppLocalizations? l) {
  final key = 'stripe_connect.disabled_reason.${code.replaceAll('.', '_')}';
  final tr = l?.tr(key);
  return (tr == null || tr == key)
      ? 'Stripe : $code'
      : tr;
}

String _translateRequirement(String code, AppLocalizations? l) {
  final key = 'stripe_connect.requirement.${code.replaceAll('.', '_')}';
  final tr = l?.tr(key);
  return (tr == null || tr == key) ? code : tr;
}

const String _kSupportWhatsapp = '18127412676';
const String _kSupportMessage =
    'Bonjour, je souhaite recevoir de l\'aide pour configurer les paiements '
    'par carte sur mon salon.';

/// Stripe Connect Express management screen for owners.
///
/// Streams `salons/{uid}.stripeConnect.*` from Firestore (no model coupling
/// — Connect data is billing-only and stays local to this screen). Calls
/// callable CFs `createConnectOnboardingLink` / `getConnectAccountStatus`.
class OwnerStripeConnectScreen extends ConsumerWidget {
  const OwnerStripeConnectScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final salonAsync = ref.watch(ownerSalonProvider);
    // Embedded in the tablet sidebar shell (root route) → no back button.
    final canPop = Navigator.of(context).canPop();
    final title = ScreenTitle(
      l?.tr('stripe_connect.title') ?? 'Paiements par carte',
      onBack: canPop ? () => Navigator.maybePop(context) : null,
    );

    final wide = isWideLayout(context);

    Widget framed(Widget child) => wide
        // Web dashboard: 720 px text column + dashboard header.
        ? DeskPage(
            maxWidth: 720,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DeskHeader(
                  l?.tr('stripe_connect.title') ?? 'Paiements par carte',
                  onBack: canPop ? () => Navigator.maybePop(context) : null,
                ),
                const SizedBox(height: 16),
                child,
              ],
            ),
          )
        : SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          child: MaxWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [title, const SizedBox(height: 16), child],
            ),
          ),
        );

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: salonAsync.when(
          data: (salon) {
            if (salon == null) {
              return framed(const _Spinner());
            }
            // Gate: Stripe Connect onboarding needs the salon's country (which
            // decides the account model: direct card_payments vs recipient).
            // The country comes from the salon location, so require it first.
            if (salon.latitude == null || salon.longitude == null) {
              return framed(_LocationGate(salon: salon));
            }
            return framed(_Body(
              salonId: salon.id,
              plan: salon.plan,
              currency: salon.currency,
            ));
          },
          loading: () => framed(const _Spinner()),
          error: (e, _) => framed(Center(child: Text('$e', style: AppText.muted()))),
        ),
      ),
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(child: CircularProgressIndicator(color: AppColors.green)),
      );
}

class _Body extends StatefulWidget {
  final String salonId;
  final String plan;
  final String currency;
  const _Body({
    required this.salonId,
    required this.plan,
    required this.currency,
  });

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Verify the Connect status against Stripe on open so a cached "Active"
    // flag that is stale (e.g. a test account after the live switch) is
    // self-corrected: getConnectAccountStatus clears the flags server-side on
    // resource_missing, and the Firestore stream then flips the UI to
    // "not connected". Silent + best-effort — the cached flags stay if it fails.
    _syncStatusSilently();
  }

  Future<void> _syncStatusSilently() async {
    try {
      await FirebaseFunctions.instance
          .httpsCallable('getConnectAccountStatus')
          .call();
    } catch (_) {
      // Non-fatal: the streamed cached flags remain on transient errors.
    }
  }

  Future<void> _onboard() async {
    final l = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      final res = await FirebaseFunctions.instance
          .httpsCallable('createConnectOnboardingLink')
          .call();
      final url = (res.data as Map?)?['url'] as String?;
      if (url == null || url.isEmpty) throw Exception('No URL returned');
      final ok = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(
            l?.tr('stripe_connect.launch_failed') ??
                'Impossible d\'ouvrir Stripe.',
          )),
        );
      }
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(e.message ?? (AppLocalizations.of(context)?.tr('common_error_retry') ?? 'Une erreur est survenue. Réessayez.')),
        backgroundColor: Colors.redAccent,
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)?.tr('common_error_retry') ?? 'Une erreur est survenue. Réessayez.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    final l = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      await FirebaseFunctions.instance
          .httpsCallable('getConnectAccountStatus')
          .call();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(l?.tr('stripe_connect.refreshed') ?? 'Statut actualisé.'),
        ));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)?.tr('common_error_retry') ?? 'Une erreur est survenue. Réessayez.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _contactSupport() async {
    final url = Uri.parse(
        'https://wa.me/$_kSupportWhatsapp?text=${Uri.encodeComponent(AppLocalizations.of(context)?.tr('stripe_connect.support_message') ?? _kSupportMessage)}');
    final ok = await launchUrl(url, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)?.tr('common_whatsapp_open_error') ?? "Impossible d'ouvrir WhatsApp.")),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Intro(l: l),
        const SizedBox(height: 14),
        StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('salons')
              .doc(widget.salonId)
              .snapshots(),
          builder: (context, snap) {
            if (!snap.hasData) {
              return const _Spinner();
            }
            final data = snap.data?.data() ?? {};
            final raw = data['stripeConnect'];
            final connect = raw is Map
                ? Map<String, dynamic>.from(raw)
                : <String, dynamic>{};
            final accountId = connect['accountId'] as String?;
            final detailsSubmitted =
                connect['detailsSubmitted'] == true;
            final chargesEnabled = connect['chargesEnabled'] == true;
            final payoutsEnabled = connect['payoutsEnabled'] == true;
            final disabledReason =
                connect['disabledReason'] as String?;
            final dueRaw = connect['requirementsCurrentlyDue'];
            final due = dueRaw is List
                ? dueRaw.map((e) => e.toString()).toList()
                : <String>[];
            final cartThreshold =
                (data['cartDepositThreshold'] as num?)?.toDouble() ?? 0;
            final cartAmount =
                (data['cartDepositAmount'] as num?)?.toDouble() ?? 0;
            final noShowRate =
                (data['noShowDepositRate'] as num?)?.toDouble() ?? 0;
            // 0 = not connected, 1 = onboarding in progress, 2 = active.
            final step = accountId == null
                ? 0
                : (chargesEnabled && payoutsEnabled)
                    ? 2
                    : 1;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Steps(l: l, step: step),
                const SizedBox(height: 14),
                _StatusCard(
                  l: l,
                  accountId: accountId,
                  detailsSubmitted: detailsSubmitted,
                  chargesEnabled: chargesEnabled,
                  payoutsEnabled: payoutsEnabled,
                  disabledReason: disabledReason,
                  requirementsDue: due,
                  busy: _busy,
                  onOnboard: _onboard,
                  onRefresh: _refresh,
                ),
                if (chargesEnabled) ...[
                  const SizedBox(height: 12),
                  _CartDepositCard(
                    l: l,
                    salonId: widget.salonId,
                    currency: widget.currency,
                    initialThreshold: cartThreshold,
                    initialAmount: cartAmount,
                  ),
                  const SizedBox(height: 12),
                  _NoShowDepositCard(
                    l: l,
                    salonId: widget.salonId,
                    initialRate: noShowRate,
                  ),
                ],
                const SizedBox(height: 12),
                _FeesNote(l: l, plan: widget.plan),
                if (!chargesEnabled) ...[
                  const SizedBox(height: 12),
                  _SupportHelpCard(l: l, onContact: _contactSupport),
                ],
              ],
            );
          },
        ),
      ],
    );
  }
}

class _Intro extends StatelessWidget {
  final AppLocalizations? l;
  const _Intro({required this.l});

  @override
  Widget build(BuildContext context) {
    return HeroCard(
      padding: const EdgeInsets.all(18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: AppColors.cream.withValues(alpha: .1),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.credit_card_rounded,
                color: AppColors.greenMint, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l?.tr('stripe_connect.intro_title') ??
                      'Paiements par carte (Stripe)',
                  style: AppText.body(16,
                      w: FontWeight.w800, c: AppColors.cream),
                ),
                const SizedBox(height: 4),
                Text(
                  l?.tr('stripe_connect.intro_body') ??
                      'Connectez Stripe Express pour accepter les paiements par carte '
                          '(acomptes ou paiement total) lors des réservations et sur '
                          'la boutique. Les fonds sont versés directement sur votre '
                          'compte bancaire.',
                  style: AppText.body(13,
                      c: AppColors.cream.withValues(alpha: .8), h: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 3-step progress: Not connected → Configuration in progress → Active.
class _Steps extends StatelessWidget {
  final AppLocalizations? l;
  final int step;
  const _Steps({required this.l, required this.step});

  @override
  Widget build(BuildContext context) {
    final labels = [
      l?.tr('stripe_connect.status_not_connected') ?? 'Non connecté',
      l?.tr('stripe_connect.status_pending') ?? 'Configuration en cours',
      l?.tr('stripe_connect.status_active') ?? 'Actif',
    ];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < labels.length; i++)
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(right: i < labels.length - 1 ? 6 : 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    height: 5,
                    decoration: BoxDecoration(
                      color: i <= step ? AppColors.green : AppColors.border,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    labels[i],
                    maxLines: 2,
                    style: AppText.body(10.5,
                        w: FontWeight.w700,
                        c: i == step
                            ? AppColors.greenDeep
                            : AppColors.textDisabled),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Shown instead of the Stripe flow when the salon has no location yet.
class _LocationGate extends StatelessWidget {
  final SalonModel salon;
  const _LocationGate({required this.salon});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AppCard(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: const BoxDecoration(
              color: AppColors.redBg,
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.location_on_outlined,
                color: AppColors.redFg, size: 28),
          ),
          const SizedBox(height: 14),
          Text(
            l?.tr('stripe_connect.location_gate_title') ??
                'Ajoutez d\'abord la localisation de votre salon',
            textAlign: TextAlign.center,
            style: AppText.body(17, w: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Text(
            l?.tr('stripe_connect.location_gate_body') ??
                'Les paiements par carte nécessitent la position et le pays de votre salon. Renseignez votre localisation, puis revenez ici pour connecter Stripe.',
            textAlign: TextAlign.center,
            style: AppText.body(13.5, c: AppColors.textMuted, h: 1.5),
          ),
          const SizedBox(height: 20),
          PrimaryButton(
            l?.tr('owner_setup_location_title') ??
                'Ajoutez la localisation de votre salon',
            icon: Icons.add_location_alt_outlined,
            height: 50,
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) => OwnerSetLocationScreen(salon: salon)),
            ),
          ),
        ],
      ),
    );
  }
}

class _SupportHelpCard extends StatelessWidget {
  final AppLocalizations? l;
  final VoidCallback onContact;
  const _SupportHelpCard({required this.l, required this.onContact});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const IconTile(Icons.support_agent_rounded,
                  bg: AppColors.greenLight, fg: AppColors.greenOk, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l?.tr('stripe_connect.support_title') ??
                          'Besoin d\'aide pour la configuration ?',
                      style: AppText.body(14.5, w: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l?.tr('stripe_connect.support_body') ??
                          'Si vous souhaitez de l\'aide pour configurer les paiements '
                              'par carte sur votre salon, notre équipe vous accompagne sur '
                              'WhatsApp.',
                      style: AppText.body(12.5, c: AppColors.textMuted, h: 1.45),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          PrimaryButton(
            l?.tr('stripe_connect.support_cta') ?? 'Contacter le support',
            icon: Icons.chat_bubble_outline,
            color: AppColors.whatsapp,
            height: 46,
            onTap: onContact,
          ),
        ],
      ),
    );
  }
}

/// Primary CTA that shows a spinner (and is disabled) while [busy].
class _CtaButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool busy;
  final VoidCallback onTap;
  final double height;
  const _CtaButton({
    required this.label,
    required this.busy,
    required this.onTap,
    this.icon,
    this.height = 44,
  });

  @override
  Widget build(BuildContext context) {
    if (!busy) {
      return PrimaryButton(label, icon: icon, height: height, onTap: onTap);
    }
    return Container(
      height: height,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.green.withValues(alpha: .55),
        borderRadius: BorderRadius.circular(height / 2),
      ),
      child: const SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  final AppLocalizations? l;
  final String? accountId;
  final bool detailsSubmitted;
  final bool chargesEnabled;
  final bool payoutsEnabled;
  final String? disabledReason;
  final List<String> requirementsDue;
  final bool busy;
  final VoidCallback onOnboard;
  final VoidCallback onRefresh;

  const _StatusCard({
    required this.l,
    required this.accountId,
    required this.detailsSubmitted,
    required this.chargesEnabled,
    required this.payoutsEnabled,
    required this.disabledReason,
    required this.requirementsDue,
    required this.busy,
    required this.onOnboard,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final notConnected = accountId == null;
    final fullyOk = chargesEnabled && payoutsEnabled;
    final inProgress =
        accountId != null && (!chargesEnabled || !payoutsEnabled);

    Color bg;
    Color fg;
    IconData icon;
    String statusTitle;
    String statusSubtitle;
    if (notConnected) {
      bg = AppColors.beige;
      fg = AppColors.textMuted;
      icon = Icons.link_off_rounded;
      statusTitle = l?.tr('stripe_connect.status_not_connected') ??
          'Non connecté';
      statusSubtitle = l?.tr('stripe_connect.status_not_connected_sub') ??
          'Connectez Stripe Express pour activer les paiements.';
    } else if (fullyOk) {
      bg = AppColors.greenLight;
      fg = AppColors.greenOk;
      icon = Icons.check_rounded;
      statusTitle = l?.tr('stripe_connect.status_active') ?? 'Actif';
      statusSubtitle = l?.tr('stripe_connect.status_active_sub') ??
          'Vous pouvez accepter les paiements par carte.';
    } else {
      bg = AppColors.amberBg;
      fg = AppColors.amberFg;
      icon = Icons.schedule_rounded;
      statusTitle = l?.tr('stripe_connect.status_pending') ??
          'Configuration en cours';
      statusSubtitle = disabledReason != null
          ? _translateDisabledReason(disabledReason!, l)
          : (l?.tr('stripe_connect.status_pending_sub') ??
              'Complétez les informations demandées par Stripe.');
    }

    final onboardLabel = notConnected
        ? (l?.tr('stripe_connect.connect') ??
            'Créer un compte Stripe Express')
        : (l?.tr('stripe_connect.continue_onboarding') ??
            'Continuer la configuration');

    return AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                child: Icon(icon, color: fg),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(statusTitle,
                        style: AppText.body(16, w: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(statusSubtitle,
                        style: AppText.body(12.5,
                            c: AppColors.textMuted, h: 1.35)),
                  ],
                ),
              ),
            ],
          ),
          if (inProgress && requirementsDue.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.amberBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l?.tr('stripe_connect.requirements_label') ??
                        'À fournir :',
                    style: AppText.body(12,
                        w: FontWeight.w700, c: AppColors.amberFg),
                  ),
                  const SizedBox(height: 4),
                  ...requirementsDue.take(6).map((r) => Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          '• ${_translateRequirement(r, l)}',
                          style: AppText.body(12, c: AppColors.amberFg),
                        ),
                      )),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          if (notConnected)
            _CtaButton(
              label: onboardLabel,
              icon: Icons.open_in_new_rounded,
              busy: busy,
              onTap: onOnboard,
              height: 48,
            )
          else
            Row(
              children: [
                Expanded(
                  child: SoftButton(
                    l?.tr('stripe_connect.refresh') ?? 'Actualiser',
                    icon: Icons.refresh_rounded,
                    height: 44,
                    onTap: busy ? null : onRefresh,
                  ),
                ),
                if (!fullyOk) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: _CtaButton(
                      label: onboardLabel,
                      icon: Icons.open_in_new_rounded,
                      busy: busy,
                      onTap: onOnboard,
                    ),
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

class _FeesNote extends StatelessWidget {
  final AppLocalizations? l;
  final String plan;
  const _FeesNote({required this.l, required this.plan});

  @override
  Widget build(BuildContext context) {
    // Rates are all-inclusive (Stripe fees included) and spelled out in the
    // copy itself. `{rate}` is still substituted for any older translation
    // that carries the placeholder.
    final ratePct = plan == 'business'
        ? '6'
        : plan == 'essentiel'
            ? '8'
            : '10';
    const tplFr = 'Frais par paiement carte, frais bancaires Stripe inclus : '
        '10 % sur Free, 8 % sur Essentiel, 6 % sur Business, + un petit '
        'montant fixe (≈ 0,30 \$). Rien d\'autre n\'est prélevé.';
    final raw = l?.tr('stripe_connect.fees_note') ?? tplFr;
    final text = raw == 'stripe_connect.fees_note' ? tplFr : raw;
    return InfoBox(
      icon: Icons.payments_outlined,
      text: text.replaceAll('{rate}', ratePct),
    );
  }
}

class _CartDepositCard extends StatefulWidget {
  final AppLocalizations? l;
  final String salonId;
  final String currency;
  final double initialThreshold;
  final double initialAmount;
  const _CartDepositCard({
    required this.l,
    required this.salonId,
    required this.currency,
    required this.initialThreshold,
    required this.initialAmount,
  });

  @override
  State<_CartDepositCard> createState() => _CartDepositCardState();
}

class _CartDepositCardState extends State<_CartDepositCard> {
  late final TextEditingController _thresholdCtrl;
  late final TextEditingController _amountCtrl;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _thresholdCtrl = TextEditingController(
      text: widget.initialThreshold > 0
          ? widget.initialThreshold.toStringAsFixed(0)
          : '',
    );
    _amountCtrl = TextEditingController(
      text: widget.initialAmount > 0
          ? widget.initialAmount.toStringAsFixed(0)
          : '',
    );
  }

  @override
  void dispose() {
    _thresholdCtrl.dispose();
    _amountCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l = widget.l;
    final threshold = double.tryParse(_thresholdCtrl.text.trim()) ?? 0;
    final amount = double.tryParse(_amountCtrl.text.trim()) ?? 0;
    // Either both set (enable policy) or both empty/0 (disable). Reject the
    // half-configured case so the cart-deposit fallback can't fire by accident.
    final bothSet = threshold > 0 && amount > 0;
    final bothCleared = threshold == 0 && amount == 0;
    if (!bothSet && !bothCleared) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(l?.tr('stripe_connect.cart_deposit.invalid') ??
            'Renseigne le seuil ET l\'acompte, ou laisse les deux vides pour désactiver.'),
        backgroundColor: Colors.redAccent,
      ));
      return;
    }
    if (bothSet && amount > threshold) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(l?.tr('stripe_connect.cart_deposit.amount_over_threshold') ??
            'L\'acompte ne peut pas dépasser le seuil.'),
        backgroundColor: Colors.redAccent,
      ));
      return;
    }
    setState(() => _saving = true);
    try {
      await FirebaseFirestore.instance
          .collection('salons')
          .doc(widget.salonId)
          .update({
        'cartDepositThreshold': threshold,
        'cartDepositAmount': amount,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(l?.tr('stripe_connect.cart_deposit.saved') ??
              'Politique d\'acompte enregistrée.'),
        ));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)?.tr('common_error_retry') ?? 'Une erreur est survenue. Réessayez.'), backgroundColor: Colors.redAccent),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.l;
    final symbol = CurrencyHelper.symbol(widget.currency);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const IconTile(Icons.shopping_bag_outlined,
                  bg: AppColors.greenLight, fg: AppColors.greenOk, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  l?.tr('stripe_connect.cart_deposit.title') ??
                      'Politique d\'acompte panier',
                  style: AppText.body(15, w: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            l?.tr('stripe_connect.cart_deposit.subtitle') ??
                'Acompte fixe demandé si le total de la réservation atteint le seuil. Laisse vide pour désactiver.',
            style: AppText.body(12.5, c: AppColors.textMuted, h: 1.35),
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: AppField(
                  label: (l?.tr('stripe_connect.cart_deposit.threshold_label') ??
                          'Seuil ({symbol})')
                      .replaceAll('{symbol}', symbol),
                  controller: _thresholdCtrl,
                  keyboard: TextInputType.number,
                  hint: '500',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AppField(
                  label: (l?.tr('stripe_connect.cart_deposit.amount_label') ??
                          'Acompte ({symbol})')
                      .replaceAll('{symbol}', symbol),
                  controller: _amountCtrl,
                  keyboard: TextInputType.number,
                  hint: '100',
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _CtaButton(
            label: l?.tr('stripe_connect.cart_deposit.save') ?? 'Enregistrer',
            busy: _saving,
            onTap: _save,
          ),
        ],
      ),
    );
  }
}


class _NoShowDepositCard extends StatefulWidget {
  final AppLocalizations? l;
  final String salonId;
  final double initialRate;
  const _NoShowDepositCard({
    required this.l,
    required this.salonId,
    required this.initialRate,
  });

  @override
  State<_NoShowDepositCard> createState() => _NoShowDepositCardState();
}

class _NoShowDepositCardState extends State<_NoShowDepositCard> {
  late bool _enabled = widget.initialRate > 0;
  late final TextEditingController _rateCtrl = TextEditingController(
      text: widget.initialRate > 0
          ? widget.initialRate.toStringAsFixed(0)
          : '10');
  bool _saving = false;

  @override
  void dispose() {
    _rateCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l = widget.l;
    final raw = _rateCtrl.text.trim();
    final rate = double.tryParse(raw.replaceAll(',', '.')) ?? 0;
    if (_enabled && (rate <= 0 || rate > 100)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(l?.tr('no_show_deposit.invalid_rate') ??
            'Le pourcentage doit être entre 1 et 100.'),
      ));
      return;
    }
    setState(() => _saving = true);
    try {
      await FirebaseFirestore.instance
          .collection('salons')
          .doc(widget.salonId)
          .update({'noShowDepositRate': _enabled ? rate : 0});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        backgroundColor: const Color(0xFF16A34A),
        content: Text(l?.tr('common_saved') ?? 'Enregistré ✅'),
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${l?.tr('common_error_short') ?? 'Erreur'}: $e'),
      ));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.l;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const IconTile(Icons.warning_amber_rounded,
                  bg: AppColors.amberBg, fg: AppColors.amberFg, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  l?.tr('no_show_deposit.title') ??
                      'Acompte clients à risque',
                  style: AppText.body(15, w: FontWeight.w700),
                ),
              ),
              AppToggle(
                value: _enabled,
                onChanged: (v) => setState(() => _enabled = v),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            l?.tr('no_show_deposit.body') ??
                'Un acompte est demandé aux clients identifiés comme risqués (taux d\'annulation élevé), même sur des prestations sans acompte. Si la prestation a déjà un %, on garde le plus grand.',
            style: AppText.body(12.5, c: AppColors.textMuted, h: 1.45),
          ),
          if (_enabled) ...[
            const SizedBox(height: 14),
            FieldLabel(
                l?.tr('no_show_deposit.rate_label') ?? 'Pourcentage (%)'),
            TextField(
              controller: _rateCtrl,
              keyboardType: TextInputType.number,
              style: AppText.body(14.5, w: FontWeight.w600),
              // Digits 0-9 only, then a custom formatter clamps to [0, 100].
              // Pasting "150" or typing "999" is auto-truncated to 100.
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(3),
                TextInputFormatter.withFunction((old, fresh) {
                  if (fresh.text.isEmpty) return fresh;
                  final n = int.tryParse(fresh.text);
                  if (n == null) return old;
                  if (n > 100) {
                    return const TextEditingValue(
                      text: '100',
                      selection: TextSelection.collapsed(offset: 3),
                    );
                  }
                  return fresh;
                }),
              ],
              decoration: const InputDecoration(
                hintText: '10',
                suffixText: '%',
                fillColor: Colors.white,
              ),
            ),
          ],
          const SizedBox(height: 14),
          _CtaButton(
            label: l?.tr('common_save') ?? 'Enregistrer',
            busy: _saving,
            onTap: _save,
          ),
        ],
      ),
    );
  }
}
