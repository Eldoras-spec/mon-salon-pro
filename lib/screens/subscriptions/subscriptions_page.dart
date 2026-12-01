// Liaison des écrans Abonnements (export Claude Design, option A) avec
// Firestore et les Cloud Functions (`functions/src/subscriptions.ts`).
// Les écrans restent purement visuels ; ici : flux de données, état du
// compte Stripe Connect, suggestion « heures creuses », actions.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/sub_ai_strings.dart';
import '../../models/subscription_models.dart';
import '../../utils/currency_helper.dart';
import '../../widgets/proposed_plan.dart';
import '../owner_stripe_connect_screen.dart';
import 'subscriber_detail_screen.dart';
import 'subscription_editor_screen.dart';
import 'subscriptions_screen.dart';

String _money(double amount, String currency) => CurrencyHelper.format(amount, currency);

DateFormatter _dateFmt(BuildContext context) {
  final lang = Localizations.localeOf(context).languageCode;
  return (d) {
    try {
      return DateFormat('d MMM yyyy', lang).format(d);
    } catch (_) {
      return DateFormat('d MMM yyyy', 'fr_FR').format(d);
    }
  };
}

/// État « Paiements par carte » → verrou de publication.
PayoutGate payoutGateOf(Map<String, dynamic> salon) {
  final sc = Map<String, dynamic>.from(salon['stripeConnect'] as Map? ?? const {});
  if ((sc['accountId'] as String?)?.isNotEmpty != true) return PayoutGate.notConnected;
  switch (sc['state']) {
    case 'complete':
      return PayoutGate.active;
    case 'incomplete':
      return PayoutGate.onboarding;
    case 'pending':
      return PayoutGate.inReview;
    case 'action_required':
      return PayoutGate.actionRequired;
    case 'bank_rejected':
      return PayoutGate.bankRejected;
    case 'suspended':
      return PayoutGate.suspended;
  }
  return sc['chargesEnabled'] == true && sc['payoutsEnabled'] == true ? PayoutGate.active : PayoutGate.onboarding;
}

int _min(String? hhmm) {
  final p = (hhmm ?? '00:00').split(':');
  return (int.tryParse(p[0]) ?? 0) * 60 + (int.tryParse(p.length > 1 ? p[1] : '0') ?? 0);
}

String _hhmm(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

SubscriptionPlan planFromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
  final m = d.data() ?? const {};
  final slots = Map<String, dynamic>.from(m['slots'] as Map? ?? const {});
  final all = slots['all'] != false;
  return SubscriptionPlan(
    id: d.id,
    name: m['name'] as String? ?? '',
    description: m['description'] as String? ?? '',
    photoUrl: (m['photoUrl'] as String?)?.isNotEmpty == true ? m['photoUrl'] as String : null,
    services: ((m['included'] as List?) ?? const []).map((e) {
      final x = Map<String, dynamic>.from(e as Map);
      return IncludedService(
        serviceId: x['serviceKey'] as String? ?? '',
        name: x['name'] as String? ?? '',
        quantityPerMonth: (x['quantity'] as num?)?.toInt(),
      );
    }).toList(),
    discountOtherServicesPct: (m['discountServicesPct'] as num?)?.toInt() ?? 0,
    discountShopPct: (m['discountShopPct'] as num?)?.toInt() ?? 0,
    slots: all
        ? const ValidSlots.all()
        : ValidSlots(
            weekdays: ((slots['days'] as List?) ?? const []).map((e) => (e as num).toInt()).toSet(),
            ranges: ((slots['ranges'] as List?) ?? const []).map((r) {
              final x = Map<String, dynamic>.from(r as Map);
              return TimeRange(_min(x['start'] as String?), _min(x['end'] as String?));
            }).toList(),
          ),
    monthlyPrice: ((m['priceMonthly'] as num?) ?? 0).toDouble(),
    currency: (m['currency'] as String? ?? 'MAD').toUpperCase(),
    unusedPolicy: m['rollover'] == true ? UnusedSessionsPolicy.carryOverOneMonth : UnusedSessionsPolicy.lost,
    seats: (m['maxSeats'] as num?)?.toInt(),
    status: switch (m['status']) {
      'published' => PlanStatus.published,
      'paused' => PlanStatus.paused,
      _ => PlanStatus.draft,
    },
    subscriberCount: (m['activeCount'] as num?)?.toInt() ?? 0,
  );
}

