import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/sub_ai_strings.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import 'ds/ui.dart';

/// ---------- Modèle ----------

enum AiAssistantState { loading, error, ready }

enum AiActionType { subscription, promo, noShow, price, inactiveClients, other }

/// Une carte d'action proposée par l'IA. `payload` sert à pré-remplir l'écran ouvert.
class AiAction {
  const AiAction({required this.id, required this.type, required this.title, required this.text, required this.buttonLabel, this.icon, this.secondaryLabel, this.payload = const {}, this.body, this.resolveOnTap = true, this.resolvedLabel});
  final String id;
  final AiActionType type;
  final String title, text, buttonLabel;

  /// Icône ; par défaut celle du type.
  final IconData? icon;

  /// Second bouton (ex. « Appeler » pour un risque no-show).
  final String? secondaryLabel;
  final Map<String, dynamic> payload;

  /// Contenu riche à la place de `text` (ex. `ProposedPlanPreview`).
  final Widget? body;

  /// `false` : le bouton principal appelle `onAction` sans fermer la carte (ex. « Voir la formule »).
  final bool resolveOnTap;

  /// Non nul : la carte affiche ce texte (ex. « Publiée ✓ ») puis disparaît.
  final String? resolvedLabel;
}

/// Pastille de chiffre clé (RDV du jour, revenu du jour, variation).
class AiChip {
  const AiChip({required this.icon, required this.label});
  final IconData icon;
  final String label;
}

class AiBar {
  const AiBar(this.label, this.value);
  final String label;
  final double value;
}

class AiMetric {
  const AiMetric({required this.label, required this.value, this.delta});
  final String label, value;

  /// Ex. « +8 % ».
  final String? delta;
}

/// Analyse compacte derrière « Voir l'analyse ».
class AiAnalysis {
  const AiAnalysis({this.months = const [], this.comparison = const [], this.insights = const []});

  /// Mini graphique : le dernier élément est le mois en cours.
  final List<AiBar> months;
  final List<AiMetric> comparison, insights;
}

/// ---------- Widget ----------

/// Carte « Assistant IA » de l'accueil (option B : carrousel de cartes d'action).
///
/// Au toucher d'un bouton : le callback part tout de suite, la carte affiche « Fait ✓ »
/// (ou « Ignoré »), puis se referme. Une carte traitée reste masquée tant que son `id`
/// figure dans [actions] ; retirez-la de la liste côté données pour la persistance.
class AiAssistantCarousel extends StatefulWidget {
  const AiAssistantCarousel({
    super.key,
    required this.state,
    this.summary = '',
    this.chips = const [],
    this.actions = const [],
    this.analysis,
    this.generatedLabel,
    this.onAction,
    this.onSecondaryAction,
    this.onDismiss,
    this.onRefresh,
    this.onRetry,
    this.cardWidth = 290,
  });

  final AiAssistantState state;

  /// Phrase de résumé (2 lignes max à l'écran).
  final String summary;
  final List<AiChip> chips;
  final List<AiAction> actions;
  final AiAnalysis? analysis;

  /// Ex. « Généré à 11:20 ».
  final String? generatedLabel;
  final ValueChanged<AiAction>? onAction, onSecondaryAction, onDismiss;
  final VoidCallback? onRefresh, onRetry;
  final double cardWidth;

  @override
  State<AiAssistantCarousel> createState() => _AiAssistantCarouselState();
}

enum _Phase { done, dismissed, fading, closing, gone }

class _AiAssistantCarouselState extends State<AiAssistantCarousel> {
  final _phase = <String, _Phase>{};
  final _label = <String, bool>{}; // true = « Fait ✓ », false = « Ignoré »
  final _timers = <Timer>[];
  bool _analysisOpen = false;

