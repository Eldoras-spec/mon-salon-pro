import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../services/app_localizations.dart';
import '../widgets/ds/responsive.dart';
import '../config/site_config.dart';
import '../widgets/ds/ui.dart';

class ForceUpdateScreen extends StatelessWidget {
  const ForceUpdateScreen({super.key});

  static const _appStoreUrl = 'https://apps.apple.com/ma/app/mon-salon-pro/id6760326230';
  static const _playStoreUrl = 'https://play.google.com/store/apps/details?id=com.blagence.monsalonpro';

  void _openStore() {
    // Desktop builds have no store: send them to the download page instead
    // of the Play Store.
    final url = kIsWeb
        ? '$kSiteOrigin/'
        : Platform.isIOS
        ? _appStoreUrl
        : Platform.isAndroid
            ? _playStoreUrl
            : '$kSiteOrigin/download.html';
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        child: CenteredPanel(
          child: Column(
            children: [
              Container(
                width: 88,
                height: 88,
                decoration: const BoxDecoration(
                  color: AppColors.greenSoft,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.system_update_alt_rounded,
                  size: 38,
                  color: AppColors.green,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                l?.tr('force_update_title') ?? 'Mise à jour requise',
                style: AppText.title(28),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Text(
                l?.tr('force_update_message') ?? 'Une nouvelle version de Mon Salon est disponible. Veuillez mettre à jour pour continuer.',
                style: AppText.body(15, c: AppColors.textMuted, h: 1.5),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              PrimaryButton(
                l?.tr('force_update_button') ?? 'Mettre à jour',
                onTap: _openStore,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