Map<String, dynamic> planToCallable(SubscriptionPlan p) => {
      'name': p.name,
      'description': p.description,
      'photoUrl': p.photoUrl ?? '',
      'included': [
        for (final s in p.services) {'serviceKey': s.serviceId, 'name': s.name, 'quantity': s.quantityPerMonth},
      ],
      'discountServicesPct': p.discountOtherServicesPct,
      'discountShopPct': p.discountShopPct,
      'slots': p.slots.isAll
          ? {'all': true}
          : {
              'all': false,
              'days': p.slots.weekdays.toList()..sort(),
              'ranges': [for (final r in p.slots.ranges) {'start': _hhmm(r.startMinutes), 'end': _hhmm(r.endMinutes)}],
            },
      'priceMonthly': p.monthlyPrice,
      'rollover': p.unusedPolicy == UnusedSessionsPolicy.carryOverOneMonth,
      'maxSeats': p.seats,
    };

Subscriber subscriberFromDoc(DocumentSnapshot<Map<String, dynamic>> d, Map<String, SubscriptionPlan> plans) {
  final m = d.data() ?? const {};
  final plan = Map<String, dynamic>.from(m['plan'] as Map? ?? const {});
  final included = ((plan['included'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  final usage = Map<String, dynamic>.from(m['usage'] as Map? ?? const {});
  final used = Map<String, dynamic>.from(usage['used'] as Map? ?? const {});
  final bonus = Map<String, dynamic>.from(usage['bonus'] as Map? ?? const {});
  final limited = included.isNotEmpty && included.every((i) => i['quantity'] != null);
  int usedN = 0, total = 0;
  for (final i in included) {
    final k = i['serviceKey'] as String? ?? '';
    usedN += (used[k] as num?)?.toInt() ?? 0;
    total += ((i['quantity'] as num?)?.toInt() ?? 0) + ((bonus[k] as num?)?.toInt() ?? 0);
  }
  final status = switch (m['status']) {
    'past_due' => SubscriberStatus.paymentFailed,
    'cancel_scheduled' => SubscriberStatus.cancelScheduled,
    // `expired` (paiement initial jamais finalisé) est filtré en amont.
    'cancelled' || 'expired' => SubscriberStatus.cancelled,
    _ => SubscriberStatus.active,
  };
  final periodEnd = (m['periodEnd'] as Timestamp?)?.toDate();
  return Subscriber(
    id: d.id,
    clientName: (m['clientName'] as String?)?.isNotEmpty == true ? m['clientName'] as String : '—',
    phone: m['clientPhone'] as String? ?? '',
    planId: m['planId'] as String? ?? '',
    planName: plan['name'] as String? ?? plans[m['planId']]?.name ?? '',
    status: status,
    startDate: (m['createdAt'] as Timestamp?)?.toDate() ?? DateTime.now(),
    monthlyPrice: ((plan['priceMonthly'] as num?) ?? 0).toDouble(),
    currency: (plan['currency'] as String? ?? 'MAD').toUpperCase(),
    sessionsUsed: usedN,
    sessionsIncluded: limited ? total : null,
    nextBillingDate: status == SubscriberStatus.active || status == SubscriberStatus.paymentFailed ? periodEnd : null,
    endDate: status == SubscriberStatus.cancelScheduled || status == SubscriberStatus.cancelled
        ? ((m['cancelAt'] as Timestamp?)?.toDate() ?? periodEnd)
        : null,
  );
}

/// Montant net estimé pour le salon (commission + frais, mêmes taux que le serveur).
double Function(double) netEstimator(String salonPlan, String currency) {
  const rate = {'free': 0.10, 'essentiel': 0.08, 'business': 0.06};
  const fixed = {'usd': 0.30, 'eur': 0.28, 'gbp': 0.24, 'mad': 2.75, 'tnd': 0.95, 'sar': 1.13, 'aed': 1.10};
  final r = rate[salonPlan] ?? 0.10;
  final f = fixed[currency.toLowerCase()] ?? 0.30;
  return (price) => (price * (1 - r) - f).clamp(0, price).toDouble();
}

/// Écran « Abonnements » branché (propriétaire du salon).
class SubscriptionsPage extends StatefulWidget {
  const SubscriptionsPage({super.key, this.initialTab = 0, this.salonId});
  final int initialTab;

  /// Salon affiché. Null = le compte connecté (propriétaire). Le gérant
  /// connecté avec son code passe l'id du salon (pas son propre uid).
  final String? salonId;

  @override
  State<SubscriptionsPage> createState() => _SubscriptionsPageState();

  /// Carte « Créer un abonnement heures creuses » du widget IA : ouvre la
  /// création pré-remplie (créneaux calmes, prestations demandées, prix).
  static Future<void> openSuggestion(BuildContext context, String salonId, Map<String, dynamic> payload) =>
      _SubscriptionsPageState.openSuggestion(context, salonId, payload);

  /// « Personnaliser en détail » de la formule proposée : éditeur pré-rempli avec [plan].
  static Future<void> openEditorWithPlan(BuildContext context, String salonId, SubscriptionPlan plan) async {
    if (salonId.isEmpty) return;
    final snap = await FirebaseFirestore.instance.collection('salons').doc(salonId).get();
    if (!context.mounted) return;
    _SubscriptionsPageState._openEditor(context, salonId, snap.data() ?? const <String, dynamic>{}, plan, prefilled: true);
  }

  /// Écran « Paiements par carte » existant.
  static void openPayouts(BuildContext context) => _SubscriptionsPageState._openPayouts(context);

  /// Publie la formule proposée (CF saveSubscriptionPlan, action publish).
  /// En cas d'échec : message, puis l'erreur est relancée (le formulaire reste ouvert).
  static Future<void> publishProposal(BuildContext context, String salonId, SubscriptionPlan plan) async {
    final messenger = ScaffoldMessenger.of(context);
    final t = {for (final k in ['sub.err.connect', 'sub.err.hasSubscribers', 'sub.err.generic']) k: trS(context, k)};
    try {
      await FirebaseFunctions.instance.httpsCallable('saveSubscriptionPlan').call({
        'salonId': salonId,
        'planId': null,
        'action': 'publish',
        'plan': planToCallable(plan),
      });
    } on FirebaseFunctionsException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(t[e.message == 'connect_inactive' ? 'sub.err.connect' : 'sub.err.generic']!)));
      rethrow;
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(t['sub.err.generic']!)));
      rethrow;
    }
  }
}

