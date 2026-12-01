import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/sub_ai_strings.dart';
import '../models/subscription_models.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import 'ai_assistant_carousel.dart';
import 'ds/ui.dart';

/// ---------- Modèle ----------

enum PlanProposalState { loading, notEnoughData, ready, published }

/// Formule pré-configurée par l'assistant à partir de l'historique du salon.
class PlanProposal {
  const PlanProposal({required this.draft, this.fillPercent, this.unitPrices = const {}, this.weeksAnalysed = 8, this.estimateSubscribers = 20});

  /// Nom, jours, plage horaire, prestations et prix proposés.
  final SubscriptionPlan draft;

  /// Taux de remplissage actuel des créneaux proposés (0–100). Null = inconnu : la ligne est masquée.
  final int? fillPercent;

  /// Prix normal à l'unité par `serviceId`, pour le rappel « au lieu de … ».
  final Map<String, double> unitPrices;
  final int weeksAnalysed, estimateSubscribers;

  double normalPrice(SubscriptionPlan p) => p.services.fold<double>(0, (s, x) => s + (x.quantityPerMonth ?? 0) * (unitPrices[x.serviceId] ?? 0));
}

String _hm(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

/// Carte du carrousel IA : à placer dans `AiAssistantCarousel.actions`.
/// « Voir la formule » appelle `onAction` sans fermer la carte ; passez `published: true`
/// après publication pour afficher « Publiée ✓ » puis la faire disparaître.
AiAction proposedPlanAction(BuildContext context, {required PlanProposal proposal, required MoneyFormatter formatMoney, bool published = false}) => AiAction(
      id: 'plan-proposal',
      type: AiActionType.subscription,
      title: trS(context, 'prop.card.title'),
      text: '',
      buttonLabel: trS(context, 'prop.card.cta'),
      resolveOnTap: false,
      resolvedLabel: published ? trS(context, 'prop.published') : null,
      body: ProposedPlanPreview(proposal: proposal, formatMoney: formatMoney),
    );

/// ---------- 1. Mini-aperçu (corps de la carte du carrousel) ----------

class ProposedPlanPreview extends StatelessWidget {
  const ProposedPlanPreview({super.key, required this.proposal, required this.formatMoney});
  final PlanProposal proposal;
  final MoneyFormatter formatMoney;

  @override
  Widget build(BuildContext context) {
    final p = proposal.draft;
    final days = p.slots.weekdays.toList()..sort();
    final range = p.slots.ranges.isEmpty ? null : p.slots.ranges.first;
    final n = proposal.estimateSubscribers;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Wrap(spacing: 5, runSpacing: 5, children: [
        for (final d in days) Pill(trS(context, 'sub.day$d'), bg: AppColors.greenDark, fg: AppColors.cream, height: 26),
        if (range != null) Pill('${_hm(range.startMinutes)}–${_hm(range.endMinutes)}', icon: Icons.schedule_rounded, height: 26),
      ]),
      if (proposal.fillPercent != null) ...[
        const SizedBox(height: 10),
        Text(trS(context, 'prop.card.fill', {'pct': proposal.fillPercent!}), style: AppText.body(13, w: FontWeight.w600, h: 1.35)),
        const SizedBox(height: 6),
        ProgressBar(proposal.fillPercent! / 100),
      ],
      const SizedBox(height: 10),
      for (final s in p.services)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(children: [
            const Icon(Icons.content_cut, size: 15, color: AppColors.green),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                s.unlimited ? trS(context, 'sub.content.unlimited', {'name': s.name}) : trS(context, 'prop.card.service', {'name': s.name, 'n': s.quantityPerMonth!}),
                style: AppText.body(13, w: FontWeight.w600),
              ),
            ),
          ]),
        ),
      const SizedBox(height: 6),
      Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        Text(formatMoney(p.monthlyPrice, p.currency), style: AppText.display(24)),
        const SizedBox(width: 6),
        Text(trS(context, 'sub.perMonth'), style: AppText.body(12.5, w: FontWeight.w600, c: AppColors.textMuted)),
      ]),
      const SizedBox(height: 10),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: AppColors.greenLight, borderRadius: BorderRadius.circular(12)),
        child: Text(trS(context, 'prop.card.estimate', {'n': n, 'amount': formatMoney(n * p.monthlyPrice, p.currency)}), style: AppText.body(12.5, w: FontWeight.w700, c: AppColors.greenDark, h: 1.3)),
      ),
    ]);
  }
}

