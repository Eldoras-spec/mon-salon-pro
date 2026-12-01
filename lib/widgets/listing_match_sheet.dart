// « C'est votre salon ? » — inscription classique : le nom ou le WhatsApp
// saisi à l'étape « Détails du salon » correspond à une fiche existante
// (CF findListingMatch). Maquette Claude Design « Onboarding Revendication »,
// option 2a : feuille en bas d'écran sur téléphone, fenêtre centrée sur le web.
import 'package:flutter/material.dart';

import '../services/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../utils/tablet_helper.dart';
import 'ds/ui.dart';

String _t(BuildContext c, String k, String fb) =>
    AppLocalizations.of(c)?.tr(k) ?? fb;

/// Shows the sheet. Returns the chosen placeId (« Oui, c'est mon salon »),
/// or null when the owner continues with a new salon / dismisses.
Future<String?> showListingMatchSheet(
  BuildContext context,
  List<Map<String, dynamic>> matches,
) {
  final content = _ListingMatchContent(matches: matches);
  if (isTablet(context)) {
    return showDialog<String>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 720),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(26, 24, 26, 24),
            child: SingleChildScrollView(child: content),
          ),
        ),
      ),
    );
  }
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(22, 8, 22, 24),
      child: SingleChildScrollView(child: content),
    ),
  );
}

class _ListingMatchContent extends StatefulWidget {
  final List<Map<String, dynamic>> matches;
  const _ListingMatchContent({required this.matches});

  @override
  State<_ListingMatchContent> createState() => _ListingMatchContentState();
}

class _ListingMatchContentState extends State<_ListingMatchContent> {
  String? _selected;

  @override
  void initState() {
    super.initState();
    if (widget.matches.length == 1) {
      _selected = widget.matches.first['placeId'] as String?;
    }
  }

  @override
  Widget build(BuildContext context) {
    final byPhone = widget.matches.any((m) => m['matchedBy'] == 'phone');
    final several = widget.matches.length > 1;
    final lead = byPhone
        ? _t(context, 'dup_by_phone', 'Ce numéro est celui de la fiche ci-dessous.')
        : _t(context, 'dup_by_name', 'Un salon porte déjà ce nom.');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Text(
              _t(context, 'dup_title', 'Votre salon est peut-être déjà sur Mon Salon'),
              style: AppText.title(23),
            ),
          ),
          const SizedBox(width: 12),
          RoundIconButton(
            icon: Icons.close_rounded,
            bg: AppColors.beige,
            size: 40,
            onTap: () => Navigator.pop(context),
          ),
        ]),
        const SizedBox(height: 8),
        Text(
          several ? '$lead ${_t(context, 'dup_pick', 'Touchez le vôtre.')}' : lead,
          style: AppText.body(14.5, h: 1.45),
        ),
        const SizedBox(height: 16),
        for (final m in widget.matches) ...[
          _card(m),
          const SizedBox(height: 10),
        ],
        const SizedBox(height: 6),
        PrimaryButton(
          _t(context, 'dup_yes', 'Oui, c\'est mon salon'),
          height: 50,
          onTap: _selected == null ? null : () => Navigator.pop(context, _selected),
        ),
        const SizedBox(height: 10),
        SoftButton(
          _t(context, 'dup_no', 'Non, créer un nouveau salon'),
          height: 50,
          onTap: () => Navigator.pop(context),
        ),
        const SizedBox(height: 14),
        Text(
          _t(context, 'dup_help',
              'En récupérant votre fiche, vous gardez vos avis Google et les clientes qui vous ont déjà trouvée sur Mon Salon.'),
          textAlign: TextAlign.center,
          style: AppText.muted(12.5),
        ),
      ],
    );
  }

  Widget _card(Map<String, dynamic> m) {
    final id = m['placeId'] as String?;
    final on = id != null && id == _selected;
    final rating = (m['googleRating'] as num?)?.toDouble();
    final count = (m['googleReviewCount'] as num?)?.toInt() ?? 0;
    final place = [m['address'], m['district'], m['city']]
        .whereType<String>()
        .where((s) => s.trim().isNotEmpty)
        .join(', ');
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: id == null ? null : () => setState(() => _selected = id),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: on ? AppColors.green : AppColors.border,
            width: on ? 2 : 1,
          ),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text((m['name'] ?? '') as String, style: AppText.title(19)),
              if (place.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(place, style: AppText.muted(13)),
              ],
              if (rating != null) ...[
                const SizedBox(height: 8),
                Row(children: [
                  const Icon(Icons.star_rounded, size: 17, color: AppColors.gold500),
                  const SizedBox(width: 4),
                  Text(
                    '${rating.toStringAsFixed(1).replaceAll('.', ',')} · $count ${_t(context, 'cl_reviews', 'avis')}',
                    style: AppText.body(13, w: FontWeight.w700),
                  ),
                  const SizedBox(width: 8),
                  Text('Google', style: AppText.muted(12)),
                ]),
              ],
            ]),
          ),
          if (widget.matches.length > 1) ...[
            const SizedBox(width: 10),
            Icon(
              on ? Icons.radio_button_checked : Icons.radio_button_off,
              color: on ? AppColors.green : AppColors.textDisabled,
            ),
          ],
        ]),
      ),
    );
  }
}
