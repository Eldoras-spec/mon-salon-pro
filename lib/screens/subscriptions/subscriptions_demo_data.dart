import 'package:flutter/material.dart';

import '../../models/subscription_models.dart';
import '../../widgets/ai_assistant_carousel.dart';

/// Données d'exemple pour l'aperçu uniquement. Ne pas importer dans les écrans.

String demoFormatMoney(double amount, String currency) {
  final n = amount.round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ' ');
  return '$n ${currency == 'MAD' ? 'DH' : currency}';
}

const _months = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];
String demoFormatDate(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';
String demoFormatDateTime(DateTime d) => '${d.day} ${_months[d.month - 1]} · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// Exemple : 5 % de frais + commission.
double demoEstimateNet(double price) => (price * .95).roundToDouble();

const demoCatalog = [
  IncludedService(serviceId: 'brushing', name: 'Brushing'),
  IncludedService(serviceId: 'manucure-gel', name: 'Manucure gel'),
  IncludedService(serviceId: 'coupe-barbe', name: 'Coupe + barbe'),
  IncludedService(serviceId: 'soin-visage', name: 'Soin visage'),
];

const demoOffPeakSlots = ValidSlots(weekdays: {2, 3, 4}, ranges: [TimeRange(600, 960)]);

const demoPlans = [
  SubscriptionPlan(
    id: 'p1',
    name: 'Brushing illimité heures creuses',
    description: 'Vos brushings en semaine, aux heures calmes.',
    services: [IncludedService(serviceId: 'brushing', name: 'Brushing')],
    discountOtherServicesPct: 10,
    slots: demoOffPeakSlots,
    monthlyPrice: 299,
    seats: 20,
    status: PlanStatus.published,
    subscriberCount: 18,
  ),
  SubscriptionPlan(
    id: 'p2',
    name: 'Rituel ongles',
    services: [IncludedService(serviceId: 'manucure-gel', name: 'Manucure gel', quantityPerMonth: 2)],
    discountShopPct: 10,
    monthlyPrice: 249,
    status: PlanStatus.published,
    subscriberCount: 12,
  ),
  SubscriptionPlan(
    id: 'p3',
    name: 'Brushing 4×',
    services: [IncludedService(serviceId: 'brushing', name: 'Brushing', quantityPerMonth: 4)],
    discountOtherServicesPct: 10,
    monthlyPrice: 199,
    seats: 15,
    status: PlanStatus.published,
    subscriberCount: 15,
  ),
  SubscriptionPlan(
    id: 'p4',
    name: 'Barbe et coupe',
    services: [IncludedService(serviceId: 'coupe-barbe', name: 'Coupe + barbe', quantityPerMonth: 2)],
    slots: ValidSlots(weekdays: {1, 2, 3}, ranges: [TimeRange(600, 780)]),
    monthlyPrice: 179,
    seats: 10,
    status: PlanStatus.paused,
    subscriberCount: 6,
  ),
  SubscriptionPlan(
    id: 'p5',
    name: 'Soin visage mensuel',
    services: [IncludedService(serviceId: 'soin-visage', name: 'Soin visage', quantityPerMonth: 1)],
    discountShopPct: 15,
    monthlyPrice: 349,
  ),
];

const demoStats = SubscriptionStats(activeSubscribers: 51, monthlyRecurringRevenue: 12429, usageRate: .68);

final demoSuggestion = OffPeakSuggestion(
  slotsLabel: 'mardis et mercredis matin',
  fillPercent: 25,
  draft: const SubscriptionPlan(
    name: 'Brushing illimité heures creuses',
    description: 'Vos brushings en semaine, aux heures calmes.',
    services: [IncludedService(serviceId: 'brushing', name: 'Brushing')],
    discountOtherServicesPct: 10,
    slots: demoOffPeakSlots,
    monthlyPrice: 299,
    seats: 20,
  ),
);

final demoSubscribers = [
  Subscriber(
    id: 's1',
    clientName: 'Nadia Benali',
    phone: '+212 6 61 24 55 08',
    planId: 'p3',
    planName: 'Brushing 4×',
    status: SubscriberStatus.active,
    startDate: DateTime(2026, 8, 3),
    monthlyPrice: 199,
    sessionsUsed: 2,
    sessionsIncluded: 4,
    nextBillingDate: DateTime(2026, 11, 3),
    payments: [
      SubscriptionPayment(amount: 199, date: DateTime(2026, 10, 3)),
      SubscriptionPayment(amount: 199, date: DateTime(2026, 9, 3)),
      SubscriptionPayment(amount: 199, date: DateTime(2026, 8, 3)),
    ],
    sessions: [
      SubscriberSession(serviceName: 'Brushing', date: DateTime(2026, 10, 17, 17), done: false),
      SubscriberSession(serviceName: 'Brushing', date: DateTime(2026, 10, 7, 11), employeeName: 'Salma'),
      SubscriberSession(serviceName: 'Brushing', date: DateTime(2026, 10, 2, 15, 30), employeeName: 'Salma'),
    ],
  ),
  Subscriber(id: 's2', clientName: 'Sofia El Amrani', planId: 'p3', planName: 'Brushing 4×', status: SubscriberStatus.active, startDate: DateTime(2026, 9, 5), monthlyPrice: 199, sessionsUsed: 3, sessionsIncluded: 4, nextBillingDate: DateTime(2026, 11, 5)),
  Subscriber(id: 's3', clientName: 'Camille Laurent', planId: 'p2', planName: 'Rituel ongles', status: SubscriberStatus.paymentFailed, startDate: DateTime(2026, 7, 8), monthlyPrice: 249, sessionsUsed: 1, sessionsIncluded: 2, nextBillingDate: DateTime(2026, 10, 8)),
  Subscriber(id: 's4', clientName: 'Julie Moreau', planId: 'p1', planName: 'Brushing illimité heures creuses', status: SubscriberStatus.cancelScheduled, startDate: DateTime(2026, 6, 1), monthlyPrice: 299, sessionsUsed: 5, endDate: DateTime(2026, 10, 31)),
  Subscriber(id: 's5', clientName: 'Leïla Tazi', planId: 'p1', planName: 'Brushing illimité heures creuses', status: SubscriberStatus.active, startDate: DateTime(2026, 9, 12), monthlyPrice: 299, sessionsUsed: 6, nextBillingDate: DateTime(2026, 11, 12)),
  Subscriber(id: 's6', clientName: 'Hajar Idrissi', planId: 'p2', planName: 'Rituel ongles', status: SubscriberStatus.cancelled, startDate: DateTime(2026, 5, 2), monthlyPrice: 249, sessionsIncluded: 2, endDate: DateTime(2026, 10, 2)),
];

/// ---------- Assistant IA ----------

const demoAiSummary = "9 rendez-vous aujourd'hui, dont 5 cet après-midi. Mehdi est libre de 14 h à 16 h 30.";

const demoAiChips = [
  AiChip(icon: Icons.calendar_month_outlined, label: '9 RDV'),
  AiChip(icon: Icons.payments_outlined, label: '1 240 DH'),
  AiChip(icon: Icons.trending_up_rounded, label: '+12 % vs sem. dernière'),
];

const demoAiActions = [
  AiAction(id: 'abo', type: AiActionType.subscription, title: "Pas encore d'abonnement", text: 'Vos mardis et mercredis matin sont peu remplis. Une formule mensuelle peut les occuper.', buttonLabel: 'Créer un abonnement heures creuses'),
  AiAction(id: 'promo', type: AiActionType.promo, title: 'Mardi est votre jour le plus calme', text: 'Une offre ce jour-là peut remplir vos créneaux libres.', buttonLabel: 'Créer une promo -20 % le mardi', payload: {'weekday': 2, 'percent': 20}),
  AiAction(id: 'noshow', type: AiActionType.noShow, title: 'Risque no-show : Rim (14 h)', text: "40 % d'annulations ou absences sur ses rendez-vous.", buttonLabel: 'Envoyer un rappel WhatsApp', secondaryLabel: 'Appeler', payload: {'appointmentId': 'rdv-rim-14h'}),
  AiAction(id: 'prix', type: AiActionType.price, title: 'Le brushing est 15 % sous le prix moyen', text: 'Votre prix actuel : 150 DH.', buttonLabel: 'Modifier le prix', payload: {'serviceId': 'brushing'}),
  AiAction(id: 'inactives', type: AiActionType.inactiveClients, title: '3 clientes inactives depuis 60 jours', text: 'Elles ne sont pas revenues depuis leur dernière visite.', buttonLabel: 'Voir les clientes', payload: {'filter': 'inactive60'}),
];

const demoAiAnalysis = AiAnalysis(
  months: [AiBar('Mai', 32), AiBar('Juin', 35), AiBar('Juil.', 29), AiBar('Août', 26), AiBar('Sept.', 38), AiBar('Oct.', 41.2)],
  comparison: [AiMetric(label: 'Revenu · oct.', value: '41 200 DH', delta: '+8 %'), AiMetric(label: 'RDV terminés', value: '142', delta: '+5 %')],
  insights: [AiMetric(label: 'Prestation n° 1', value: 'Coloration · 38 %'), AiMetric(label: 'Meilleur jour', value: 'Vendredi · 1 380 DH'), AiMetric(label: 'Charges · oct.', value: '16 300 DH')],
);