/// Suggestion « heures creuses » brute : carte d'action `subscription` du résumé IA
/// du jour (`aiActions`), sinon la suggestion hebdomadaire (`offPeakSuggestion`).
/// Null = pas assez d'historique (règle serveur `offPeakReady` : 4 semaines, 50 RDV).
Map<String, dynamic>? offPeakPayloadOf(Map<String, dynamic> salon) {
  final actions = (salon['aiActions'] as List?) ?? const [];
  final a = actions.whereType<Map>().where((x) => x['type'] == 'subscription').firstOrNull;
  final weekly = salon['offPeakSuggestion'] as Map?;
  if (a == null && weekly == null) return null;
  final payload = Map<String, dynamic>.from((a?['payload'] ?? weekly) as Map? ?? const {});
  if (payload['fillPercent'] == null && weekly?['fillPercent'] != null) payload['fillPercent'] = weekly!['fillPercent'];
  return payload;
}

/// Formule proposée (aperçu du carrousel, feuille, carte de page) à partir de la suggestion.
PlanProposal proposalFromPayload(BuildContext context, Map<String, dynamic> salon, Map<String, dynamic> payload) {
  final currency = (salon['currency'] as String? ?? 'MAD').toUpperCase();
  var draft = draftFromPayload(salon, payload, currency);
  if (draft.name.isEmpty) {
    draft = draft.copyWith(
      name: draft.services.isEmpty ? trS(context, 'prop.card.title') : trS(context, 'prop.defaultName', {'name': draft.services.first.name}),
    );
  }
  final prices = <String, double>{};
  for (final s in (salon['services'] as List?) ?? const []) {
    final m = Map<String, dynamic>.from(s as Map);
    final n = ((m['name'] ?? m['title']) as String? ?? '').trim().toLowerCase();
    final v = m['price'];
    final price = v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
    if (n.isNotEmpty && price != null && price > 0) prices.putIfAbsent(n, () => price);
  }
  return PlanProposal(draft: draft, fillPercent: (payload['fillPercent'] as num?)?.toInt(), unitPrices: prices);
}

