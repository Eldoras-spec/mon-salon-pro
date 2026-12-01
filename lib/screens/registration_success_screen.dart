import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'claim_onboarding_screen.dart' show InstallAppCard;

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../services/app_localizations.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import 'login_screen.dart' show AuthScaffold;

class RegistrationSuccessScreen extends StatefulWidget {
  final bool isOwner;

  const RegistrationSuccessScreen({super.key, this.isOwner = true});

  @override
  State<RegistrationSuccessScreen> createState() =>
      _RegistrationSuccessScreenState();
}

class _RegistrationSuccessScreenState extends State<RegistrationSuccessScreen> {
  void _goToDashboard() {
    Navigator.of(
      context,
      rootNavigator: true,
    ).popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    // Salon already created: system back must go to the dashboard, never
    // back into the onboarding steps (which would re-create it).
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goToDashboard();
      },
      child: AuthScaffold(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: isTablet(context) ? 0 : 40),
            // Success icon
            Center(
              child: Container(
                width: 88,
                height: 88,
                decoration: const BoxDecoration(
                  color: AppColors.greenLight,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.check_rounded, size: 44, color: AppColors.greenOk),
              ),
            ),
            const SizedBox(height: 20),

            // Title & Subtitle
            Text(
              widget.isOwner
                  ? (l?.tr('success_title') ?? 'Tout est prêt !')
                  : (l?.tr('success_welcome') ?? 'Bienvenue sur Mon Salon !'),
              style: AppText.title(28),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            Text(
              widget.isOwner
                  ? (l?.tr('success_message') ?? 'Votre profil salon a été créé avec succès. Vous pouvez maintenant recevoir des réservations.')
                  : (l?.tr('success_client_message') ?? 'Votre compte a été créé. Vous êtes prêt à découvrir et réserver les meilleurs professionnels près de chez vous.'),
              style: AppText.body(15, c: AppColors.textMuted, h: 1.5),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),

            // Summary card
            AppCard(
              color: isTablet(context) ? AppColors.cream : AppColors.white,
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SectionLabel(
                    widget.isOwner
                        ? (l?.tr('success_recap') ?? 'RÉCAPITULATIF')
                        : (l?.tr('success_account_details') ?? 'DÉTAILS DU COMPTE'),
                  ),
                  const SizedBox(height: 6),
                  if (widget.isOwner) ...[
                    _buildSummaryItem(
                      l?.tr('success_profile_created') ?? 'Profil créé',
                      l?.tr('success_salon_online') ?? 'Votre salon est en ligne',
                    ),
                    const SizedBox(height: 14),
                    _buildSummaryItem(
                      l?.tr('success_services_configured') ?? 'Services configurés',
                      l?.tr('success_services_ready') ?? 'Vos services sont prêts',
                    ),
                    const SizedBox(height: 14),
                    _buildSummaryItem(
                      l?.tr('success_team_added') ?? 'Équipe ajoutée',
                      l?.tr('success_team_assigned') ?? 'Vos employés sont assignés',
                    ),
                  ] else ...[
                    _buildSummaryItem(
                      l?.tr('success_profile_active') ?? 'Profil actif',
                      l?.tr('success_standard_member') ?? 'Membre standard',
                    ),
                    const SizedBox(height: 14),
                    _buildSummaryItem(
                      l?.tr('success_email_verified') ?? 'Email vérifié',
                      l?.tr('success_account_ready') ?? 'Compte prêt à utiliser',
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 28),

            // Inscription par le site : inviter à installer l'app.
            if (kIsWeb && widget.isOwner) ...[
              const InstallAppCard(),
              const SizedBox(height: 16),
            ],

            // Action button
            PrimaryButton(
              widget.isOwner
                  ? (l?.tr('success_go_dashboard') ?? 'Aller au tableau de bord')
                  : (l?.tr('success_discover_salons') ?? 'Découvrir les salons'),
              icon: widget.isOwner ? Icons.arrow_forward_rounded : Icons.search_rounded,
              onTap: _goToDashboard,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryItem(String title, String subtitle) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const IconTile(
          Icons.check_rounded,
          bg: AppColors.greenLight,
          fg: AppColors.greenOk,
          size: 30,
          radius: 15,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: AppText.body(14.5, w: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(subtitle, style: AppText.muted(12.5)),
            ],
          ),
        ),
      ],
    );
  }
}
