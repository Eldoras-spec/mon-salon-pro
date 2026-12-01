import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/appointment_model.dart';
import '../models/review_reward_model.dart';
import '../services/database_service.dart';
import '../services/message_service.dart';
import '../utils/timezone_helper.dart';
import 'auth_providers.dart';
import 'owner_providers.dart';

final _db = DatabaseService();

enum OwnerTaskType {
  messages,
  pendingOrders,
  ordersToDeliver, // confirmed, deliveryMethod='delivery'
  noShowRisk,
  badReviews,
  pendingRewards,
  lowStock,
}

class NoShowRiskClient {
  const NoShowRiskClient({
    required this.clientId,
    required this.clientName,
    required this.clientPhone,
    required this.totalPast,
    required this.cancelledPast,
    required this.rate,
    required this.todayAppt,
    this.isCrossSalon = false,
  });

  final String clientId;

  /// Vide si inconnu : l'écran affiche alors « Client » traduit.
  final String clientName;
  final String? clientPhone;
  final int totalPast;
  final int cancelledPast;
  final int rate; // 0..100
  final AppointmentModel todayAppt;

  /// True when the flag comes from the GLOBAL cross-salon reputation
  /// (`clientReputation/{uid}`) rather than this salon's own history —
  /// the client doesn't have enough cancellations on THIS salon but
  /// has a high cancellation rate across other salons. The owner only
  /// sees the aggregate rate, never which salons flagged the client.
  final bool isCrossSalon;
}

class OwnerTask {
  const OwnerTask({
    required this.type,
    required this.count,
    required this.priority,
  });

  /// Fixed type of the task (determines icon, color, route).
  final OwnerTaskType type;

  /// Number of items in this task (e.g. 3 unread messages).
  final int count;

  /// Display priority (lower = shown first).
  final int priority;
}

// ── Individual counters ──────────────────────────────────────────────────────

/// Unread messages (client → salon) across all conversations of this salon.
///
/// Owner-only: the `conversations where ownerId == uid` rule denies
/// employees (uid = emp_X_Y ≠ salonId), so we short-circuit here to
/// avoid spamming PERMISSION_DENIED in the logs and opening a doomed
/// Firestore listener.
final unreadMessagesCountProvider = StreamProvider.autoDispose<int>((ref) {
  if (ref.watch(employeeSessionProvider).valueOrNull != null) return Stream.value(0);
  final salonId = ref.watch(ownerSalonIdProvider);
  if (salonId == null) return Stream.value(0);
  return MessageService().getOwnerUnreadCount(salonId);
});

/// Orders still waiting for owner confirmation. Card orders awaiting
/// payment are excluded — the owner can't validate them (only cancel),
/// so surfacing them as a "to confirm" task would mislead. They flip to
/// confirmed automatically via the Stripe webhook once paid.
final pendingOrdersCountProvider = Provider.autoDispose<int>((ref) {
  final orders = ref.watch(ownerOrdersProvider).valueOrNull ?? [];
  return orders.where((o) {
    if (o.status != 'pending') return false;
    if (o.paymentMethod == 'card' && o.paymentStatus != 'paid') return false;
    return true;
  }).length;
});

/// "Stock-taken" predicate shared by both delivery and pickup counters.
/// Webhook-auto-confirmed paid card orders (status 'pending' +
/// paymentStatus 'paid') count too so they don't slip through.
bool _isConfirmedActive(o) =>
    o.status == 'confirmed' ||
    (o.status == 'pending' && o.paymentStatus == 'paid');

final ordersToDeliverCountProvider = Provider.autoDispose<int>((ref) {
  final orders = ref.watch(ownerOrdersProvider).valueOrNull ?? [];
  return orders
      .where((o) => _isConfirmedActive(o) && o.deliveryMethod == 'delivery')
      .length;
});

/// Bad reviews (rating ≤ 2) posted in the last 7 days.
/// Server-side filtered by `createdAt` — rating is filtered client-side
/// because the dataset is bounded by the 7-day window.
final badReviewsCountProvider = StreamProvider.autoDispose<int>((ref) {
  final salonId = ref.watch(ownerSalonIdProvider);
  if (salonId == null) return Stream.value(0);
  final cutoff = DateTime.now().subtract(const Duration(days: 7));
  return _db
      .streamRecentReviews(salonId, cutoff)
      .map((reviews) => reviews.where((r) => r.rating <= 2).length);
});