class _SubscriptionsPageState extends State<SubscriptionsPage> {
  // Flux créés une seule fois (pas à chaque build). Doc salon brut lu ici :
  // SalonModel (ownerSalonProvider) n'expose pas stripeConnect, aiActions
  // ni offPeakSuggestion.
  late final String _salonId = widget.salonId ?? FirebaseAuth.instance.currentUser?.uid ?? '';
  late final DocumentReference<Map<String, dynamic>> _salonRef =
      FirebaseFirestore.instance.collection('salons').doc(_salonId);
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _salonStream = _salonRef.snapshots();
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _plansStream =
      _salonRef.collection('subscriptionPlans').snapshots();
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _subsStream = FirebaseFirestore.instance
      .collection('clientSubscriptions')
      .where('salonId', isEqualTo: _salonId)
      .orderBy('createdAt', descending: true)
      .limit(500)
      .snapshots();

  @override
  Widget build(BuildContext context) {
    final salonId = _salonId;
    final initialTab = widget.initialTab;
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _salonStream,
      builder: (context, salonSnap) {
        final salon = salonSnap.data?.data() ?? const <String, dynamic>{};
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _plansStream,
          builder: (context, plansSnap) {
            return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _subsStream,
              builder: (context, subsSnap) {
                final error = salonSnap.hasError || plansSnap.hasError || subsSnap.hasError;
                final loading = !error && (!salonSnap.hasData || !plansSnap.hasData || !subsSnap.hasData);
                final plans = (plansSnap.data?.docs ?? const []).map(planFromDoc).toList()
                  ..sort((a, b) => a.status.index.compareTo(b.status.index));
                final byId = {for (final p in plans) p.id!: p};
                final subs = (subsSnap.data?.docs ?? const [])
                    // `incomplete` / `expired` : paiement initial jamais finalisé,
                    // aucune période payée → ni active ni résiliée.
                    .where((d) => d.data()['status'] != 'incomplete' && d.data()['status'] != 'expired')
                    .map((d) => subscriberFromDoc(d, byId))
                    .toList();
                final currency = (salon['currency'] as String? ?? 'MAD').toUpperCase();
                final live = subs.where((s) => s.status != SubscriberStatus.cancelled).toList();
                final limited = live.where((s) => s.sessionsIncluded != null && s.sessionsIncluded! > 0).toList();
                final stats = SubscriptionStats(
                  activeSubscribers: live.length,
                  monthlyRecurringRevenue: live
                      .where((s) => s.status != SubscriberStatus.cancelScheduled)
                      .fold(0.0, (x, s) => x + s.monthlyPrice),
                  usageRate: limited.isEmpty
                      ? null
                      : limited.fold(0, (x, s) => x + s.sessionsUsed) /
                          limited.fold(0, (x, s) => x + s.sessionsIncluded!),
                  currency: currency,
                );
                final gate = payoutGateOf(salon);
                final suggestion = _suggestionFrom(context, salon, currency);
                final payload = offPeakPayloadOf(salon);
                final hasPublished = plans.any((p) => p.status == PlanStatus.published);
                return SubscriptionsScreen(
                  loadState: error
                      ? SubscriptionsLoadState.error
                      : loading
                          ? SubscriptionsLoadState.loading
                          : SubscriptionsLoadState.ready,
                  gate: gate,
                  formatMoney: _money,
                  formatDate: _dateFmt(context),
                  stats: stats,
                  plans: plans,
                  subscribers: subs,
                  suggestion: hasPublished ? null : suggestion,
                  // Formule proposée tant qu'aucune formule n'est publiée ; sans suggestion
                  // serveur : état « pas assez de données ».
                  proposal: hasPublished || loading || error
                      ? null
                      : ProposedPlanPageCard(
                          key: ValueKey('proposal-$payload'),
                          state: payload == null ? PlanProposalState.notEnoughData : PlanProposalState.ready,
                          proposal: payload == null ? null : proposalFromPayload(context, salon, payload),
                          gate: gate,
                          formatMoney: _money,
                          onPublish: (p) => SubscriptionsPage.publishProposal(context, salonId, p),
                          onCustomize: (p) => _openEditor(context, salonId, salon, p, prefilled: true),
                          onActivatePayments: () => _openPayouts(context),
                        ),
                  initialTab: initialTab,
                  onBack: () => Navigator.maybePop(context),
                  onCreate: () => _openEditor(context, salonId, salon, null),
                  onCreateFromSuggestion: (s) => _openEditor(context, salonId, salon, s.draft, prefilled: true),
                  onOpenPlan: (p) => _openEditor(context, salonId, salon, p),
                  onOpenSubscriber: (s) => _openSubscriber(context, s),
                  onOpenPayouts: () => _openPayouts(context),
                );
              },
            );
          },
        );
      },
    );
  }

  /// Suggestion « heures creuses » : la carte d'action `subscription`
  /// calculée par la CF generateDailySummary (cache `aiActions` du salon).
  static OffPeakSuggestion? _suggestionFrom(BuildContext context, Map<String, dynamic> salon, String currency) {
    final actions = (salon['aiActions'] as List?) ?? const [];
    final a = actions.cast<Map?>().firstWhere(
          (x) => x?['type'] == 'subscription',
          orElse: () => null,
        );
    // Repli : la suggestion hebdomadaire (CF suggestOffPeakSubscriptions).
    final weekly = salon['offPeakSuggestion'] as Map?;
    if (a == null && weekly == null) return null;
    final payload = Map<String, dynamic>.from((a?['payload'] ?? weekly) as Map? ?? const {});
    final draft = draftFromPayload(salon, payload, currency);
    return OffPeakSuggestion(
      slotsLabel: planSlotsSummary(context, draft.slots),
      fillPercent: (payload['fillPercent'] as num?)?.toInt() ?? 30,
      draft: draft,
    );
  }

  /// Carte « Créer un abonnement heures creuses » du widget IA : ouvre la
  /// création pré-remplie (créneaux calmes, prestations demandées, prix).
  static Future<void> openSuggestion(BuildContext context, String salonId, Map<String, dynamic> payload) async {
    if (salonId.isEmpty) return;
    final snap = await FirebaseFirestore.instance.collection('salons').doc(salonId).get();
    if (!context.mounted) return;
    final salon = snap.data() ?? const <String, dynamic>{};
    final currency = (salon['currency'] as String? ?? 'MAD').toUpperCase();
    _openEditor(context, salonId, salon, draftFromPayload(salon, payload, currency), prefilled: true);
  }

  static void _openPayouts(BuildContext context) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => const OwnerStripeConnectScreen()));

  static void _openEditor(BuildContext context, String salonId, Map<String, dynamic> salon, SubscriptionPlan? initial,
      {bool prefilled = false}) {
    final currency = (salon['currency'] as String? ?? 'MAD').toUpperCase();
    final catalog = <IncludedService>[];
    final seen = <String>{};
    for (final s in (salon['services'] as List?) ?? const []) {
      final m = Map<String, dynamic>.from(s as Map);
      final name = ((m['name'] ?? m['title']) as String? ?? '').trim();
      if (name.isEmpty || !seen.add(name.toLowerCase())) continue;
      catalog.add(IncludedService(serviceId: name.toLowerCase(), name: name));
    }
    final suggestion = _suggestionFrom(context, salon, currency);
    final gate = payoutGateOf(salon);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (ctx) => SubscriptionEditorScreen(
          gate: gate,
          formatMoney: _money,
          catalog: catalog,
          initial: initial,
          prefilled: prefilled,
          offPeakSlots: suggestion?.draft.slots,
          estimateNet: netEstimator(salon['plan'] as String? ?? 'free', currency),
          onBack: () => Navigator.maybePop(ctx),
          onSaveDraft: (p) => _save(ctx, salonId, p, 'draft'),
          onPublish: (p) => _save(ctx, salonId, p, 'publish'),
          onSave: (p) => _save(ctx, salonId, p, p.status == PlanStatus.published ? 'publish' : 'draft'),
          onPause: (p) => _save(ctx, salonId, p, 'pause'),
          onResume: (p) => _save(ctx, salonId, p, 'resume'),
          onDelete: (p) => _save(ctx, salonId, p, 'delete'),
          onOpenPayouts: () => _openPayouts(ctx),
        ),
      ),
    );
  }

  static Future<void> _save(BuildContext context, String salonId, SubscriptionPlan p, String action) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final t = {
      for (final k in ['sub.toast.saved', 'sub.err.connect', 'sub.err.hasSubscribers', 'sub.err.generic'])
        k: trS(context, k),
    };
    try {
      await FirebaseFunctions.instance.httpsCallable('saveSubscriptionPlan').call({
        'salonId': salonId,
        'planId': p.id,
        'action': action,
        if (action == 'draft' || action == 'publish') 'plan': planToCallable(p),
      });
      navigator.maybePop();
      messenger.showSnackBar(SnackBar(content: Text(t['sub.toast.saved']!)));
    } on FirebaseFunctionsException catch (e) {
      final key = switch (e.message) {
        'connect_inactive' => 'sub.err.connect',
        'has_subscribers' => 'sub.err.hasSubscribers',
        _ => 'sub.err.generic',
      };
      messenger.showSnackBar(SnackBar(content: Text(t[key]!)));
    } catch (_) {
      // Réseau, timeout… : message générique plutôt qu'une erreur muette.
      messenger.showSnackBar(SnackBar(content: Text(t['sub.err.generic']!)));
    }
  }

  static void _openSubscriber(BuildContext context, Subscriber s) {
    final fmt = _dateFmt(context);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (ctx) => _SubscriberPage(subscriber: s, formatDate: fmt),
      ),
    );
  }
}

