import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;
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

/// `l.tr` returns the key itself when it is missing → fall back to French.
String _t(AppLocalizations? l, String key, String fr) {
  final v = l?.tr(key);
  return (v == null || v == key) ? fr : v;
}

const String _kSupportWhatsapp = '212663322420';
const String _kSupportMessage =
    'Bonjour, je souhaite recevoir de l\'aide pour configurer les paiements '
    'par carte sur mon salon.';

Future<void> _contactSupport(BuildContext context) async {
  final l = AppLocalizations.of(context);
  final url = Uri.parse(
      'https://wa.me/$_kSupportWhatsapp?text=${Uri.encodeComponent(l?.tr('stripe_connect.support_message') ?? _kSupportMessage)}');
  final ok = await launchUrl(url, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(AppLocalizations.of(context)?.tr('common_whatsapp_open_error') ?? "Impossible d'ouvrir WhatsApp.")),
    );
  }
}

/// The 8 states of the screen (Claude Design « Paiements par carte »).
/// 1-4 = single 720 px column, 5-8 = « active » layout (money + settings).
enum _PcState {
  // (1. location missing = gate in OwnerStripeConnectScreen, before _Body)
  notConnected, // no Stripe account yet
  onboarding, // stripeConnect.state == incomplete
  inReview, // pending — Stripe is verifying
  actionRequired, // active, document due before stripeConnect.deadline
  bankRejected, // bank details refused → payouts paused
  suspended, // charges disabled by Stripe
  active, // complete
}

bool _isActiveLayout(_PcState s) => const {
      _PcState.actionRequired,
      _PcState.bankRejected,
      _PcState.suspended,
      _PcState.active,
    }.contains(s);

/// Maps `salons/{uid}.stripeConnect` to a screen state. `state` is mirrored
/// server-side from Stripe; old docs without it are derived from the flags.
_PcState _deriveState(Map<String, dynamic> connect) {
  final accountId = connect['accountId'] as String?;
  if (accountId == null || accountId.isEmpty) return _PcState.notConnected;
  switch (connect['state']) {
    case 'incomplete':
      return _PcState.onboarding;
    case 'pending':
      return _PcState.inReview;
    case 'action_required':
      return _PcState.actionRequired;
    case 'bank_rejected':
      return _PcState.bankRejected;
    case 'suspended':
      return _PcState.suspended;
    case 'complete':
      return _PcState.active;
  }
  return connect['chargesEnabled'] == true && connect['payoutsEnabled'] == true
      ? _PcState.active
      : _PcState.onboarding;
}

/// Stripe Connect Express management screen for owners.
///
/// Streams `salons/{uid}.stripeConnect.*` from Firestore (no model coupling
/// — Connect data is billing-only and stays local to this screen). Calls
/// callable CFs `createConnectOnboardingLink` / `getConnectAccountStatus` /
/// `createConnectDashboardLink` / `salonPayoutStatus`.
class OwnerStripeConnectScreen extends ConsumerWidget {
  const OwnerStripeConnectScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final salonAsync = ref.watch(ownerSalonProvider);

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: salonAsync.when(
          data: (salon) {
            if (salon == null) {
              return const _Frame(child: _Spinner());
            }
            // Gate: Stripe Connect onboarding needs the salon's country (which
            // decides the account model: direct card_payments vs recipient).
            // The country comes from the salon location, so require it first.
            if (salon.latitude == null || salon.longitude == null) {
              return _Frame(
                child: _gap([
                  _LocationGate(salon: salon),
                  _FeesCard(plan: salon.plan, white: true),
                  _HelpCard(onContact: () => _contactSupport(context)),
                ]),
              );
            }
            return _Body(
              salonId: salon.id,
              plan: salon.plan,
              currency: salon.currency,
            );
          },
          loading: () => const _Frame(child: _Spinner()),
          error: (e, _) => _Frame(child: Center(child: Text('$e', style: AppText.muted()))),
        ),
      ),
    );
  }
}

/// Page frame. Phone / tablet: title + scroll (pull to refresh when
/// [onRefresh] is set). Web dashboard: DeskHeader + 720 px column, or 860 px
/// for the active layout (2 columns, built by the caller).
class _Frame extends StatelessWidget {
  final Widget child;
  final bool active;
  final Widget? deskAction;
  final Future<void> Function()? onRefresh;
  const _Frame({
    required this.child,
    this.active = false,
    this.deskAction,
    this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    // Embedded in the tablet sidebar shell (root route) → no back button.
    final canPop = Navigator.of(context).canPop();
    final titleText = l?.tr('stripe_connect.title') ?? 'Paiements par carte';
    final onBack = canPop ? () => Navigator.maybePop(context) : null;

    if (isWideLayout(context)) {
      return DeskPage(
        maxWidth: active ? 860 : 720,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DeskHeader(
              titleText,
              subtitle: _t(l, 'pcard_subtitle', 'Encaissez vos clients par carte avec Stripe'),
              onBack: onBack,
              actions: [?deskAction],
            ),
            const SizedBox(height: 16),
            child,
          ],
        ),
      );
    }
    final scroll = SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      child: MaxWidth(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ScreenTitle(titleText, onBack: onBack),
            const SizedBox(height: 16),
            child,
          ],
        ),
      ),
    );
    if (onRefresh == null) return scroll;
    return RefreshIndicator(color: AppColors.green, onRefresh: onRefresh!, child: scroll);
  }
}