/// ---------- 2. Formule proposée (contenu de la feuille et de la carte de page) ----------

class ProposedPlanForm extends StatefulWidget {
  const ProposedPlanForm({
    super.key,
    required this.proposal,
    required this.gate,
    required this.formatMoney,
    required this.onPublish,
    required this.onCustomize,
    required this.onActivatePayments,
    this.onClose,
    this.simulatorSteps = const [10, 20, 50],
  });

  final PlanProposal proposal;
  final PayoutGate gate;
  final MoneyFormatter formatMoney;

  /// Publie la formule (statut `published`). Si le Future échoue, le formulaire reste ouvert.
  final Future<void> Function(SubscriptionPlan plan) onPublish;

  /// Ouvre l'éditeur existant, pré-rempli avec la formule telle que modifiée ici.
  final ValueChanged<SubscriptionPlan> onCustomize;

  /// Ouvre l'écran Paiements existant.
  final VoidCallback onActivatePayments;

  /// Feuille uniquement : bouton fermer, et fermeture automatique après « Publiée ✓ ».
  final VoidCallback? onClose;
  final List<int> simulatorSteps;

  @override
  State<ProposedPlanForm> createState() => _ProposedPlanFormState();
}

class _ProposedPlanFormState extends State<ProposedPlanForm> {
  late SubscriptionPlan _plan = widget.proposal.draft;
  late final _name = TextEditingController(text: _plan.name);
  late final _price = TextEditingController(text: _plan.monthlyPrice.round().toString());
  late int _sim = widget.simulatorSteps.contains(widget.proposal.estimateSubscribers) ? widget.proposal.estimateSubscribers : widget.simulatorSteps[widget.simulatorSteps.length ~/ 2];
  bool _busy = false, _published = false;

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    super.dispose();
  }

  String _t(String k, [Map<String, Object> p = const {}]) => trS(context, k, p);
  double get _priceValue => double.tryParse(_price.text) ?? 0;
  SubscriptionPlan get _current => _plan.copyWith(name: _name.text.trim(), monthlyPrice: _priceValue);
  TimeRange get _range => _plan.slots.ranges.isEmpty ? const TimeRange(600, 780) : _plan.slots.ranges.first;

  void _toggleDay(int d) {
    final days = {..._plan.slots.weekdays};
    days.contains(d) ? days.remove(d) : days.add(d);
    setState(() => _plan = _plan.copyWith(slots: ValidSlots(weekdays: days, ranges: _plan.slots.ranges)));
  }

  Future<void> _pickTime({required bool start}) async {
    final r = _range, m = start ? r.startMinutes : r.endMinutes;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60));
    if (t == null || !mounted) return;
    final v = t.hour * 60 + t.minute;
    var s = start ? v : r.startMinutes, e = start ? r.endMinutes : v;
    if (e <= s) start ? e = (s + 60).clamp(0, 1439).toInt() : s = (e - 60).clamp(0, 1439).toInt();
    setState(() => _plan = _plan.copyWith(slots: ValidSlots(weekdays: _plan.slots.weekdays, ranges: [TimeRange(s, e), ..._plan.slots.ranges.skip(1)])));
  }

  void _qty(int i, int delta) {
    final list = [..._plan.services];
    list[i] = list[i].withQuantity(((list[i].quantityPerMonth ?? 1) + delta).clamp(1, 31).toInt());
    setState(() => _plan = _plan.copyWith(services: list));
  }

  Future<void> _publish() async {
    if (_busy || !widget.gate.canPublish) return;
    setState(() => _busy = true);
    try {
      await widget.onPublish(_current.copyWith(status: PlanStatus.published));
      if (!mounted) return;
      setState(() => _published = true);
      if (widget.onClose != null) {
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        if (mounted) widget.onClose!();
      }
    } catch (_) {
      // L'erreur est déjà signalée par onPublish (message) : le formulaire reste ouvert.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _label(String s) => Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(s, style: AppText.body(12.5, w: FontWeight.w600, c: AppColors.textMuted)));

  Widget _box({required Widget child, double height = 48, bool strong = false, EdgeInsetsGeometry padding = const EdgeInsets.symmetric(horizontal: 14)}) => Container(
        constraints: BoxConstraints(minHeight: height),
        padding: padding,
        alignment: AlignmentDirectional.centerStart,
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: strong ? AppColors.green : AppColors.border, width: strong ? 2 : 1)),
        child: child,
      );

  static const _bare = InputDecoration(border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, isDense: true, filled: false, contentPadding: EdgeInsets.zero);

  Widget _timeBox(int minutes, {required bool start}) => InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _pickTime(start: start),
        child: _box(
          child: Row(children: [
            Expanded(child: Text(_hm(minutes), style: AppText.body(14.5, w: FontWeight.w700))),
            const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.textMuted),
          ]),
        ),
      );

  Widget _stepBtn(IconData icon, VoidCallback onTap, String label) => Semantics(
        label: label,
        button: true,
        child: InkResponse(
          onTap: onTap,
          radius: 22,
          child: SizedBox(
            width: AppSpace.minTouch,
            height: AppSpace.minTouch,
            child: Center(child: Container(width: 32, height: 32, decoration: const BoxDecoration(color: AppColors.beige, shape: BoxShape.circle), child: Icon(icon, size: 16, color: AppColors.greenDeep))),
          ),
        ),
      );

  List<Widget> _left() => [
        _label(_t('sub.name')),
        _box(
          child: Row(children: [
            Expanded(child: TextField(
 inputFormatters: [LengthLimitingTextInputFormatter(2000)],controller: _name, style: AppText.body(14.5, w: FontWeight.w700), decoration: _bare, textInputAction: TextInputAction.done)),
            const Icon(Icons.edit_outlined, size: 16, color: AppColors.textMuted),
          ]),
        ),
        const SizedBox(height: 14),
        _label(_t('sub.days')),
        Row(children: [
          for (var d = 1; d <= 7; d++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2.5),
                child: _DayPill(label: _t('sub.day$d'), selected: _plan.slots.weekdays.contains(d), onTap: () => _toggleDay(d)),
              ),
            ),
        ]),
        const SizedBox(height: 14),
        _label(_t('prop.timeRange')),
        Row(children: [
          Expanded(child: _timeBox(_range.startMinutes, start: true)),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text(_t('sub.to'), style: AppText.body(13, w: FontWeight.w600, c: AppColors.textMuted))),
          Expanded(child: _timeBox(_range.endMinutes, start: false)),
        ]),
        const SizedBox(height: 14),
        _label(_t('sub.services')),
        for (var i = 0; i < _plan.services.length; i++)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
            child: _box(
              height: 56,
              padding: const EdgeInsetsDirectional.only(start: 10, end: 6),
              child: Row(children: [
                const IconTile(Icons.content_cut, bg: AppColors.goldBg, fg: AppColors.goldFg, size: 36),
                const SizedBox(width: 10),
                Expanded(child: Text(_plan.services[i].name, style: AppText.body(14.5, w: FontWeight.w700))),
                if (_plan.services[i].unlimited)
                  Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: Pill(_t('sub.unlimited'), bg: AppColors.greenLight, fg: AppColors.greenOk))
                else ...[
                  _stepBtn(Icons.remove_rounded, () => _qty(i, -1), '−'),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 62),
                    child: Text(_t('sub.qtyPerMonth', {'n': _plan.services[i].quantityPerMonth!}), textAlign: TextAlign.center, style: AppText.body(13.5, w: FontWeight.w700)),
                  ),
                  _stepBtn(Icons.add_rounded, () => _qty(i, 1), '+'),
                ],
              ]),
            ),
          ),
      ];

  List<Widget> _right() {
    final cur = _plan.currency, money = widget.formatMoney;
    final normal = widget.proposal.normalPrice(_plan);
    final canPublish = widget.gate.canPublish;
    return [
      _label(_t('sub.price')),
      _box(
        height: 56,
        strong: true,
        child: Row(children: [
          Expanded(
            child: TextField(
              controller: _price,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
              style: AppText.display(24),
              decoration: _bare,
              onChanged: (_) => setState(() {}),
            ),
          ),
          Text('$cur ${_t('sub.perMonth')}', style: AppText.body(13, w: FontWeight.w700, c: AppColors.textMuted)),
        ]),
      ),
      if (normal > _priceValue) ...[
        const SizedBox(height: 6),
        Text(_t('prop.insteadOf', {'amount': money(normal, cur)}), style: AppText.body(12.5, w: FontWeight.w600, c: AppColors.textMuted)),
      ],
      const SizedBox(height: 14),
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: AppColors.greenDark, borderRadius: BorderRadius.circular(AppRadius.card)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(_t('prop.sim.before'), style: AppText.body(13, w: FontWeight.w600, c: const Color(0xFFD5DFCF))),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(color: const Color(0x1FF5F1EA), borderRadius: BorderRadius.circular(26)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                for (final n in widget.simulatorSteps)
                  Semantics(
                    button: true,
                    selected: n == _sim,
                    child: GestureDetector(
                      onTap: () => setState(() => _sim = n),
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 48, minHeight: AppSpace.minTouch),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: n == _sim ? AppColors.cream : Colors.transparent, borderRadius: BorderRadius.circular(22)),
                        child: Text('$n', style: AppText.body(14, w: FontWeight.w800, c: n == _sim ? AppColors.greenDark : AppColors.cream)),
                      ),
                    ),
                  ),
              ]),
            ),
            Text(_t('prop.sim.after'), style: AppText.body(13, w: FontWeight.w600, c: const Color(0xFFD5DFCF))),
          ]),
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            Flexible(child: Text(money(_sim * _priceValue, cur), style: AppText.display(34, c: AppColors.cream))),
            const SizedBox(width: 8),
            Text(_t('sub.perMonth'), style: AppText.body(13.5, w: FontWeight.w600, c: const Color(0xFFD5DFCF))),
          ]),
        ]),
      ),
      const SizedBox(height: 14),
      Text(_t('prop.noCommitment'), style: AppText.body(12.5, c: const Color(0xFF5E6B57), h: 1.5)),
      if (!canPublish) ...[
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(color: AppColors.amberBg, borderRadius: BorderRadius.circular(16)),
          child: Row(children: [
            const Icon(Icons.lock_outline_rounded, size: 18, color: AppColors.amberFg),
            const SizedBox(width: 10),
            Expanded(child: Text(_t('prop.payments.banner'), style: AppText.body(12.5, w: FontWeight.w600, h: 1.45))),
            const SizedBox(width: 10),
            PrimaryButton(_t('prop.payments.cta'), height: 44, expand: false, onTap: widget.onActivatePayments),
          ]),
        ),
      ],
      const SizedBox(height: 14),
      IgnorePointer(
        ignoring: !canPublish || _busy,
        child: Opacity(
          opacity: canPublish ? 1 : .45,
          child: PrimaryButton(_t('prop.publish'), color: canPublish ? AppColors.green : const Color(0xFF8C887F), onTap: _publish),
        ),
      ),
      const SizedBox(height: 8),
      SoftButton(_t('prop.customize'), height: 50, onTap: () => widget.onCustomize(_current)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (_published) return _PublishedMark(detail: '${_current.name} · ${widget.formatMoney(_priceValue, _plan.currency)} ${_t('sub.perMonth')}');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const IconTile(Icons.auto_awesome, bg: AppColors.greenDark, fg: AppColors.greenMint, size: 40, radius: 20),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_t('prop.title'), style: AppText.title(22)),
            const SizedBox(height: 3),
            Text(_t('prop.subtitle', {'n': widget.proposal.weeksAnalysed}), style: AppText.body(12.5, c: const Color(0xFF5E6B57), h: 1.4)),
          ]),
        ),
        if (widget.onClose != null) Semantics(label: _t('prop.close'), button: true, child: RoundIconButton(icon: Icons.close_rounded, bg: AppColors.beige, onTap: widget.onClose)),
      ]),
      const SizedBox(height: 16),
      LayoutBuilder(builder: (context, c) {
        final left = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: _left());
        final right = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: _right());
        if (c.maxWidth >= 640) return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: left), const SizedBox(width: 28), Expanded(child: right)]);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [left, const SizedBox(height: 14), right]);
      }),
    ]);
  }
}