/// Google review rewards waiting for owner validation.
/// Liste partagée : compteur des tâches + écran Promotions (un seul listener).
///
/// Owner-only: `reviewRewards where salonId` rule denies employees.
final pendingReviewRewardsProvider =
    StreamProvider.autoDispose<List<ReviewRewardModel>>((ref) {
  if (ref.watch(employeeSessionProvider).valueOrNull != null) {
    return Stream.value(const []);
  }
  final salonId = ref.watch(ownerSalonIdProvider);
  if (salonId == null) return Stream.value(const []);
  return _db.getPendingReviewRewards(salonId);
});

/// Nombre d'avis en attente, dérivé de [pendingReviewRewardsProvider].
final pendingRewardsCountProvider = Provider.autoDispose<AsyncValue<int>>(
    (ref) => ref.watch(pendingReviewRewardsProvider).whenData((l) => l.length));

/// Inventory items at or below their low-stock threshold.
final lowStockCountProvider = Provider.autoDispose<int>((ref) {
  final inv = ref.watch(ownerInventoryProvider).valueOrNull ?? [];
  return inv.where((i) => i.isLow).length;
});

/// Clients with upcoming appointment TODAY who are flagged for no-show risk.
///
/// Two-tier evaluation:
///   1. **Per-salon** (existing): cancellation rate ≥ 25% with min 2 past
///      appointments on THIS salon.
///   2. **Cross-salon** (new fallback): if no per-salon flag, query the
///      global `clientReputation/{uid}` doc and flag if rate ≥ 30% with
///      min 3 past appointments lifetime. The owner never sees the
///      per-salon breakdown — only the aggregate rate, for privacy.
///
/// Async because the cross-salon check needs a Firestore read per
/// upcoming-today client (bounded, typically < 20 reads per dashboard).
final noShowRiskClientsProvider =
    FutureProvider.autoDispose<List<NoShowRiskClient>>((ref) async {
  // 6-month window is enough to read a client's cancellation rate;
  // avoids the lifetime-history scan of `ownerAppointmentsProvider`.
  // RDV à venir : fenêtre ±7 j déjà chargée par l'accueil. L'historique par
  // cliente vient des compteurs serveur salons/{id}/clientRisk (trigger
  // maintainClientRisk), plus de lecture de 6 mois de RDV.
  final appointments = ref.watch(ownerHomeAppointmentsProvider).valueOrNull ?? [];
  if (appointments.isEmpty) return [];
  final salonId = ref.watch(ownerSalonIdProvider);
  if (salonId == null) return [];

  // `appointments[i].dateTime` is wall-clock-UTC of the salon TZ, so
  // "today" must be the salon's wall-clock-UTC midnight — not the
  // device's. A device in UTC reading a Casa salon would otherwise see
  // "today" shift by 1h and mis-bucket boundary RDVs.
  final salonTz = ref.watch(ownerSalonTimezoneProvider);
  final todayStart = TimezoneHelper.salonWallClockTodayStart(salonTz);
  final todayEnd = todayStart.add(const Duration(days: 1));

  // Upcoming appointments today (excluding walk-ins without clientId).
  // Skip RDVs that are fully paid or have a deposit — the upfront payment
  // already absorbs the no-show risk, so they shouldn't appear in this
  // list even if the client has a high cancellation history.
  final todayUpcoming = appointments.where((a) =>
      a.status == 'upcoming' &&
      !a.dateTime.isBefore(todayStart) &&
      a.dateTime.isBefore(todayEnd) &&
      riskKeyFor(a) != null &&
      a.paymentStatus != 'paid' &&
      a.paymentStatus != 'deposit_paid').toList();

  final results = <NoShowRiskClient>[];
  final seenClients = <String>{};
  for (final appt in todayUpcoming) {
    final key = riskKeyFor(appt)!;
    if (seenClients.contains(key)) continue;
    seenClients.add(key);

    // ── Tier 1: per-salon history (compteurs serveur) ───────────────
    final (pastCount, cancelled) = await _salonRiskOf(salonId, key);
    if (pastCount >= 2) {
      // No-shows weigh like cancellations: they are the risk itself.
      final rate = ((cancelled / pastCount) * 100).round();
      if (rate >= 25) {
        results.add(NoShowRiskClient(
          clientId: appt.clientId,
          clientName: appt.clientName ?? '',
          clientPhone: appt.clientPhone,
          totalPast: pastCount,
          cancelledPast: cancelled,
          rate: rate,
          todayAppt: appt,
          isCrossSalon: false,
        ));
        continue; // already flagged, skip cross-salon check
      }
    }

    // ── Tier 2: cross-salon reputation ──────────────────────────────
    try {
      final data = await _reputationOf(key);
      if (data == null) continue;
      final totalPastLifetime = (data['totalPast'] as num?)?.toInt() ?? 0;
      final cancelledLifetime = (data['cancelledCount'] as num?)?.toInt() ?? 0;
      final rateLifetime = (data['cancellationRate'] as num?)?.toInt() ?? 0;
      if (totalPastLifetime < 3 || rateLifetime < 30) continue;
      results.add(NoShowRiskClient(
        clientId: appt.clientId,
        clientName: appt.clientName ?? '',
        clientPhone: appt.clientPhone,
        totalPast: totalPastLifetime,
        cancelledPast: cancelledLifetime,
        rate: rateLifetime,
        todayAppt: appt,
        isCrossSalon: true,
      ));
    } catch (_) {
      // Best-effort: if rules block read or doc fetch fails,
      // don't flag — better than a false positive.
    }
  }

  results.sort((a, b) => b.rate.compareTo(a.rate));
  return results;
});