Widget _gap(List<Widget> w, [double g = 16]) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < w.length; i++) ...[if (i > 0) SizedBox(height: g), w[i]]
      ],
    );

/// Amounts and percentages: always LTR, even in Arabic.
Widget _ltr(String text, TextStyle style) => Directionality(
      textDirection: TextDirection.ltr,
      child: Text(text, style: style),
    );

/// Uppercase section label of the cards (« PAIEMENT PAR CARTE »).
Widget _label(String text, {Color c = AppColors.green}) =>
    Text(text.toUpperCase(), style: AppText.label(c: c));

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(child: CircularProgressIndicator(color: AppColors.green)),
      );
}

// ───────────────────────── Payouts (salonPayoutStatus) ─────────────────────────

// Stripe minor units: zero- and three-decimal currencies (everything else /100).
const _kZeroDecimal = {
  'bif', 'clp', 'djf', 'gnf', 'jpy', 'kmf', 'krw', 'mga', 'pyg', 'rwf', 'ugx',
  'vnd', 'vuv', 'xaf', 'xof', 'xpf',
};
const _kThreeDecimal = {'bhd', 'jod', 'kwd', 'omr', 'tnd'};

String _formatMinor(num minor, String currency) {
  final c = currency.toLowerCase();
  final div = _kZeroDecimal.contains(c) ? 1 : (_kThreeDecimal.contains(c) ? 1000 : 100);
  final major = minor / div;
  final code = c.toUpperCase();
  // CurrencyHelper falls back to MAD for unknown codes → print the code.
  final known = CurrencyHelper.allCurrencies.any((o) => o.code == code);
  return known
      ? CurrencyHelper.format(major.toDouble(), code)
      : '${major.toStringAsFixed(div == 1 ? 0 : 2)} $code';
}

class _PayoutLine {
  final num amount;
  final String currency;
  final DateTime? arrival;
  const _PayoutLine(this.amount, this.currency, this.arrival);

  static _PayoutLine? parse(dynamic raw) {
    if (raw is! Map) return null;
    final amount = raw['amount'];
    final currency = raw['currency'];
    if (amount is! num || currency is! String) return null;
    final arrival = raw['arrival'];
    return _PayoutLine(
      amount,
      currency,
      // Stripe arrival_date = midnight UTC of the arrival day → keep it UTC
      // so the displayed day does not shift with the device timezone.
      arrival is num
          ? DateTime.fromMillisecondsSinceEpoch(arrival.toInt() * 1000, isUtc: true)
          : null,
    );
  }
}

class _Payouts {
  final List<_PayoutLine> pending;
  final _PayoutLine? next;
  final _PayoutLine? last;
  final bool firstPayout;
  final String? interval; // daily | weekly | monthly | manual | null
  final String? weeklyAnchor; // monday..sunday

  const _Payouts({
    required this.pending,
    this.next,
    this.last,
    this.firstPayout = false,
    this.interval,
    this.weeklyAnchor,
  });

  static _Payouts parse(Map raw) {
    final pendingRaw = raw['pending'];
    return _Payouts(
      pending: pendingRaw is List
          ? pendingRaw.map(_PayoutLine.parse).whereType<_PayoutLine>().toList()
          : const [],
      next: _PayoutLine.parse(raw['next']),
      last: _PayoutLine.parse(raw['last']),
      firstPayout: raw['firstPayout'] == true,
      interval: raw['interval'] as String?,
      weeklyAnchor: raw['weeklyAnchor'] as String?,
    );
  }
}