class _DayPill extends StatelessWidget {
  const _DayPill({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: selected ? AppColors.greenDark : AppColors.white,
          shape: StadiumBorder(side: selected ? BorderSide.none : const BorderSide(color: AppColors.border)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              height: AppSpace.minTouch,
              child: Center(child: Text(label, maxLines: 1, style: AppText.body(12.5, w: FontWeight.w700, c: selected ? AppColors.cream : AppColors.greenDeep))),
            ),
          ),
        ),
      );
}

class _PublishedMark extends StatelessWidget {
  const _PublishedMark({this.detail});
  final String? detail;
  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 48),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(trS(context, 'prop.published'), textAlign: TextAlign.center, style: AppText.display(30, c: AppColors.greenOk)),
            if (detail != null) ...[const SizedBox(height: 10), Text(detail!, textAlign: TextAlign.center, style: AppText.body(13.5, w: FontWeight.w600, c: AppColors.textMuted))],
          ]),
        ),
      );
}

class _ProposalSkeleton extends StatelessWidget {
  const _ProposalSkeleton();
  @override
  Widget build(BuildContext context) {
    Widget bar(double h, [double r = 14, double o = 1]) => Opacity(opacity: o, child: Container(height: h, decoration: BoxDecoration(color: const Color(0xFFE8E2D7), borderRadius: BorderRadius.circular(r))));
    return ExcludeSemantics(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Container(width: 40, height: 40, decoration: const BoxDecoration(color: Color(0xFFE8E2D7), shape: BoxShape.circle)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [FractionallySizedBox(widthFactor: .56, child: bar(16, 8)), const SizedBox(height: 7), FractionallySizedBox(widthFactor: .84, child: bar(11, 6))])),
        ]),
        const SizedBox(height: 16),
        bar(48),
        const SizedBox(height: 16),
        Row(children: [for (var i = 0; i < 7; i++) Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 2.5), child: bar(44, 22, i < 4 ? 1 : .6)))]),
        const SizedBox(height: 16),
        bar(48),
        const SizedBox(height: 16),
        bar(56, 14, .8),
        const SizedBox(height: 16),
        bar(104, 20, .7),
        const SizedBox(height: 16),
        bar(54, 27, .6),
      ]),
    );
  }
}