/// Count of high-risk clients with appointment today.
final noShowRiskCountProvider = Provider.autoDispose<int>((ref) {
  return ref.watch(noShowRiskClientsProvider).valueOrNull?.length ?? 0;
});

/// Compact risk info shown next to a flagged client on the agenda card.
class AgendaRiskInfo {
  const AgendaRiskInfo({
    required this.rate,
    required this.totalPast,
    required this.cancelledPast,
    required this.isCrossSalon,
  });

  final int rate;
  final int totalPast;
  final int cancelledPast;
  final bool isCrossSalon;
}

/// Map of clientId → risk info for clients with an upcoming RDV in the
/// **next 7 days** on this salon. Lets the agenda screen lookup a client's
/// risk status by clientId in O(1) without recomputing per card.
///
/// Same two-tier evaluation as `noShowRiskClientsProvider` (per-salon
/// 25% / min 2, then cross-salon 30% / min 3 fallback) but the upcoming
/// window is widened from "today" to "today + 7 days".
final agendaRiskClientsProvider =
    FutureProvider.autoDispose<Map<String, AgendaRiskInfo>>((ref) async {
  final appointments = ref.watch(ownerHomeAppointmentsProvider).valueOrNull ?? [];
  if (appointments.isEmpty) return {};
  final salonId = ref.watch(ownerSalonIdProvider);
  if (salonId == null) return {};

  // Salon-TZ wall-clock midnight — see noShowRiskClientsProvider for why.
  final salonTz = ref.watch(ownerSalonTimezoneProvider);
  final todayStart = TimezoneHelper.salonWallClockTodayStart(salonTz);
  final windowEnd = todayStart.add(const Duration(days: 8));

  final upcoming = appointments.where((a) =>
      a.status == 'upcoming' &&
      !a.dateTime.isBefore(todayStart) &&
      a.dateTime.isBefore(windowEnd) &&
      riskKeyFor(a) != null &&
      a.paymentStatus != 'paid' &&
      a.paymentStatus != 'deposit_paid').toList();

  final results = <String, AgendaRiskInfo>{};
  final processed = <String>{};

  for (final appt in upcoming) {
    final key = riskKeyFor(appt)!;
    if (processed.contains(key)) continue;
    processed.add(key);

    // Tier 1: per-salon history (compteurs serveur)
    final (pastCount, cancelled) = await _salonRiskOf(salonId, key);
    if (pastCount >= 2) {
      // No-shows weigh like cancellations: they are the risk itself.
      final rate = ((cancelled / pastCount) * 100).round();
      if (rate >= 25) {
        results[key] = AgendaRiskInfo(
          rate: rate,
          totalPast: pastCount,
          cancelledPast: cancelled,
          isCrossSalon: false,
        );
        continue;
      }
    }

    // Tier 2: cross-salon reputation
    try {
      final data = await _reputationOf(key);
      if (data == null) continue;
      final totalPastLifetime = (data['totalPast'] as num?)?.toInt() ?? 0;
      final cancelledLifetime = (data['cancelledCount'] as num?)?.toInt() ?? 0;
      final rateLifetime = (data['cancellationRate'] as num?)?.toInt() ?? 0;
      if (totalPastLifetime < 3 || rateLifetime < 30) continue;
      results[key] = AgendaRiskInfo(
        rate: rateLifetime,
        totalPast: totalPastLifetime,
        cancelledPast: cancelledLifetime,
        isCrossSalon: true,
      );
    } catch (_) {
      // best-effort
    }
  }

  return results;
});