// ───────────────────────── Body ─────────────────────────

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
  // Which Stripe-dashboard button is waiting for its login link
  // ('header' | 'account' | 'banner'), null when none.
  String? _dashBusy;
  // Payout summary read at Stripe (active layout only). null while loading
  // or on error → only the Stripe account row is shown, no invented numbers.
  _Payouts? _payouts;
  bool _payoutsRequested = false;
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _salonStream =
      FirebaseFirestore.instance.collection('salons').doc(widget.salonId).snapshots();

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

  Future<void> _loadPayouts() async {
    try {
      final res = await FirebaseFunctions.instance
          .httpsCallable('salonPayoutStatus')
          .call();
      final data = res.data;
      if (mounted) {
        setState(() => _payouts = data is Map ? _Payouts.parse(data) : null);
      }
    } catch (_) {
      // Non-fatal: the money card stays hidden (design: no invented numbers).
      if (mounted) setState(() => _payouts = null);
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

  /// One-time login link to the salon's own Stripe Express dashboard
  /// (payouts, IBAN, statements, documents).
  Future<void> _openDashboard(String source) async {
    if (_dashBusy != null) return;
    final l = AppLocalizations.of(context);
    setState(() => _dashBusy = source);
    try {
      final res = await FirebaseFunctions.instance
          .httpsCallable('createConnectDashboardLink')
          .call();
      final url = (res.data as Map?)?['url'] as String?;
      if (url == null || url.isEmpty) throw Exception('No URL returned');
      final ok = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
        webOnlyWindowName: kIsWeb ? '_blank' : null,
      );
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(l?.tr('stripe_connect.launch_failed') ?? 'Impossible d\'ouvrir Stripe.'),
        ));
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_t(l, 'pcard_dashboard_error',
            'Impossible d\'ouvrir votre espace Stripe. Réessayez.')),
        backgroundColor: Colors.redAccent,
      ));
    } finally {
      if (mounted) setState(() => _dashBusy = null);
    }
  }

  Future<void> _refresh() async {
    final l = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      await FirebaseFunctions.instance
          .httpsCallable('getConnectAccountStatus')
          .call();
      if (_payoutsRequested) await _loadPayouts();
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

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _salonStream,
      builder: (context, snap) {
        if (!snap.hasData) {
          return const _Frame(child: _Spinner());
        }
        final data = snap.data?.data() ?? {};
        final raw = data['stripeConnect'];
        final connect = raw is Map
            ? Map<String, dynamic>.from(raw)
            : <String, dynamic>{};
        final state = _deriveState(connect);
        if (!_isActiveLayout(state)) {
          return _Frame(onRefresh: _refresh, child: _preActive(state, connect));
        }
        // Active layout: read the payout summary at Stripe once.
        if (!_payoutsRequested) {
          _payoutsRequested = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _loadPayouts();
          });
        }
        return _active(state, connect, data);
      },
    );
  }

  // ── States 2 to 4 (state 1 = location gate, outer screen) ──
  Widget _preActive(_PcState state, Map<String, dynamic> connect) {
    final l = AppLocalizations.of(context);
    final dueRaw = connect['requirementsCurrentlyDue'];
    final due = dueRaw is List
        ? dueRaw.map((e) => e.toString()).toList()
        : <String>[];
    final disabledReason = connect['disabledReason'] as String?;
    return _gap([
      if (state == _PcState.notConnected)
        _IntroHero(busy: _busy, onCreate: _onboard),
      if (state == _PcState.onboarding) ...[
        const _Stepper(current: 1),
        _OnboardingCard(
          // dob.day / dob.month / dob.year share one label → shown once.
          items: due.map((r) => _translateRequirement(r, l)).toSet().toList(),
          disabledReason: disabledReason != null
              ? _translateDisabledReason(disabledReason, l)
              : null,
          busy: _busy,
          onRefresh: _refresh,
          onContinue: _onboard,
        ),
      ],
      if (state == _PcState.inReview) ...[
        const _Stepper(current: 2),
        _InfoCard(
          icon: Icons.schedule_rounded,
          title: _t(l, 'pcard_rev_title', 'Stripe vérifie vos informations'),
          text: _t(l, 'pcard_rev_text',
              'Tout est envoyé. Vous n\'avez rien à faire : Stripe active votre compte dès la fin de la vérification. Actualisez pour voir où ça en est.'),
          action: SoftButton(
            l?.tr('stripe_connect.refresh') ?? 'Actualiser',
            icon: Icons.refresh_rounded,
            height: 44,
            expand: false,
            onTap: _busy ? null : _refresh,
          ),
        ),
      ],
      _FeesCard(plan: widget.plan, white: true),
      _HelpCard(onContact: () => _contactSupport(context)),
    ]);
  }

  // ── States 5 to 8 ──
  Widget _active(_PcState state, Map<String, dynamic> connect, Map<String, dynamic> data) {
    final l = AppLocalizations.of(context);
    final wide = isWideLayout(context);
    final cartThreshold = (data['cartDepositThreshold'] as num?)?.toDouble() ?? 0;
    final cartAmount = (data['cartDepositAmount'] as num?)?.toDouble() ?? 0;
    final noShowRate = (data['noShowDepositRate'] as num?)?.toDouble() ?? 0;
    final deadline = connect['deadline'];

    final left = <Widget>[
      if (_payouts != null)
        _MoneyCard(state: state, payouts: _payouts!, currency: widget.currency),
      _StripeAccountRow(
        busy: _dashBusy == 'account',
        onTap: () => _openDashboard('account'),
      ),
    ];
    final right = <Widget>[
      _CartDepositCard(
        l: l,
        salonId: widget.salonId,
        currency: widget.currency,
        initialThreshold: cartThreshold,
        initialAmount: cartAmount,
      ),
      _NoShowDepositCard(
        l: l,
        salonId: widget.salonId,
        initialRate: noShowRate,
      ),
      _FeesCard(plan: widget.plan),
      _HelpRow(onContact: () => _contactSupport(context)),
    ];
    final banner = _AlertBanner.forState(
      context,
      state,
      deadline: deadline is Timestamp ? deadline.toDate() : null,
      busy: _dashBusy == 'banner',
      onTap: () => _openDashboard('banner'),
    );

    return _Frame(
      active: true,
      onRefresh: _refresh,
      deskAction: _ExtButton(
        label: _t(l, 'pcard_open_stripe', 'Ouvrir mon espace Stripe'),
        busy: _dashBusy == 'header',
        onTap: () => _openDashboard('header'),
      ),
      child: _gap([
        ?banner,
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 11, child: _gap(left)),
              const SizedBox(width: 16),
              Expanded(flex: 9, child: _gap(right)),
            ],
          )
        else
          _gap([...left, ...right]),
      ]),
    );
  }
}