/// Fiche abonnée avec l'historique des paiements en direct.
class _SubscriberPage extends StatefulWidget {
  const _SubscriberPage({required this.subscriber, required this.formatDate});
  final Subscriber subscriber;
  final DateFormatter formatDate;

  @override
  State<_SubscriberPage> createState() => _SubscriberPageState();
}

class _SubscriberPageState extends State<_SubscriberPage> {
  // Flux des paiements créé une seule fois.
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _paymentsStream = FirebaseFirestore.instance
      .collection('clientSubscriptions')
      .doc(widget.subscriber.id)
      .collection('payments')
      .orderBy('at', descending: true)
      .limit(24)
      .snapshots();

  @override
  Widget build(BuildContext context) {
    final subscriber = widget.subscriber;
    final formatDate = widget.formatDate;
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _paymentsStream,
      builder: (context, snap) {
        final payments = (snap.data?.docs ?? const []).map((d) {
          final m = d.data();
          return SubscriptionPayment(
            amount: ((m['amount'] as num?) ?? 0).toDouble(),
            date: (m['at'] as Timestamp?)?.toDate() ?? DateTime.now(),
            status: m['status'] == 'failed' ? SubscriptionPaymentStatus.failed : SubscriptionPaymentStatus.paid,
          );
        }).toList();
        final s = Subscriber(
          id: subscriber.id,
          clientName: subscriber.clientName,
          phone: subscriber.phone,
          planId: subscriber.planId,
          planName: subscriber.planName,
          status: subscriber.status,
          startDate: subscriber.startDate,
          monthlyPrice: subscriber.monthlyPrice,
          currency: subscriber.currency,
          sessionsUsed: subscriber.sessionsUsed,
          sessionsIncluded: subscriber.sessionsIncluded,
          nextBillingDate: subscriber.nextBillingDate,
          endDate: subscriber.endDate,
          payments: payments,
        );
        final digits = s.phone.replaceAll(RegExp(r'[^0-9]'), '');
        return SubscriberDetailScreen(
          subscriber: s,
          formatMoney: _money,
          formatDate: formatDate,
          onBack: () => Navigator.maybePop(context),
          onWhatsApp: digits.isEmpty ? null : () => launchUrl(Uri.parse('https://wa.me/$digits'), mode: LaunchMode.externalApplication),
          onCall: digits.isEmpty ? null : () => launchUrl(Uri.parse('tel:+$digits')),
          onGiftSession: () => _call(context, 'grantSubscriptionSession', {'subscriptionId': s.id, 'serviceKey': null}),
          onCancelAtPeriodEnd: () => _call(context, 'cancelClientSubscription', {'subscriptionId': s.id}),
          onCancelNow: () => _call(context, 'cancelClientSubscription', {'subscriptionId': s.id, 'immediate': true}),
        );
      },
    );
  }

  static Future<void> _call(BuildContext context, String fn, Map<String, dynamic> data) async {
    final messenger = ScaffoldMessenger.of(context);
    final done = trS(context, 'sub.toast.done');
    final failed = trS(context, 'sub.err.generic');
    try {
      await FirebaseFunctions.instance.httpsCallable(fn).call(data);
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(failed)));
    }
  }
}