  @override
  void didUpdateWidget(AiAssistantCarousel old) {
    super.didUpdateWidget(old);
    final ids = widget.actions.map((a) => a.id).toSet();
    _phase.removeWhere((k, _) => !ids.contains(k));
    _label.removeWhere((k, _) => !ids.contains(k));
    for (final a in widget.actions) {
      if (a.resolvedLabel != null && !_phase.containsKey(a.id)) _start(a, done: true);
    }
  }

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    super.dispose();
  }

  void _resolve(AiAction a, {required bool done, ValueChanged<AiAction>? callback}) {
    if (_phase.containsKey(a.id)) return;
    setState(() => _start(a, done: done));
    callback?.call(a);
  }

  void _start(AiAction a, {required bool done}) {
    _phase[a.id] = done ? _Phase.done : _Phase.dismissed;
    _label[a.id] = done;
    void step(int ms, _Phase p) => _timers.add(Timer(Duration(milliseconds: ms), () {
          if (mounted && _phase.containsKey(a.id)) setState(() => _phase[a.id] = p);
        }));
    step(900, _Phase.fading);
    step(1150, _Phase.closing);
    step(1500, _Phase.gone);
  }

  String _t(String k, [Map<String, Object> p = const {}]) => trS(context, k, p);

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final sub = switch (w.state) {
      AiAssistantState.loading => _t('ai.loading'),
      AiAssistantState.error => null,
      AiAssistantState.ready => w.generatedLabel,
    };
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AppColors.beige, borderRadius: BorderRadius.circular(AppRadius.card), border: Border.all(color: AppColors.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const IconTile(Icons.auto_awesome, bg: AppColors.greenDark, fg: AppColors.greenMint, radius: 19),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(_t('ai.title'), style: AppText.body(15, w: FontWeight.w700)),
              if (sub != null) Text(sub, style: AppText.muted(12)),
            ]),
          ),
          Semantics(label: _t('ai.refresh'), button: true, child: RoundIconButton(icon: Icons.refresh_rounded, onTap: w.state == AiAssistantState.loading ? null : w.onRefresh)),
        ]),
        const SizedBox(height: 14),
        ...switch (w.state) {
          AiAssistantState.loading => [const _AiSkeleton()],
          AiAssistantState.error => [_error()],
          AiAssistantState.ready => _ready(),
        },
      ]),
    );
  }

  Widget _error() => Material(
        color: AppColors.redBg,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: widget.onRetry,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
            child: Column(children: [
              const Icon(Icons.wifi_off_rounded, color: AppColors.redFg),
              const SizedBox(height: 8),
              Text(_t('ai.error.title'), textAlign: TextAlign.center, style: AppText.body(14.5, w: FontWeight.w700, c: AppColors.redFg)),
              const SizedBox(height: 4),
              Text(_t('ai.error.retry'), textAlign: TextAlign.center, style: AppText.body(13, c: const Color(0xFF5A2A20))),
            ]),
          ),
        ),
      );

  List<Widget> _ready() {
    final w = widget;
    final visible = w.actions.where((a) => _phase[a.id] != _Phase.gone).toList();
    final pending = w.actions.where((a) => !_phase.containsKey(a.id)).length;
    final an = w.analysis;
    return [
      if (w.summary.isNotEmpty) Text(w.summary, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.body(14, w: FontWeight.w600, h: 1.5)),
      if (w.chips.isNotEmpty) ...[
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [for (final c in w.chips) _KeyChip(c)]),
      ],
      const SizedBox(height: 14),
      if (visible.isEmpty)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          decoration: BoxDecoration(color: AppColors.greenLight, borderRadius: BorderRadius.circular(18)),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            const Icon(Icons.check_rounded, size: 18, color: AppColors.greenOk),
            const SizedBox(width: 10),
            Flexible(child: Text(_t('ai.empty'), style: AppText.body(14.5, w: FontWeight.w700, c: AppColors.greenDark))),
          ]),
        )
      else ...[
        Row(children: [
          Expanded(child: Text(_t('ai.todo').toUpperCase(), style: AppText.label())),
          Text(_t(pending > 1 ? 'ai.count.many' : 'ai.count.one', {'n': pending}), style: AppText.body(12, w: FontWeight.w700, c: AppColors.textMuted)),
        ]),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final a in visible)
                _ActionCard(
                  key: ValueKey(a.id),
                  action: a,
                  width: w.cardWidth,
                  phase: _phase[a.id],
                  doneLabel: (_label[a.id] ?? true) ? (a.resolvedLabel ?? _t('ai.done')) : _t('ai.dismissed'),
                  done: _label[a.id] ?? true,
                  dismissLabel: _t('ai.dismiss'),
                  onPrimary: () => a.resolveOnTap ? _resolve(a, done: true, callback: w.onAction) : w.onAction?.call(a),
                  onSecondary: () => _resolve(a, done: true, callback: w.onSecondaryAction),
                  onDismiss: () => _resolve(a, done: false, callback: w.onDismiss),
                ),
            ]),
          ),
        ),
      ],
      if (an != null) ...[
        const SizedBox(height: 6),
        Center(
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: () => setState(() => _analysisOpen = !_analysisOpen),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: AppSpace.minTouch),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(_t(_analysisOpen ? 'ai.analysis.hide' : 'ai.analysis.show'), style: AppText.body(13.5, w: FontWeight.w700, c: AppColors.greenOk)),
                  const SizedBox(width: 6),
                  Icon(_analysisOpen ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.greenOk),
                ]),
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 250),
          alignment: Alignment.topCenter,
          child: _analysisOpen ? Padding(padding: const EdgeInsets.only(top: 4), child: _AnalysisPanel(an, compareTitle: _t('ai.analysis.compare'), insightsTitle: _t('ai.analysis.insights'))) : const SizedBox(width: double.infinity),
        ),
      ],
    ];
  }
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({super.key, required this.action, required this.width, required this.phase, required this.doneLabel, required this.done, required this.dismissLabel, required this.onPrimary, required this.onSecondary, required this.onDismiss});
  final AiAction action;
  final double width;
  final _Phase? phase;
  final String doneLabel, dismissLabel;
  final bool done;
  final VoidCallback onPrimary, onSecondary, onDismiss;

  static (IconData, Color, Color) _tone(AiActionType t) => switch (t) {
        AiActionType.subscription => (Icons.autorenew_rounded, AppColors.greenLight, AppColors.greenOk),
        AiActionType.promo => (Icons.sell_outlined, AppColors.orangeBg, AppColors.orangeFg),
        AiActionType.noShow => (Icons.warning_amber_rounded, AppColors.redBg, AppColors.redFg),
        AiActionType.price => (Icons.content_cut, AppColors.goldBg, AppColors.goldFg),
        AiActionType.inactiveClients => (Icons.favorite_outline, AppColors.plumBg, AppColors.plumFg),
        AiActionType.other => (Icons.auto_awesome, AppColors.greenLight, AppColors.greenOk),
      };

  @override
  Widget build(BuildContext context) {
    final a = action;
    final tone = _tone(a.type);
    final idle = phase == null;
    final closed = phase == _Phase.closing || phase == _Phase.gone;
    final faded = phase == _Phase.fading || closed;

    final content = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        IconTile(a.icon ?? tone.$1, bg: tone.$2, fg: tone.$3, size: 36),
        const SizedBox(width: 10),
        Expanded(child: Text(a.title, style: AppText.body(14.5, w: FontWeight.w700, h: 1.3))),
      ]),
      const SizedBox(height: 10),
      a.body ?? Text(a.text, style: AppText.body(13, c: const Color(0xFF5E6B57), h: 1.45)),
      const SizedBox(height: 10),
      const Spacer(),
      PrimaryButton(a.buttonLabel, height: 44, onTap: onPrimary),
      const SizedBox(height: 4),
      Row(children: [
        if (a.secondaryLabel != null) SoftButton(a.secondaryLabel!, icon: Icons.phone_outlined, height: 44, expand: false, onTap: onSecondary),
        const Spacer(),
        LinkText(dismissLabel, color: AppColors.textMuted, onTap: onDismiss),
      ]),
    ]);

    final card = Padding(
      padding: const EdgeInsetsDirectional.only(end: 10),
      child: SizedBox(
        width: width,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(18), boxShadow: AppShadows.card),
          child: Stack(fit: StackFit.passthrough, children: [
            Visibility(visible: idle, maintainSize: true, maintainAnimation: true, maintainState: true, child: content),
            if (!idle)
              Positioned.fill(
                child: Center(
                  child: Semantics(liveRegion: true, child: Text(doneLabel, style: AppText.body(15, w: FontWeight.w800, c: done ? AppColors.greenOk : AppColors.textMuted))),
                ),
              ),
          ]),
        ),
      ),
    );

    return AnimatedSize(
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeInOut,
      alignment: AlignmentDirectional.centerStart,
      clipBehavior: Clip.hardEdge,
      child: closed ? const SizedBox(width: 0) : AnimatedOpacity(duration: const Duration(milliseconds: 220), opacity: faded ? 0 : 1, child: card),
    );
  }
}