// ───────────────────────── Buttons ─────────────────────────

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

/// Trailing ↗ icon pointing to Stripe (mirrored in RTL).
class _ExtIcon extends StatelessWidget {
  final Color color;
  final double size;
  const _ExtIcon({required this.color, this.size = 16});

  @override
  Widget build(BuildContext context) => Transform.flip(
        flipX: Directionality.of(context) == TextDirection.rtl,
        child: Icon(Icons.north_east_rounded, size: size, color: color),
      );
}

/// Pill button opening Stripe: label + trailing ↗ (DS buttons only take a
/// leading icon), spinner while the login link is created.
class _ExtButton extends StatelessWidget {
  final String label;
  final bool busy;
  final VoidCallback onTap;
  final Color bg;
  final Color fg;
  static const double height = 44;
  const _ExtButton({
    required this.label,
    required this.busy,
    required this.onTap,
    this.bg = AppColors.green,
    this.fg = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(height / 2);
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: busy ? bg.withValues(alpha: .7) : bg,
        borderRadius: r,
        boxShadow: bg == AppColors.green ? AppShadows.cta : null,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: r,
          onTap: busy ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              // No Flexible: the button sits in unbounded Rows (DeskHeader
              // actions) — cap the label width instead.
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body(14, w: FontWeight.w700, c: fg)),
              ),
              const SizedBox(width: 8),
              busy
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                    )
                  : _ExtIcon(color: fg, size: 15),
            ]),
          ),
        ),
      ),
    );
  }
}

// ───────────────────────── States 1 to 4 ─────────────────────────

/// Shown instead of the Stripe flow when the salon has no location yet.
class _LocationGate extends StatelessWidget {
  final SalonModel salon;
  const _LocationGate({required this.salon});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return _InfoCard(
      icon: Icons.location_on_outlined,
      title: l?.tr('stripe_connect.location_gate_title') ??
          'Ajoutez d\'abord la localisation de votre salon',
      text: l?.tr('stripe_connect.location_gate_body') ??
          'Les paiements par carte nécessitent la position et le pays de votre salon. Renseignez votre localisation, puis revenez ici pour connecter Stripe.',
      action: PrimaryButton(
        l?.tr('owner_setup_location_title') ??
            'Ajoutez la localisation de votre salon',
        icon: Icons.add_location_alt_outlined,
        height: 48,
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => OwnerSetLocationScreen(salon: salon)),
        ),
      ),
    );
  }
}

/// White card: blue icon tile, Playfair title, muted text, one action.
class _InfoCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String text;
  final Widget action;
  const _InfoCard({
    required this.icon,
    required this.title,
    required this.text,
    required this.action,
  });

  @override
  Widget build(BuildContext context) => AppCard(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IconTile(icon, bg: AppColors.blueBg, fg: AppColors.blueFg, size: 48, radius: 16),
            const SizedBox(height: 16),
            Text(title, style: AppText.title(22)),
            const SizedBox(height: 6),
            Text(text, style: AppText.body(14, c: AppColors.textMuted, h: 1.45)),
            const SizedBox(height: 16),
            action,
          ],
        ),
      );
}

/// State 2: dark hero selling card payments + create-account CTA.
class _IntroHero extends StatelessWidget {
  final bool busy;
  final VoidCallback onCreate;
  const _IntroHero({required this.busy, required this.onCreate});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final muted = AppColors.cream.withValues(alpha: .72);
    final points = [
      _t(l, 'pcard_none_1', 'Acompte ou paiement total dès la réservation'),
      _t(l, 'pcard_none_2', 'Paiement des achats de la boutique'),
      _t(l, 'pcard_none_3', 'L\'argent arrive sur votre compte Stripe, puis sur votre banque'),
    ];
    return HeroCard(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label(_t(l, 'pcard_none_label', 'Paiement par carte'), c: muted),
          const SizedBox(height: 14),
          Text(_t(l, 'pcard_none_title', 'Encaissez vos clients par carte'),
              style: AppText.title(26).copyWith(color: Colors.white)),
          const SizedBox(height: 16),
          for (final p in points)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 20,
                    height: 20,
                    margin: const EdgeInsets.only(top: 1),
                    decoration: const BoxDecoration(color: AppColors.green, shape: BoxShape.circle),
                    child: const Icon(Icons.check_rounded, size: 12, color: Colors.white),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(p, style: AppText.body(14, c: AppColors.cream.withValues(alpha: .92), h: 1.45)),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          _CtaButton(
            label: l?.tr('stripe_connect.connect') ?? 'Créer un compte Stripe Express',
            icon: Icons.open_in_new_rounded,
            busy: busy,
            onTap: onCreate,
            height: 48,
          ),
          const SizedBox(height: 8),
          Text(_t(l, 'pcard_none_foot', 'Vous serez redirigé vers Stripe pour créer votre compte.'),
              style: AppText.body(12, c: muted)),
        ],
      ),
    );
  }
}