/// ---------- Feuille (téléphone) / dialogue (tablette) ----------

Future<void> showProposedPlanSheet(
  BuildContext context, {
  required PlanProposal proposal,
  required PayoutGate gate,
  required MoneyFormatter formatMoney,
  required Future<void> Function(SubscriptionPlan plan) onPublish,
  required ValueChanged<SubscriptionPlan> onCustomize,
  required VoidCallback onActivatePayments,
}) {
  Widget form(BuildContext c) => ProposedPlanForm(
        proposal: proposal,
        gate: gate,
        formatMoney: formatMoney,
        onPublish: onPublish,
        onCustomize: (p) {
          Navigator.of(c).pop();
          onCustomize(p);
        },
        onActivatePayments: () {
          Navigator.of(c).pop();
          onActivatePayments();
        },
        onClose: () => Navigator.of(c).maybePop(),
      );
  if (MediaQuery.sizeOf(context).width >= 700) {
    return showDialog<void>(
      context: context,
      builder: (c) => Dialog(
        backgroundColor: AppColors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 800), child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: form(c))),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.sheet))),
    builder: (c) => SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: Container(width: 40, height: 5, decoration: BoxDecoration(color: const Color(0xFFDDD6CA), borderRadius: BorderRadius.circular(3)))),
            const SizedBox(height: 12),
            form(c),
          ]),
        ),
      ),
    ),
  );
}

