import 'package:flutter/widgets.dart';

import '../models/subscription_models.dart';

/// Textes des écrans Abonnements (`sub.*`) et du widget Assistant IA (`ai.*`).
///
/// Brancher une fois, au démarrage de l'app :
/// ```dart
/// SubAiL10n.lookup = (context, key) => AppLocalizations.of(context)?.tr(key);
/// ```
/// Sans branchement (ou si la clé manque), le dictionnaire FR ci-dessous sert de repli.
typedef TrLookup = String? Function(BuildContext context, String key);

class SubAiL10n {
  SubAiL10n._();
  static TrLookup? lookup;
}

String trS(BuildContext context, String key, [Map<String, Object> params = const {}]) {
  final found = SubAiL10n.lookup?.call(context, key);
  var s = (found == null || found == key) ? (kSubAiFr[key] ?? key) : found;
  params.forEach((k, v) => s = s.replaceAll('{$k}', '$v'));
  return s;
}

/// « 4 Brushing / mois · -10 % sur le reste »
String planContentSummary(BuildContext c, SubscriptionPlan p) => planContentLines(c, p).join(' · ');

List<String> planContentLines(BuildContext c, SubscriptionPlan p) => [
      for (final s in p.services)
        s.unlimited ? trS(c, 'sub.content.unlimited', {'name': s.name}) : trS(c, 'sub.content.qty', {'n': s.quantityPerMonth!, 'name': s.name}),
      if (p.discountOtherServicesPct > 0) trS(c, 'sub.content.discountRest', {'p': p.discountOtherServicesPct}),
      if (p.discountShopPct > 0) trS(c, 'sub.content.discountShop', {'p': p.discountShopPct}),
    ];

String _hour(BuildContext c, int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  return m == 0 ? trS(c, 'sub.hour', {'h': h}) : trS(c, 'sub.hourMin', {'h': h, 'm': m.toString().padLeft(2, '0')});
}

/// « Mar–Jeu, 10 h–16 h »
String planSlotsSummary(BuildContext c, ValidSlots s) {
  if (s.isAll) return trS(c, 'sub.slots.all');
  final days = s.weekdays.toList()..sort();
  String d(int i) => trS(c, 'sub.day$i');
  final contiguous = days.length > 2 && days.last - days.first == days.length - 1;
  final daysTxt = days.isEmpty ? trS(c, 'sub.everyDay') : (contiguous ? '${d(days.first)}–${d(days.last)}' : days.map(d).join(', '));
  final ranges = s.ranges.map((r) => '${_hour(c, r.startMinutes)}–${_hour(c, r.endMinutes)}').join(', ');
  return ranges.isEmpty ? daysTxt : '$daysTxt, $ranges';
}