/// Numbered 3-step track (done = filled green dot with a check).
/// [dark] = on the hero money card.
class _StepRow extends StatelessWidget {
  final List<String> labels;
  final int current;
  final bool dark;
  const _StepRow({required this.labels, required this.current, this.dark = false});

  @override
  Widget build(BuildContext context) {
    final mute = dark ? Colors.white24 : AppColors.border;
    final heroMuted = AppColors.cream.withValues(alpha: .72);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < labels.length; i++)
          Expanded(
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 2,
                        color: i == 0 ? Colors.transparent : (i <= current ? AppColors.green : mute),
                      ),
                    ),
                    Container(
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: i < current
                            ? AppColors.green
                            : (dark ? AppColors.greenDark : Colors.white),
                        shape: BoxShape.circle,
                        border: Border.all(color: i <= current ? AppColors.green : mute, width: 2),
                      ),
                      child: i < current
                          ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
                          : Text(
                              '${i + 1}',
                              style: AppText.body(12,
                                  w: FontWeight.w700,
                                  c: dark
                                      ? heroMuted
                                      : (i == current ? AppColors.green : AppColors.textMuted)),
                            ),
                    ),
                    Expanded(
                      child: Container(
                        height: 2,
                        color: i == labels.length - 1
                            ? Colors.transparent
                            : (i < current ? AppColors.green : mute),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  labels[i],
                  textAlign: TextAlign.center,
                  style: AppText.body(dark ? 12 : 13,
                      w: FontWeight.w600,
                      c: dark
                          ? (i <= current ? Colors.white : heroMuted)
                          : (i <= current ? AppColors.greenDark : AppColors.textMuted)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// States 3-4: Not connected → Configuration → Active.
class _Stepper extends StatelessWidget {
  final int current;
  const _Stepper({required this.current});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AppCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label(_t(l, 'pcard_steps_label', 'Votre compte Stripe')),
          const SizedBox(height: 16),
          _StepRow(
            labels: [
              l?.tr('stripe_connect.status_not_connected') ?? 'Non connecté',
              l?.tr('stripe_connect.status_pending') ?? 'Configuration en cours',
              l?.tr('stripe_connect.status_active') ?? 'Actif',
            ],
            current: current,
          ),
        ],
      ),
    );
  }
}

/// State 3: what Stripe still needs + refresh / continue onboarding.
class _OnboardingCard extends StatelessWidget {
  final List<String> items;
  final String? disabledReason;
  final bool busy;
  final VoidCallback onRefresh;
  final VoidCallback onContinue;
  const _OnboardingCard({
    required this.items,
    required this.disabledReason,
    required this.busy,
    required this.onRefresh,
    required this.onContinue,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AppCard(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(_t(l, 'pcard_ob_title', 'Il reste des informations à fournir'),
              style: AppText.title(22)),
          const SizedBox(height: 6),
          Text(
            _t(l, 'pcard_ob_text', 'Stripe en a besoin pour activer les paiements par carte.'),
            style: AppText.body(14, c: AppColors.textMuted, h: 1.45),
          ),
          if (disabledReason != null) ...[
            const SizedBox(height: 6),
            Text(disabledReason!,
                style: AppText.body(12.5, w: FontWeight.w600, c: AppColors.amberFg, h: 1.4)),
          ],
          if (items.isNotEmpty) ...[
            const SizedBox(height: 18),
            _label(_t(l, 'pcard_to_provide', 'À fournir')),
            const SizedBox(height: 4),
            for (final it in items.take(8))
              Container(
                padding: const EdgeInsets.symmetric(vertical: 11),
                decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: AppColors.divider)),
                ),
                child: Row(
                  children: [
                    Expanded(child: Text(it, style: AppText.body(14))),
                    const SizedBox(width: 8),
                    Pill(_t(l, 'pcard_missing', 'Manquant'),
                        bg: AppColors.amberBg, fg: AppColors.amberFg),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 18),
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
              const SizedBox(width: 8),
              Expanded(
                child: _CtaButton(
                  label: l?.tr('stripe_connect.continue_onboarding') ??
                      'Continuer la configuration',
                  icon: Icons.open_in_new_rounded,
                  busy: busy,
                  onTap: onContinue,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Beige help card (states 1-4): WhatsApp support.
class _HelpCard extends StatelessWidget {
  final VoidCallback onContact;
  const _HelpCard({required this.onContact});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AppCard(
      color: AppColors.beige,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_t(l, 'pcard_help_title', 'Besoin d\'aide ?'), style: AppText.title(19)),
          const SizedBox(height: 4),
          Text(
            _t(l, 'pcard_help_text',
                'Une question sur Stripe ou sur la configuration ? Notre équipe vous répond sur WhatsApp.'),
            style: AppText.body(13, c: AppColors.textMuted, h: 1.45),
          ),
          const SizedBox(height: 14),
          PrimaryButton(
            l?.tr('stripe_connect.support_cta') ?? 'Contacter le support',
            icon: Icons.chat_bubble_outline,
            color: AppColors.whatsapp,
            height: 44,
            expand: false,
            onTap: onContact,
          ),
        ],
      ),
    );
  }
}

/// Discreet help line (active layout).
class _HelpRow extends StatelessWidget {
  final VoidCallback onContact;
  const _HelpRow({required this.onContact});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(_t(l, 'pcard_help_title', 'Besoin d\'aide ?'),
                style: AppText.body(14, w: FontWeight.w600)),
          ),
          const SizedBox(width: 8),
          PrimaryButton(
            l?.tr('stripe_connect.support_cta') ?? 'Contacter le support',
            icon: Icons.chat_bubble_outline,
            color: AppColors.whatsapp,
            height: 38,
            expand: false,
            onTap: onContact,
          ),
        ],
      ),
    );
  }
}