/// Formule pré-remplie depuis la suggestion « heures creuses ».
SubscriptionPlan draftFromPayload(Map<String, dynamic> salon, Map<String, dynamic> payload, String currency) {
  final names = <String, String>{};
  for (final s in (salon['services'] as List?) ?? const []) {
    final m = Map<String, dynamic>.from(s as Map);
    final n = ((m['name'] ?? m['title']) as String? ?? '').trim();
    if (n.isNotEmpty) names[n.toLowerCase()] = n;
  }
  final keys = ((payload['serviceKeys'] as List?) ?? const []).cast<String>();
  final ranges = ((payload['ranges'] as List?) ?? const [])
      .map((r) => Map<String, dynamic>.from(r as Map))
      .map((r) => TimeRange(_min(r['start'] as String?), _min(r['end'] as String?)))
      .toList();
  return SubscriptionPlan(
    services: [for (final k in keys) IncludedService(serviceId: k, name: names[k] ?? k, quantityPerMonth: 4)],
    slots: ValidSlots(
      weekdays: ((payload['days'] as List?) ?? const []).map((e) => (e as num).toInt()).toSet(),
      ranges: ranges,
    ),
    monthlyPrice: ((payload['suggestedPrice'] as num?) ?? 0).toDouble(),
    currency: currency,
  );
}