const kSubAiFr = <String, String>{
  // Navigation
  'sub.nav.title': 'Abonnements',
  'sub.nav.subtitle': 'Formules mensuelles pour vos clientes',
  // Liste
  'sub.title': 'Abonnements',
  'sub.create': 'Créer un abonnement',
  'sub.tab.plans': 'Formules',
  'sub.tab.subscribers': 'Abonnées',
  'sub.stat.active': 'Abonnées actives',
  'sub.stat.mrr': 'Revenu mensuel récurrent',
  'sub.stat.usage': 'Séances utilisées ce mois',
  'sub.perMonth': '/ mois',
  'sub.status.published': 'Publiée',
  'sub.status.draft': 'Brouillon',
  'sub.status.paused': 'En pause',
  'sub.full': 'Complète',
  'sub.subscribers.one': '{n} abonnée',
  'sub.subscribers.many': '{n} abonnées',
  'sub.seats.left': '{n} places restantes',
  'sub.seats.none': 'Plus de places',
  'sub.seats.unlimited': 'Places illimitées',
  'sub.empty.title': "Aucun abonnement pour l'instant",
  'sub.empty.text': 'Proposez une formule mensuelle à vos clientes. Elles paient par carte et sont prélevées chaque mois.',
  'sub.error.title': 'Impossible de charger vos abonnements',
  'sub.error.text': 'Vérifiez votre connexion, puis réessayez.',
  'sub.retry': 'Réessayer',
  'sub.suggestion': 'Vos {slots} sont remplis à {pct} %. Créez un abonnement heures creuses.',
  'sub.suggestion.cta': 'Créer avec ces créneaux',
  // Verrou Stripe
  'sub.gate.notConnected.title': 'Activez les paiements par carte pour vendre des abonnements',
  'sub.gate.notConnected.text': 'Vous pouvez déjà préparer une formule en brouillon.',
  'sub.gate.notConnected.cta': 'Activer',
  'sub.gate.onboarding.title': 'Terminez votre inscription Stripe',
  'sub.gate.onboarding.cta': 'Continuer',
  'sub.gate.inReview.title': 'Stripe vérifie vos informations',
  'sub.gate.actionRequired.title': "Stripe a besoin d'une action de votre part",
  'sub.gate.bankRejected.title': 'Votre compte bancaire a été refusé',
  'sub.gate.suspended.title': 'Vos paiements par carte sont suspendus',
  'sub.gate.draftOnly': 'Vos formules restent en brouillon tant que les paiements par carte ne sont pas actifs.',
  'sub.gate.keepVisible': "Vos formules publiées restent visibles. Vous ne pouvez pas en publier de nouvelle tant que ce n'est pas réglé.",
  'sub.gate.fix': 'Régler sur Stripe',
  // Résumés
  'sub.content.unlimited': '{name} illimité',
  'sub.content.qty': '{n} {name} / mois',
  'sub.content.discountRest': '-{p} % sur le reste',
  'sub.content.discountShop': '-{p} % sur la boutique',
  'sub.slots.all': 'Tous les créneaux',
  'sub.everyDay': 'Tous les jours',
  'sub.day1': 'Lun',
  'sub.day2': 'Mar',
  'sub.day3': 'Mer',
  'sub.day4': 'Jeu',
  'sub.day5': 'Ven',
  'sub.day6': 'Sam',
  'sub.day7': 'Dim',
  'sub.d1': 'L',
  'sub.d2': 'M',
  'sub.d3': 'M',
  'sub.d4': 'J',
  'sub.d5': 'V',
  'sub.d6': 'S',
  'sub.d7': 'D',
  'sub.hour': '{h} h',
  'sub.hourMin': '{h} h {m}',
  // Onglet Abonnées
  'sub.search': 'Rechercher une abonnée…',
  'sub.filter.allPlans': 'Toutes les formules',
  'sub.filter.all': 'Toutes',
  'sub.filter.active': 'Actives',
  'sub.filter.paymentFailed': 'Paiement en échec',
  'sub.filter.cancelScheduled': 'Résiliation programmée',
  'sub.filter.cancelled': 'Résiliées',
  'sub.sstatus.active': 'Active',
  'sub.sstatus.paymentFailed': 'Paiement en échec',
  'sub.sstatus.cancelScheduled': 'Résiliation programmée',
  'sub.sstatus.cancelled': 'Résiliée',
  'sub.sessionsThisMonth': 'séances ce mois',
  'sub.next': 'Prochaine échéance le {date}',
  'sub.unpaid': 'Échéance du {date} impayée',
  'sub.endsOn': 'Fin le {date}',
  'sub.endedOn': 'Terminée le {date}',
  'sub.noSubscribers': 'Aucune abonnée',
  // Création / modification
  'sub.edit.new': 'Nouvelle formule',
  'sub.edit.edit': 'Modifier la formule',
  'sub.edit.prefilled': "Pré-rempli d'après votre agenda : nom, créneaux en heures creuses, prestations les plus demandées et prix suggéré. Tout reste modifiable.",
  'sub.sec.presentation': 'Présentation',
  'sub.name': 'Nom',
  'sub.description': 'Description courte',
  'sub.photo': 'Photo (optionnelle)',
  'sub.photo.add': 'Ajouter une photo',
  'sub.photo.change': 'Changer la photo',
  'sub.sec.content': 'Contenu',
  'sub.services': 'Prestations incluses',
  'sub.unlimited': 'Illimité',
  'sub.qtyPerMonth': '{n} / mois',
  'sub.services.add': 'Ajouter une prestation',
  'sub.services.pick': 'Choisir une prestation',
  'sub.discount.services': 'Remise sur les autres prestations',
  'sub.discount.shop': 'Remise sur la boutique',
  'sub.sec.slots': 'Créneaux valides',
  'sub.slots.custom': 'Jours et horaires',
  'sub.slots.prefill': 'Préremplir avec mes heures creuses',
  'sub.days': 'Jours',
  'sub.ranges': 'Plages horaires',
  'sub.to': 'à',
  'sub.ranges.add': 'Ajouter une plage',
  'sub.sec.price': 'Prix',
  'sub.price': 'Prix mensuel',
  'sub.net': 'Vous recevez environ {amount} / mois, après frais Stripe et commission.',
  'sub.noCommitment': "Sans engagement : la cliente peut résilier à tout moment, l'abonnement s'arrête à la fin du mois déjà payé.",
  'sub.sec.unused': 'Séances non utilisées',
  'sub.unused.lost': 'Perdues en fin de mois',
  'sub.unused.carry': 'Reportées 1 mois',
  'sub.sec.seats': 'Nombre de places',
  'sub.seats.limited': 'Nombre limité',
  'sub.seats.count': '{n} places',
  'sub.sec.visibility': 'Visibilité',
  'sub.publish': 'Publier',
  'sub.publish.sub': "Vos clientes peuvent s'abonner.",
  'sub.publish.locked': 'Activez les paiements par carte pour publier. Vous pouvez enregistrer le brouillon.',
  'sub.keepDraft': 'Garder en brouillon',
  'sub.keepDraft.sub': 'Visible par vous seulement.',
  'sub.saveDraft': 'Enregistrer le brouillon',
  'sub.save': 'Enregistrer',
  'sub.cancel': 'Annuler',
  'sub.pause': 'Mettre en pause',
  'sub.pause.sub': 'Plus de nouvelles abonnées, les actuelles continuent.',
  'sub.resume': 'Reprendre la formule',
  'sub.delete': 'Supprimer la formule',
  'sub.delete.sub': "Possible seulement s'il n'y a aucune abonnée.",
  'sub.delete.blocked': "Possible seulement s'il n'y a aucune abonnée. Cette formule en a {n}.",
  'sub.delete.confirmTitle': 'Supprimer cette formule ?',
  'sub.delete.confirmText': 'La formule « {name} » sera supprimée définitivement.',
  'sub.preview': 'Aperçu · vu par la cliente',
  'sub.preview.cta': "S'abonner",
  'sub.preview.noCommitment': 'Sans engagement',
  'sub.preview.photo': 'Photo de la formule',
  'sub.preview.name': 'Nom de la formule',
  // Fiche abonnée
  'sub.fiche.title': 'Abonnée',
  'sub.whatsapp': 'WhatsApp',
  'sub.call': 'Appeler',
  'sub.fiche.plan': 'Formule',
  'sub.fiche.price': 'Prix',
  'sub.fiche.start': 'Début',
  'sub.fiche.end': 'Fin',
  'sub.fiche.usage': 'Utilisation du mois',
  'sub.fiche.used': 'séances utilisées',
  'sub.gift': 'Offrir une séance',
  'sub.fiche.sessions': 'Séances',
  'sub.fiche.payments': 'Paiements',
  'sub.fiche.noSessions': 'Aucune séance',
  'sub.fiche.noPayments': 'Aucun paiement',
  'sub.session.upcoming': 'À venir',
  'sub.session.done': 'Terminé',
  'sub.pay.paid': 'Payé',
  'sub.pay.failed': 'Échec',
  'sub.cancelAtEnd': "Résilier à l'échéance",
  'sub.cancelNow': 'Résilier maintenant',
  'sub.cancelNow.title': 'Résilier maintenant ?',
  'sub.cancelNow.text': "L'abonnement « {plan} » de {name} s'arrête tout de suite et elle ne sera plus prélevée. Cette action est définitive.",
  // Repères agenda / RDV
  'sub.badge': 'Abonnée',
  'sub.included': "Inclus dans l'abonnement",
  // Assistant IA
  'ai.title': 'Assistant IA',
  'ai.refresh': 'Rafraîchir',
  'ai.loading': 'Analyse en cours…',
  'ai.error.title': "L'assistant n'a pas pu charger",
  'ai.error.retry': 'Touchez pour réessayer',
  'ai.todo': 'À faire',
  'ai.count.one': '{n} suggestion',
  'ai.count.many': '{n} suggestions',
  'ai.dismiss': 'Ignorer',
  'ai.done': 'Fait ✓',
  'ai.dismissed': 'Ignoré',
  'ai.empty': "Tout est à jour aujourd'hui",
  'ai.analysis.show': "Voir l'analyse",
  'ai.analysis.hide': "Masquer l'analyse",
  'ai.analysis.compare': 'Comparaison mensuelle',
  'ai.analysis.insights': 'Insights financiers',
  // Formule proposée (pré-configuration)
  'prop.card.title': "Abonnement heures creuses",
  'prop.card.fill': "Vos créneaux sont remplis à {pct} %",
  'prop.card.service': "{name} ×{n} / mois",
  'prop.card.estimate': "{n} abonnées = {amount} / mois",
  'prop.card.cta': "Voir la formule",
  'prop.title': "Formule proposée",
  'prop.subtitle': "Proposée par l'assistant, d'après vos {n} dernières semaines",
  'prop.timeRange': "Plage horaire",
  'prop.insteadOf': "au lieu de {amount}",
  'prop.sim.before': "Si",
  'prop.sim.after': "clientes s'abonnent",
  'prop.noCommitment': "Sans engagement : la cliente résilie quand elle veut, l'abonnement s'arrête à la fin du mois payé",
  'prop.payments.banner': "Activez le paiement par carte pour vendre des abonnements",
  'prop.payments.cta': "Activer",
  'prop.publish': "Publier cette formule",
  'prop.customize': "Personnaliser en détail",
  'prop.notEnoughData': "La formule proposée arrive après 4 semaines d'activité et 50 rendez-vous : l'assistant a besoin de votre historique",
  'prop.published': "Publiée ✓",
  'prop.close': "Fermer",
  'prop.defaultName': "{name} en semaine",
};