/// Plan rates (all-inclusive, Stripe fees included) + small fixed amount.
class _FeesCard extends StatelessWidget {
  final String plan;
  /// true = white card (states 1-4), false = beige (active layout).
  final bool white;
  const _FeesCard({required this.plan, this.white = false});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final plans = [
      ('free', l?.tr('plan.free') ?? 'Free', '10 %'),
      ('essentiel', l?.tr('plan.essential') ?? 'Essentiel', '8 %'),
      ('business', l?.tr('plan.business') ?? 'Business', '6 %'),
    ];
    return AppCard(
      color: white ? AppColors.white : AppColors.beige,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label(_t(l, 'pcard_fees_label', 'Frais')),
          const SizedBox(height: 6),
          for (final p in plans)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: white ? AppColors.divider : AppColors.border),
                ),
              ),
              child: Row(
                children: [
                  Text(p.$2, style: AppText.body(14)),
                  if (p.$1 == plan) ...[
                    const SizedBox(width: 8),
                    Pill(_t(l, 'pcard_your_plan', 'Votre plan'),
                        bg: AppColors.greenLight, fg: AppColors.greenOk),
                  ],
                  const Spacer(),
                  _ltr(p.$3, AppText.body(14, w: FontWeight.w700, c: AppColors.greenDark)),
                ],
              ),
            ),
          const SizedBox(height: 10),
          Text(
            _t(l, 'pcard_fees_note',
                'Frais bancaires Stripe inclus, + petit fixe ≈ 0,30 \$ par paiement. Rien d\'autre n\'est prélevé.'),
            style: AppText.body(12, c: AppColors.textMuted, h: 1.45),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────── States 5 to 8 ─────────────────────────

/// Top banner of states 5 (amber), 6 (red) and 7 (strong red).
class _AlertBanner extends StatelessWidget {
  final String title;
  final String text;
  final String cta;
  final Color bg, fg, iconBg, btnBg, btnFg;
  final bool busy;
  final VoidCallback onTap;
  const _AlertBanner({
    required this.title,
    required this.text,
    required this.cta,
    required this.bg,
    required this.fg,
    required this.iconBg,
    required this.btnBg,
    required this.btnFg,
    required this.busy,
    required this.onTap,
  });

  static _AlertBanner? forState(
    BuildContext context,
    _PcState state, {
    required DateTime? deadline,
    required bool busy,
    required VoidCallback onTap,
  }) {
    final l = AppLocalizations.of(context);
    switch (state) {
      case _PcState.actionRequired:
        final text = deadline != null
            ? _t(l, 'pcard_banner_action_text',
                    'À fournir avant le {d}, sinon vos virements seront suspendus.')
                .replaceAll('{d}',
                    DateFormat.MMMMd(Localizations.localeOf(context).languageCode).format(deadline))
            : _t(l, 'pcard_banner_action_text_nodate',
                'À fournir au plus vite, sinon vos virements seront suspendus.');
        return _AlertBanner(
          title: _t(l, 'pcard_banner_action_title', 'Stripe attend un document'),
          text: text,
          cta: _t(l, 'pcard_banner_action_cta', 'Mettre à jour sur Stripe'),
          bg: AppColors.amberBg,
          fg: AppColors.amberFg,
          iconBg: const Color(0xFFF4DDB3),
          btnBg: AppColors.amberFg,
          btnFg: Colors.white,
          busy: busy,
          onTap: onTap,
        );
      case _PcState.bankRejected:
        return _AlertBanner(
          title: _t(l, 'pcard_banner_bank_title', 'Vos coordonnées bancaires posent problème'),
          text: _t(l, 'pcard_banner_bank_text',
              'Vos clients peuvent toujours payer par carte, mais l\'argent n\'arrive plus sur votre banque.'),
          cta: _t(l, 'pcard_banner_bank_cta', 'Corriger sur Stripe'),
          bg: AppColors.redBg,
          fg: AppColors.redFg,
          iconBg: const Color(0xFFEFCBC3),
          btnBg: AppColors.redFg,
          btnFg: Colors.white,
          busy: busy,
          onTap: onTap,
        );
      case _PcState.suspended:
        return _AlertBanner(
          title: _t(l, 'pcard_banner_susp_title', 'Paiements par carte suspendus'),
          text: _t(l, 'pcard_banner_susp_text',
              'Stripe a bloqué votre compte : plus aucun client ne peut payer par carte.'),
          cta: _t(l, 'pcard_banner_susp_cta', 'Régler sur Stripe'),
          bg: AppColors.redFg,
          fg: Colors.white,
          iconBg: Colors.white24,
          btnBg: Colors.white,
          btnFg: AppColors.redFg,
          busy: busy,
          onTap: onTap,
        );
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(AppRadius.card)),
        child: Wrap(
          spacing: 16,
          runSpacing: 14,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: iconBg, shape: BoxShape.circle),
                  child: Icon(Icons.warning_amber_rounded, color: fg, size: 20),
                ),
                const SizedBox(width: 14),
                Flexible(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: AppText.body(15, w: FontWeight.w700, c: fg)),
                        const SizedBox(height: 2),
                        Text(text, style: AppText.body(14, c: fg, h: 1.45)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            _ExtButton(label: cta, busy: busy, onTap: onTap, bg: btnBg, fg: btnFg),
          ],
        ),
      );
}

