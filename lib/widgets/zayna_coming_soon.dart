import 'package:flutter/material.dart';

import '../services/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import 'ds/ui.dart';

/// « Bientôt disponible » sheet shown instead of the Zayna screen while
/// [PlanConfig.zaynaAvailable] is false.
Future<void> showZaynaComingSoonSheet(BuildContext context) {
  final l = AppLocalizations.of(context);
  String tr(String k, String fb) => l?.tr(k) ?? fb;

  Widget feature(IconData icon, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          IconTile(icon, bg: AppColors.greenSoft, fg: AppColors.green, size: 32),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(text, style: AppText.body(14, h: 1.4)),
            ),
          ),
        ]),
      );

  return showContentSheet(
    context,
    title: tr('zayna_soon_title', 'Zayna arrive bientôt'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Pill(tr('zayna_soon_pill', 'Bientôt'),
              icon: Icons.schedule_rounded,
              bg: AppColors.goldBg,
              fg: AppColors.goldFg),
        ),
        const SizedBox(height: 12),
        Text(
          tr('zayna_soon_body',
              'Zayna, votre assistante WhatsApp, répondra à vos clientes directement sur le numéro WhatsApp de votre salon.'),
          style: AppText.body(14.5, h: 1.45),
        ),
        const SizedBox(height: 16),
        feature(Icons.event_available_rounded,
            tr('zayna_soon_f1', 'Elle prend les rendez-vous à votre place, jour et nuit.')),
        feature(Icons.forum_outlined,
            tr('zayna_soon_f2', 'Elle répond aux questions sur vos prestations, prix et horaires.')),
        feature(Icons.wb_sunny_outlined,
            tr('zayna_soon_f3', 'Elle vous envoie chaque matin le point de la journée.')),
        const SizedBox(height: 6),
        InfoBox(
          text: tr('zayna_soon_info',
              'Elle sera disponible avec le forfait Business dans une prochaine mise à jour de l\'app.'),
        ),
        const SizedBox(height: 16),
        PrimaryButton(tr('zayna_soon_ok', 'Compris'),
            height: 48, onTap: () => Navigator.pop(context)),
      ],
    ),
  );
}