/// ---------- Carte en tête de la page Abonnements ----------

/// À afficher tant qu'aucune formule n'est publiée. `notEnoughData` n'existe que sur cette page :
/// ne pas ajouter la carte au carrousel dans ce cas.
class ProposedPlanPageCard extends StatelessWidget {
  const ProposedPlanPageCard({
    super.key,
    required this.state,
    this.proposal,
    required this.gate,
    required this.formatMoney,
    required this.onPublish,
    required this.onCustomize,
    required this.onActivatePayments,
  });

  final PlanProposalState state;

  /// Requis pour l'état `ready`.
  final PlanProposal? proposal;
  final PayoutGate gate;
  final MoneyFormatter formatMoney;
  final Future<void> Function(SubscriptionPlan plan) onPublish;
  final ValueChanged<SubscriptionPlan> onCustomize;
  final VoidCallback onActivatePayments;

  @override
  Widget build(BuildContext context) => AppCard(
        child: switch (state) {
          PlanProposalState.loading => const _ProposalSkeleton(),
          PlanProposalState.notEnoughData => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const IconTile(Icons.auto_awesome, bg: AppColors.greenDark, fg: AppColors.greenMint, size: 40, radius: 20),
              const SizedBox(width: 12),
              Expanded(child: Text(trS(context, 'prop.notEnoughData'), style: AppText.body(14, w: FontWeight.w600, h: 1.55))),
            ]),
          PlanProposalState.ready => ProposedPlanForm(proposal: proposal!, gate: gate, formatMoney: formatMoney, onPublish: onPublish, onCustomize: onCustomize, onActivatePayments: onActivatePayments),
          PlanProposalState.published => const _PublishedMark(),
        },
      );
}