/// Dark hero « Where your money is »: pending balance + next / last payout,
/// all read at Stripe by `salonPayoutStatus`.
class _MoneyCard extends StatelessWidget {
  final _PcState state;
  final _Payouts payouts;
  final String currency; // salon currency, for an empty pending balance
  const _MoneyCard({required this.state, required this.payouts, required this.currency});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final lang = Localizations.localeOf(context).languageCode;
    String fmtDate(DateTime d) => DateFormat.MMMMEEEEd(lang).format(d);
    final p = payouts;
    final heroMuted = AppColors.cream.withValues(alpha: .72);
    final heroText = AppColors.cream.withValues(alpha: .92);
    final paused = state == _PcState.bankRejected || state == _PcState.suspended;

    final pending = p.pending.isEmpty
        ? CurrencyHelper.format(0, currency)
        : p.pending.map((m) => _formatMinor(m.amount, m.currency)).join(' + ');

    final chip = switch (state) {
      _PcState.actionRequired => Pill(_t(l, 'pcard_chip_action', 'Action requise'),
          bg: AppColors.amberBg, fg: AppColors.amberFg),
      _PcState.bankRejected => Pill(_t(l, 'pcard_chip_bank', 'Virements en pause'),
          bg: AppColors.redBg, fg: AppColors.redFg),
      _PcState.suspended => Pill(_t(l, 'pcard_chip_suspended', 'Suspendu'),
          bg: AppColors.redBg, fg: AppColors.redFg),
      _ => Pill(l?.tr('stripe_connect.status_active') ?? 'Actif',
          bg: AppColors.greenLight, fg: AppColors.greenOk),
    };