// ── Aggregator ───────────────────────────────────────────────────────────────

/// Combined list of non-empty tasks, ordered by priority.
final ownerTasksProvider = Provider.autoDispose<List<OwnerTask>>((ref) {
  final unread = ref.watch(unreadMessagesCountProvider).valueOrNull ?? 0;
  final orders = ref.watch(pendingOrdersCountProvider);
  final toDeliver = ref.watch(ordersToDeliverCountProvider);
  final noShowRisks = ref.watch(noShowRiskCountProvider);
  final badReviews = ref.watch(badReviewsCountProvider).valueOrNull ?? 0;
  final rewards = ref.watch(pendingRewardsCountProvider).valueOrNull ?? 0;
  final lowStock = ref.watch(lowStockCountProvider);

  final tasks = <OwnerTask>[
    if (unread > 0)
      OwnerTask(type: OwnerTaskType.messages, count: unread, priority: 1),
    if (orders > 0)
      OwnerTask(type: OwnerTaskType.pendingOrders, count: orders, priority: 2),
    if (toDeliver > 0)
      OwnerTask(
          type: OwnerTaskType.ordersToDeliver,
          count: toDeliver,
          priority: 2),
    if (noShowRisks > 0)
      OwnerTask(
          type: OwnerTaskType.noShowRisk, count: noShowRisks, priority: 3),
    if (badReviews > 0)
      OwnerTask(type: OwnerTaskType.badReviews, count: badReviews, priority: 4),
    if (rewards > 0)
      OwnerTask(type: OwnerTaskType.pendingRewards, count: rewards, priority: 5),
    if (lowStock > 0)
      OwnerTask(type: OwnerTaskType.lowStock, count: lowStock, priority: 6),
  ];

  tasks.sort((a, b) => a.priority.compareTo(b.priority));
  return tasks;
});

// Cross-salon reputation docs, cached 10 min. The risk providers re-run on
// every emission of the appointments window; without this each run re-read
// clientReputation for every client of the day.
final Map<String, ({DateTime at, Map<String, dynamic>? data})> _repCache = {};

/// Compteurs serveur d'une cliente dans ce salon (past, cancelled), mis en
/// cache pour la session : une lecture par cliente au plus.
final _salonRiskCache = <String, (int, int)>{};
Future<(int, int)> _salonRiskOf(String salonId, String key) async {
  final k = '$salonId/$key';
  final hit = _salonRiskCache[k];
  if (hit != null) return hit;
  try {
    final d = await FirebaseFirestore.instance
        .collection('salons').doc(salonId).collection('clientRisk').doc(key).get();
    final v = ((d.data()?['past'] as num?)?.toInt() ?? 0, (d.data()?['cancelled'] as num?)?.toInt() ?? 0);
    return _salonRiskCache[k] = v;
  } catch (_) {
    return (0, 0); // règles / réseau : pas de faux positif
  }
}

Future<Map<String, dynamic>?> _reputationOf(String clientId) async {
  final hit = _repCache[clientId];
  if (hit != null &&
      DateTime.now().difference(hit.at) < const Duration(minutes: 10)) {
    return hit.data;
  }
  final snap = await FirebaseFirestore.instance
      .collection('clientReputation')
      .doc(clientId)
      .get();
  final data = snap.exists ? snap.data() : null;
  _repCache[clientId] = (at: DateTime.now(), data: data);
  return data;
}

/// Identity used for no-show risk. Registered clients → uid. Walk-ins (site
/// / Zayna / Pro bookings without an account) → `walkin_<digits>`, the same
/// id the `maintainClientReputation` CF uses — they were skipped entirely
/// before, and all walk-ins would otherwise share the id "walk-in".
String? riskKeyFor(AppointmentModel a) {
  if (a.clientId.isNotEmpty && a.clientId != 'walk-in') return a.clientId;
  var digits = (a.clientPhone ?? '').replaceAll(RegExp(r'\D'), '');
  if (digits.isEmpty) return null;
  // Same normalisation as the CF's normalizePhone (legacy local MA numbers).
  if (digits.startsWith('0') && digits.length == 10) {
    digits = '212${digits.substring(1)}';
  }
  return 'walkin_$digits';
}
