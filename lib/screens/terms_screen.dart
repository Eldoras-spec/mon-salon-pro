import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../services/app_localizations.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';

class TermsScreen extends StatelessWidget {
  const TermsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return LegalDocumentPage(
      title: l?.tr('register_terms_link') ?? 'Conditions d\'utilisation',
      updated:
          l?.tr('terms_last_updated') ?? 'Dernière mise à jour : 12 octobre 2026',
      sections: const [
        (
          '1. Acceptation des conditions',
          'En utilisant l\'application Mon Salon, vous acceptez les présentes conditions d\'utilisation. '
              'Si vous n\'acceptez pas ces conditions, veuillez ne pas utiliser l\'application.',
        ),
        (
          '2. Description du service',
          'Mon Salon est une application de prise de rendez-vous en ligne qui permet :\n\n'
              '• Aux clients : de rechercher des salons, réserver des créneaux, consulter les services proposés et gérer leurs rendez-vous.\n\n'
              '• Aux propriétaires de salons : de gérer leur établissement, leurs rendez-vous, leur équipe, leurs finances et leurs promotions.',
        ),
        (
          '3. Inscription et compte',
          '• Vous devez fournir des informations exactes lors de l\'inscription.\n\n'
              '• Vous êtes responsable de la confidentialité de votre mot de passe.\n\n'
              '• Un seul compte par personne est autorisé.\n\n'
              '• Vous devez avoir au moins 16 ans pour utiliser l\'application.',
        ),
        (
          '4. Réservations et rendez-vous',
          '• Les réservations sont confirmées une fois validées par le salon.\n\n'
              '• Toute annulation doit être effectuée dans un délai raisonnable avant le rendez-vous.\n\n'
              '• Les prix affichés sont indicatifs et peuvent varier selon les prestations réalisées.\n\n'
              '• Mon Salon n\'est pas responsable des prestations réalisées par les salons.',
        ),
        (
          '5. Obligations des utilisateurs',
          '• Ne pas utiliser l\'application à des fins illégales ou frauduleuses.\n\n'
              '• Ne pas perturber le fonctionnement de l\'application.\n\n'
              '• Respecter les autres utilisateurs et les professionnels.\n\n'
              '• Ne pas publier de contenu offensant ou inapproprié dans les avis.',
        ),
        (
          '6. Obligations des propriétaires de salons',
          '• Fournir des informations exactes sur les services, horaires et tarifs.\n\n'
              '• Honorer les rendez-vous confirmés.\n\n'
              '• Respecter les normes d\'hygiène et de sécurité en vigueur.\n\n'
              '• Traiter les données des clients de manière confidentielle.',
        ),
        (
          '7. Codes promotionnels',
          '• Les codes promotionnels sont soumis à des conditions spécifiques (durée de validité, utilisation unique, etc.).\n\n'
              '• Mon Salon se réserve le droit de modifier ou supprimer une offre promotionnelle à tout moment.',
        ),
        (
          '7 bis. Abonnements et paiements',
          '• Mon Salon propose trois plans : Free (gratuit : toutes les fonctionnalités sauf l\'assistante WhatsApp Zayna, les vidéos premium et la vérification WhatsApp des réservations en ligne ; équipe jusqu\'à 5 membres), Essentiel (Free + équipe illimitée), Business (Essentiel + assistante WhatsApp Zayna 1000 messages/mois inclus + vidéos premium + vérification WhatsApp des réservations en ligne).\n\n'
              '• Chaque salon démarre sur le plan Free. Le passage au plan Essentiel est proposé lors de l\'ajout d\'un 6e membre d\'équipe, et le passage au plan Business lors de l\'activation de l\'assistante Zayna.\n\n'
              '• Lorsque la boutique d\'applications le propose, le premier abonnement au plan Essentiel peut inclure une période d\'essai gratuite d\'un mois (le plan Business n\'inclut pas de période d\'essai). À la fin de l\'essai, l\'abonnement est facturé automatiquement, sauf annulation avant la fin de la période d\'essai.\n\n'
              '• Les abonnements Essentiel et Business sont facturés mensuellement via Apple In-App Purchase, Google Play Billing ou Stripe selon la plateforme.\n\n'
              '• Vous pouvez annuler votre abonnement à tout moment ; il reste actif jusqu\'à la fin de la période payée.',
        ),
        (
          '7 ter. Paiements en ligne via Stripe Connect',
          '• Tous les plans (Free, Essentiel, Business) peuvent activer les paiements par carte bancaire (incluant Apple Pay et Google Pay) pour leurs prestations et leurs produits boutique, via Stripe Connect Express.\n\n'
              '• Le salon connecte son propre compte Stripe et est le « merchant of record » pour toutes les transactions effectuées via son compte. Il est responsable de l\'exécution des prestations, de la TVA, des litiges et des chargebacks.\n\n'
              '• Pour chaque prestation, le salon peut configurer : aucun paiement, paiement intégral, acompte en pourcentage, ou acompte fixe au-delà d\'un seuil.\n\n'
              '• Pour chaque paiement par carte, des frais « tout compris » sont prélevés selon le plan : 10 % sur Free, 8 % sur Essentiel, 6 % sur Business, plus un petit montant fixe d\'environ 0,30 USD (ou son équivalent dans la devise du paiement). Ces frais incluent les frais bancaires de Stripe ; aucun autre frais n\'est prélevé.\n\n'
              '• Mon Salon ne stocke aucune donnée bancaire ; toutes les informations de carte transitent par les systèmes PCI-DSS Level 1 de Stripe.\n\n'
              '• Les salons en plan Business bénéficient également de l\'assistante WhatsApp IA Zayna avec 1000 messages/mois inclus ; au-delà, des packs bonus sont disponibles via Stripe.',
        ),
        (
          '8. Propriété intellectuelle',
          'Tous les contenus de l\'application (textes, images, logos, design) sont protégés par les droits de propriété intellectuelle. '
              'Toute reproduction ou utilisation sans autorisation est interdite.',
        ),
        (
          '9. Limitation de responsabilité',
          '• Mon Salon agit en tant qu\'intermédiaire entre les clients et les salons.\n\n'
              '• Nous ne sommes pas responsables de la qualité des prestations fournies par les salons.\n\n'
              '• L\'application est fournie « en l\'état », sans garantie de disponibilité permanente.',
        ),
        (
          '10. Résiliation',
          '• Vous pouvez supprimer votre compte à tout moment.\n\n'
              '• Nous nous réservons le droit de suspendre ou supprimer un compte en cas de non-respect des présentes conditions.',
        ),
        (
          '11. Modifications',
          'Nous nous réservons le droit de modifier ces conditions à tout moment. '
              'Les utilisateurs seront informés des modifications importantes. '
              'L\'utilisation continue de l\'application vaut acceptation des nouvelles conditions.',
        ),
        (
          '12. Contact',
          'Pour toute question relative à ces conditions, vous pouvez nous contacter à :\n\n'
              'Email : contact@monsalonmaroc.ma',
        ),
      ],
    );
  }
}

/// Shared layout of the legal documents (CGU, privacy policy): back button +
/// title + last-update date, then every section in one white card, separated
/// by thin dividers. Reading width is capped (MaxWidth) on tablet / desktop.
class LegalDocumentPage extends StatelessWidget {
  const LegalDocumentPage({
    super.key,
    required this.title,
    required this.updated,
    required this.sections,
  });

  final String title;
  final String updated;

  /// (section title, section body)
  final List<(String, String)> sections;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 40),
          child: MaxWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    RoundIconButton(
                      icon: Icons.chevron_left_rounded,
                      onTap: () => Navigator.pop(context),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            title,
                            style: AppText.title(24),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            updated,
                            style: AppText.body(
                              13,
                              w: FontWeight.w600,
                              c: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                AppCard(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var i = 0; i < sections.length; i++) ...[
                        if (i > 0)
                          const Divider(height: 28, color: AppColors.divider),
                        Text(
                          sections[i].$1,
                          style: AppText.body(15, w: FontWeight.w800),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          sections[i].$2,
                          style: AppText.body(
                            13.5,
                            c: AppColors.secondary600,
                            h: 1.6,
                          ),
                        ),
                      ],
                    ],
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
