/// Modèles de la fonctionnalité « Abonnements » (formules mensuelles vendues par le salon).
/// Aucune dépendance Flutter : utilisables côté Firestore / Cloud Functions.

/// Formate un montant, ex. `formatMoney(299, 'MAD')` → « 299 DH ».
typedef MoneyFormatter = String Function(double amount, String currency);

/// Formate une date courte, ex. « 3 nov. 2026 ».
typedef DateFormatter = String Function(DateTime date);

/// État du compte « Paiements par carte » (Stripe Connect) du salon.
enum PayoutGate { notConnected, onboarding, inReview, actionRequired, bankRejected, suspended, active }

extension PayoutGateX on PayoutGate {
  /// Le salon peut publier une formule.
  bool get canPublish => this == PayoutGate.active;

  /// Le compte a déjà été actif : des formules publiées peuvent exister.
  bool get needsFix => this == PayoutGate.actionRequired || this == PayoutGate.bankRejected || this == PayoutGate.suspended;
}

enum PlanStatus { published, draft, paused }

enum SubscriberStatus { active, paymentFailed, cancelScheduled, cancelled }

enum UnusedSessionsPolicy { lost, carryOverOneMonth }

enum SubscriptionPaymentStatus { paid, failed }

/// Prestation incluse dans une formule. `quantityPerMonth == null` = illimité.
class IncludedService {
  const IncludedService({required this.serviceId, required this.name, this.quantityPerMonth});
  final String serviceId, name;
  final int? quantityPerMonth;

  bool get unlimited => quantityPerMonth == null;

  IncludedService withQuantity(int? q) => IncludedService(serviceId: serviceId, name: name, quantityPerMonth: q);
}

/// Plage horaire en minutes depuis minuit (600 = 10:00).
class TimeRange {
  const TimeRange(this.startMinutes, this.endMinutes);
  final int startMinutes, endMinutes;
}

/// Créneaux valides. `weekdays` : 1 = lundi … 7 = dimanche. Vide + aucune plage = tous les créneaux.
class ValidSlots {
  const ValidSlots({this.weekdays = const {}, this.ranges = const []});
  const ValidSlots.all() : this();
  final Set<int> weekdays;
  final List<TimeRange> ranges;

  bool get isAll => weekdays.isEmpty && ranges.isEmpty;
}

class SubscriptionPlan {
  const SubscriptionPlan({
    this.id,
    this.name = '',
    this.description = '',
    this.photoUrl,
    this.services = const [],
    this.discountOtherServicesPct = 0,
    this.discountShopPct = 0,
    this.slots = const ValidSlots.all(),
    this.monthlyPrice = 0,
    this.currency = 'MAD',
    this.unusedPolicy = UnusedSessionsPolicy.lost,
    this.seats,
    this.status = PlanStatus.draft,
    this.subscriberCount = 0,
  });

  /// `null` tant que la formule n'est pas enregistrée.
  final String? id;
  final String name, description;
  final String? photoUrl;
  final List<IncludedService> services;
  final int discountOtherServicesPct, discountShopPct;
  final ValidSlots slots;
  final double monthlyPrice;
  final String currency;
  final UnusedSessionsPolicy unusedPolicy;

  /// Nombre de places. `null` = illimité.
  final int? seats;
  final PlanStatus status;
  final int subscriberCount;

  int? get seatsLeft => seats == null ? null : (seats! - subscriberCount).clamp(0, seats!).toInt();
  bool get isFull => seats != null && subscriberCount >= seats!;

  SubscriptionPlan copyWith({
    String? name,
    String? description,
    String? Function()? photoUrl,
    List<IncludedService>? services,
    int? discountOtherServicesPct,
    int? discountShopPct,
    ValidSlots? slots,
    double? monthlyPrice,
    UnusedSessionsPolicy? unusedPolicy,
    int? Function()? seats,
    PlanStatus? status,
  }) =>
      SubscriptionPlan(
        id: id,
        name: name ?? this.name,
        description: description ?? this.description,
        photoUrl: photoUrl != null ? photoUrl() : this.photoUrl,
        services: services ?? this.services,
        discountOtherServicesPct: discountOtherServicesPct ?? this.discountOtherServicesPct,
        discountShopPct: discountShopPct ?? this.discountShopPct,
        slots: slots ?? this.slots,
        monthlyPrice: monthlyPrice ?? this.monthlyPrice,
        currency: currency,
        unusedPolicy: unusedPolicy ?? this.unusedPolicy,
        seats: seats != null ? seats() : this.seats,
        status: status ?? this.status,
        subscriberCount: subscriberCount,
      );
}

class SubscriptionPayment {
  const SubscriptionPayment({required this.amount, required this.date, this.status = SubscriptionPaymentStatus.paid});
  final double amount;
  final DateTime date;
  final SubscriptionPaymentStatus status;
}

/// RDV lié à l'abonnement.
class SubscriberSession {
  const SubscriberSession({required this.serviceName, required this.date, this.employeeName, this.done = true, this.appointmentId});
  final String serviceName;
  final DateTime date;
  final String? employeeName, appointmentId;
  final bool done;
}

class Subscriber {
  const Subscriber({
    required this.id,
    required this.clientName,
    required this.planId,
    required this.planName,
    required this.status,
    required this.startDate,
    required this.monthlyPrice,
    this.phone = '',
    this.currency = 'MAD',
    this.sessionsUsed = 0,
    this.sessionsIncluded,
    this.nextBillingDate,
    this.endDate,
    this.payments = const [],
    this.sessions = const [],
  });

  final String id, clientName, phone, planId, planName, currency;
  final SubscriberStatus status;
  final DateTime startDate;
  final double monthlyPrice;

  /// Séances utilisées ce mois. `sessionsIncluded == null` = formule illimitée.
  final int sessionsUsed;
  final int? sessionsIncluded;
  final DateTime? nextBillingDate;

  /// Date de fin (résiliation programmée ou effective).
  final DateTime? endDate;
  final List<SubscriptionPayment> payments;
  final List<SubscriberSession> sessions;
}

/// Les 3 chiffres de l'en-tête. `usageRate` entre 0 et 1.
class SubscriptionStats {
  const SubscriptionStats({required this.activeSubscribers, required this.monthlyRecurringRevenue, required this.usageRate, this.currency = 'MAD'});
  final int activeSubscribers;
  final double monthlyRecurringRevenue;
  final double? usageRate;
  final String currency;
}

/// Suggestion « heures creuses » calculée à partir de l'agenda.
class OffPeakSuggestion {
  const OffPeakSuggestion({required this.slotsLabel, required this.fillPercent, required this.draft});

  /// Ex. « mardis et mercredis matin ».
  final String slotsLabel;
  final int fillPercent;

  /// Formule pré-remplie : nom suggéré, créneaux creux, prestations les plus demandées, prix suggéré.
  final SubscriptionPlan draft;
}