    String? schedule() {
      switch (p.interval) {
        case 'daily':
          return _t(l, 'pcard_sched_daily', 'Virements quotidiens · rythme réglé sur Stripe');
        case 'weekly':
          const days = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];
          final idx = days.indexOf(p.weeklyAnchor ?? '');
          // 2024-01-01 is a Monday → localized weekday name.
          final day = idx < 0 ? '' : DateFormat.EEEE(lang).format(DateTime(2024, 1, 1 + idx));
          return _t(l, 'pcard_sched_weekly',
                  'Virements hebdomadaires, le {d} · rythme réglé sur Stripe')
              .replaceAll('{d}', day);
        case 'monthly':
          return _t(l, 'pcard_sched_monthly', 'Virements mensuels · rythme réglé sur Stripe');
        default:
          return null; // manual / unknown → no schedule line
      }
    }

    final inner = BoxDecoration(
      color: Colors.white.withValues(alpha: .08),
      borderRadius: BorderRadius.circular(16),
    );

    final Widget detail;
    if (paused) {
      detail = Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: inner,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(_t(l, 'pcard_next_short', 'Prochain virement'),
                      style: AppText.body(14, c: heroText)),
                ),
                Pill(
                  state == _PcState.suspended
                      ? _t(l, 'pcard_suspended_val', 'Suspendu')
                      : _t(l, 'pcard_paused', 'En pause'),
                  bg: AppColors.redBg,
                  fg: AppColors.redFg,
                ),
              ],
            ),
            if (p.last?.arrival != null) ...[
              const SizedBox(height: 4),
              Text(
                '${_t(l, 'pcard_last', 'Dernier virement reçu')} · ${fmtDate(p.last!.arrival!)}',
                style: AppText.body(12, c: heroMuted),
              ),
            ],
          ],
        ),
      );
    } else if (p.firstPayout) {
      detail = Container(
        padding: const EdgeInsets.all(16),
        decoration: inner,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _StepRow(
              labels: [
                _t(l, 'pcard_pay_paid', 'Payé'),
                _t(l, 'pcard_pay_pending', 'En attente'),
                _t(l, 'pcard_pay_sent', 'Envoyé à la banque'),
              ],
              current: 1,
              dark: true,
            ),
            const SizedBox(height: 14),
            Text(
              _t(l, 'pcard_first_note',
                  'Stripe retient le premier virement 7 à 14 jours sur un nouveau compte, c\'est normal.'),
              style: AppText.body(13, c: heroText, h: 1.45),
            ),
          ],
        ),
      );
    } else {
      final hasNext = p.next != null;
      final date = hasNext ? p.next!.arrival : p.last?.arrival;
      final sched = schedule();
      detail = Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: inner,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              children: [
                Text(
                  hasNext
                      ? _t(l, 'pcard_next', 'Prochain virement vers votre banque')
                      : _t(l, 'pcard_last', 'Dernier virement reçu'),
                  style: AppText.body(14, c: heroText),
                ),
                if (date != null)
                  Text(fmtDate(date),
                      style: AppText.body(15, w: FontWeight.w700, c: Colors.white)),
              ],
            ),
            if (sched != null) ...[
              const SizedBox(height: 2),
              Text(sched, style: AppText.body(12, c: heroMuted)),
            ],
          ],
        ),
      );
    }

    return HeroCard(
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: _label(_t(l, 'pcard_money_label', 'Où en est votre argent'), c: heroMuted)),
              chip,
            ],
          ),
          const SizedBox(height: 16),
          Text(_t(l, 'pcard_pending', 'En attente'), style: AppText.body(13, c: heroText)),
          const SizedBox(height: 2),
          _ltr(pending, AppText.display(34, w: FontWeight.w600, c: Colors.white)),
          const SizedBox(height: 16),
          detail,
          const SizedBox(height: 16),
          Text(_t(l, 'pcard_read_from', 'Montants lus chez Stripe'),
              style: AppText.body(11, c: heroMuted)),
        ],
      ),
    );
  }
}

/// « Payout account · Managed on Stripe » → opens the Express dashboard.
class _StripeAccountRow extends StatelessWidget {
  final bool busy;
  final VoidCallback onTap;
  const _StripeAccountRow({required this.busy, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AppCard(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      onTap: busy ? null : onTap,
      child: Row(
        children: [
          const IconTile(Icons.account_balance_outlined,
              bg: AppColors.greenSoft, fg: AppColors.greenOk, size: 42, radius: 14),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(TextSpan(children: [
                  TextSpan(
                    text: _t(l, 'pcard_account', 'Compte de versement'),
                    style: AppText.body(14, w: FontWeight.w700),
                  ),
                  TextSpan(
                    text: ' · ${_t(l, 'pcard_managed', 'Géré sur Stripe')}',
                    style: AppText.body(14, c: AppColors.textMuted),
                  ),
                ])),
                const SizedBox(height: 2),
                Text(_t(l, 'pcard_account_sub', 'Virements, IBAN, relevés, documents'),
                    style: AppText.body(12, c: AppColors.textMuted)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.green),
                )
              : const _ExtIcon(color: AppColors.green, size: 18),
        ],
      ),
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
    Widget suffix() => Padding(
          padding: const EdgeInsetsDirectional.only(end: 12),
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            widthFactor: 1,
            child: _ltr(symbol, AppText.body(13, w: FontWeight.w700, c: AppColors.textMuted)),
          ),
        );
    return AppCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _label(_t(l, 'pcard_cart_label', 'Acompte panier')),
          const SizedBox(height: 2),
          Text(
            _t(l, 'pcard_cart_desc', 'Un acompte est demandé quand le panier dépasse le seuil.'),
            style: AppText.body(13, c: AppColors.textMuted, h: 1.4),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: AppField(
                  label: _t(l, 'pcard_threshold', 'Seuil du panier'),
                  controller: _thresholdCtrl,
                  keyboard: TextInputType.number,
                  hint: '500',
                  suffix: suffix(),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppField(
                  label: _t(l, 'pcard_deposit', 'Montant de l\'acompte'),
                  controller: _amountCtrl,
                  keyboard: TextInputType.number,
                  hint: '100',
                  suffix: suffix(),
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
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: _label(_t(l, 'pcard_noshow_label', 'Acompte anti no-show'))),
              AppToggle(
                value: _enabled,
                onChanged: (v) => setState(() => _enabled = v),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            _t(l, 'pcard_noshow_desc', 'Pourcentage demandé aux clients à risque.'),
            style: AppText.body(13, c: AppColors.textMuted, h: 1.4),
          ),
          if (_enabled) ...[
            const SizedBox(height: 12),
            FieldLabel(_t(l, 'pcard_percent', 'Pourcentage')),
            Directionality(
              textDirection: TextDirection.ltr,
              child: TextField(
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