class _KeyChip extends StatelessWidget {
  const _KeyChip(this.chip);
  final AiChip chip;
  @override
  Widget build(BuildContext context) => Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.border)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(chip.icon, size: 14, color: AppColors.greenOk),
          const SizedBox(width: 6),
          Text(chip.label, style: AppText.body(12.5, w: FontWeight.w700)),
        ]),
      );
}

class _AnalysisPanel extends StatelessWidget {
  const _AnalysisPanel(this.a, {required this.compareTitle, required this.insightsTitle});
  final AiAnalysis a;
  final String compareTitle, insightsTitle;

  Widget _row(AiMetric m, bool first) => Container(
        constraints: const BoxConstraints(minHeight: 32),
        decoration: BoxDecoration(border: first ? null : const Border(top: BorderSide(color: AppColors.divider))),
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Expanded(child: Text(m.label, style: AppText.body(13, w: FontWeight.w600, c: AppColors.textMuted))),
          const SizedBox(width: 8),
          Text(m.value, style: AppText.body(13.5, w: FontWeight.w700)),
          if (m.delta != null) ...[const SizedBox(width: 8), Pill(m.delta!, bg: AppColors.greenLight, fg: AppColors.greenOk, height: 22)],
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final max = a.months.fold<double>(0, (m, b) => b.value > m ? b.value : m);
    Widget box(String title, List<Widget> children) => Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(18)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Text(title.toUpperCase(), style: AppText.label()), const SizedBox(height: 10), ...children]),
        );
    final compare = box(compareTitle, [
      if (a.months.isNotEmpty)
        SizedBox(
          height: 58,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var i = 0; i < a.months.length; i++)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                    Container(
                      height: max <= 0 ? 2 : (a.months[i].value / max * 38).clamp(2, 38).toDouble(),
                      constraints: const BoxConstraints(maxWidth: 28),
                      decoration: BoxDecoration(color: i == a.months.length - 1 ? AppColors.green : const Color(0xFFCFE0C5), borderRadius: BorderRadius.circular(5)),
                    ),
                    const SizedBox(height: 4),
                    Text(a.months[i].label, maxLines: 1, style: AppText.body(10, w: FontWeight.w700, c: AppColors.textMuted)),
                  ]),
                ),
              ),
          ]),
        ),
      if (a.months.isNotEmpty && a.comparison.isNotEmpty) const SizedBox(height: 10),
      for (var i = 0; i < a.comparison.length; i++) _row(a.comparison[i], i == 0 && a.months.isEmpty),
    ]);
    final insights = box(insightsTitle, [for (var i = 0; i < a.insights.length; i++) _row(a.insights[i], i == 0)]);
    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth >= 560) {
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: compare), const SizedBox(width: 10), Expanded(child: insights)]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [compare, const SizedBox(height: 10), insights]);
    });
  }
}

class _AiSkeleton extends StatelessWidget {
  const _AiSkeleton();
  @override
  Widget build(BuildContext context) {
    Widget bar(double w, double h, [double r = 6, Color c = const Color(0xFFE2DCD0)]) => Container(width: w, height: h, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(r)));
    return ExcludeSemantics(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        FractionallySizedBox(widthFactor: .92, child: bar(double.infinity, 12)),
        const SizedBox(height: 7),
        FractionallySizedBox(widthFactor: .64, child: bar(double.infinity, 12)),
        const SizedBox(height: 12),
        Row(children: [bar(78, 32, 16), const SizedBox(width: 8), bar(96, 32, 16), const SizedBox(width: 8), bar(110, 32, 16)]),
        const SizedBox(height: 12),
        bar(double.infinity, 128, 18, const Color(0xFFE8E2D7)),
      ]),
    );
  }
}
