import 'package:flutter/material.dart';

import '../services/app_localizations.dart';
import '../theme/app_colors.dart';

// Colours from the app theme (Claude Design option 1b, 2026-12-02).
const Color _kGreen = AppColors.green;
const Color _kGreenOk = AppColors.greenOk;
const Color _kGreenSoft = AppColors.greenSoft;
const Color _kText = AppColors.greenDeep;
const Color _kMuted = AppColors.textMuted;
const Color _kCream = AppColors.cream;
const Color _kGoldBg = AppColors.goldBg;
const Color _kGoldPill = AppColors.gold;
const Color _kGoldPillFg = Color(0xFF3A2E10);
const Color _kRedBg = AppColors.redBg;
const Color _kRedFg = AppColors.redFg;
const Color _kRedText = Color(0xFF7A2F22);
const Color _kCard = AppColors.white;
const double _kCardRadius = 20;
const double _kBlockRadius = 14;
const double _kRowRadius = 10;
const double _kRateRadius = 12;

/// Valeurs des clés de traduction (à déplacer dans vos fichiers l10n).
/// `{plan}` et `{n}` sont remplacés par la carte.


/// Contenu des plans (cumulatif : chaque plan inclut le précédent).
const List<String> _kPlanOrder = ['free', 'essentiel', 'business'];
const Map<String, List<String>> _kPlanFeatures = {
  'free': [],
  'essentiel': ['unlimited_rdv', 'wa_reminders', 'priority_support'],
  'business': [
    'unlimited_rdv', 'wa_reminders', 'priority_support',
    'videos', 'booking_verif', 'ai_assistant', 'badge',
  ],
};
const Map<String, int> _kCardRate = {'free': 10, 'essentiel': 8, 'business': 6};

/// « Ce qui change » card of the change-plan screen: features gained (« Nouveau »
/// pill), card-payment rate before -> after, and on a downgrade a « Vous n'aurez
/// plus » block. Built from [currentPlan] and [targetPlan] alone; keep
/// [_kPlanFeatures] / [_kCardRate] in line with the plan.* copy.
class PlanChangesCard extends StatelessWidget {
  const PlanChangesCard({
    super.key,
    required this.currentPlan,
    required this.targetPlan,
    this.textDirection,
  });

  /// 'free', 'essentiel' ou 'business'.
  final String currentPlan;
  final String targetPlan;

  /// Optionnel : force le sens (sinon hérité du contexte, RTL en arabe).
  final TextDirection? textDirection;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    String t(String key) => l?.tr(key) ?? key;
    String rate(int n) => t('plan_changes_rate_fmt').replaceAll('{n}', '$n');
    final from = _kPlanOrder.indexOf(currentPlan);
    final to = _kPlanOrder.indexOf(targetPlan);
    if (from < 0 || to < 0 || from == to) return const SizedBox.shrink();

    final up = to > from;
    final cur = _kPlanFeatures[currentPlan]!;
    final tgt = _kPlanFeatures[targetPlan]!;
    final gained = tgt.where((f) => !cur.contains(f)).toList();
    final lost = cur.where((f) => !tgt.contains(f)).toList();
    final planName = t('plan_name_$targetPlan');
    final footer = up ? t('plan_changes_base_$currentPlan') : t('plan_changes_kept_$targetPlan');

    final card = Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(_kCardRadius),
        boxShadow: const [
          BoxShadow(color: Color(0x0A2E3A28), blurRadius: 2, offset: Offset(0, 1)),
          BoxShadow(color: Color(0x0F2E3A28), blurRadius: 24, offset: Offset(0, 8)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Label(
            t(up ? 'plan_changes_title_up' : 'plan_changes_title_down').replaceAll('{plan}', planName),
            color: _kGreen,
          ),
          const SizedBox(height: 8),
          for (final f in gained) ...[
            _NewRow(text: t('plan_feat_$f'), pill: t('plan_changes_new')),
            const SizedBox(height: 8),
          ],
          if (lost.isNotEmpty) ...[
            _LostBlock(title: t('plan_changes_lost'), items: [for (final f in lost) t('plan_feat_$f')]),
            const SizedBox(height: 8),
          ],
          _RateRow(
            label: t('plan_changes_card_rate'),
            before: rate(_kCardRate[currentPlan]!),
            after: rate(_kCardRate[targetPlan]!),
            better: _kCardRate[targetPlan]! < _kCardRate[currentPlan]!,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.check, size: 14, color: _kMuted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  footer,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: _kMuted, height: 1.35),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    return textDirection == null ? card : Directionality(textDirection: textDirection!, child: card);
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text, {required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Text(
        text.toUpperCase(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 1.2, color: color),
      );
}

class _NewRow extends StatelessWidget {
  const _NewRow({required this.text, required this.pill});
  final String text;
  final String pill;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 34),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(color: _kGreenSoft, borderRadius: BorderRadius.circular(_kRowRadius)),
      child: Row(
        children: [
          const Icon(Icons.check, size: 15, color: _kGreenOk),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: _kText),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            height: 20,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: _kGoldPill, borderRadius: BorderRadius.circular(10)),
            child: Text(pill, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: _kGoldPillFg)),
          ),
        ],
      ),
    );
  }
}

class _LostBlock extends StatelessWidget {
  const _LostBlock({required this.title, required this.items});
  final String title;
  final List<String> items;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: _kRedBg, borderRadius: BorderRadius.circular(_kBlockRadius)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Label(title, color: _kRedFg),
          const SizedBox(height: 4),
          for (final it in items)
            SizedBox(
              height: 28,
              child: Row(
                children: [
                  const Icon(Icons.close, size: 15, color: _kRedFg),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      it,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: _kRedText,
                        decoration: TextDecoration.lineThrough,
                        decorationColor: _kRedText,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _RateRow extends StatelessWidget {
  const _RateRow({required this.label, required this.before, required this.after, required this.better});
  final String label;
  final String before;
  final String after;
  final bool better;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Container(
      constraints: const BoxConstraints(minHeight: 44),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: better ? _kGoldBg : _kCream,
        borderRadius: BorderRadius.circular(_kRateRadius),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13.5, color: _kText),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            before,
            style: const TextStyle(
              fontSize: 13.5,
              color: _kMuted,
              decoration: TextDecoration.lineThrough,
              decorationColor: _kMuted,
            ),
          ),
          const SizedBox(width: 4),
          Icon(rtl ? Icons.chevron_left : Icons.chevron_right, size: 16, color: _kMuted),
          const SizedBox(width: 4),
          Text(
            after,
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: better ? _kGreenOk : _kRedFg),
          ),
        ],
      ),
    );
  }
}
