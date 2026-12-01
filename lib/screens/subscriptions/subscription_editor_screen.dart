import 'package:flutter/material.dart';

import '../../l10n/sub_ai_strings.dart';
import '../../models/subscription_models.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import 'sub_page.dart';
import '../../widgets/ds/responsive.dart';
import '../../widgets/ds/ui.dart';
import 'subscriptions_screen.dart' show PayoutGateBanner;

/// Création / modification d'une formule (option A) : une page en 7 sections,
/// aperçu « vu par la cliente » en bas (téléphone) ou à droite (tablette).
class SubscriptionEditorScreen extends StatefulWidget {
  const SubscriptionEditorScreen({
    super.key,
    required this.gate,
    required this.formatMoney,
    required this.catalog,
    this.initial,
    this.prefilled = false,
    this.offPeakSlots,
    this.estimateNet,
    this.onBack,
    this.onPickPhoto,
    this.onSaveDraft,
    this.onPublish,
    this.onSave,
    this.onPause,
    this.onResume,
    this.onDelete,
    this.onOpenPayouts,
  });

  final PayoutGate gate;
  final MoneyFormatter formatMoney;

  /// Prestations du salon proposées dans « Prestations incluses » (la quantité est ignorée).
  final List<IncludedService> catalog;

  /// Formule à modifier, ou formule pré-remplie (avec `prefilled: true`). `null` = formule vide.
  final SubscriptionPlan? initial;

  /// Ouvert depuis la suggestion / la notification « heures creuses ».
  final bool prefilled;

  /// Heures creuses détectées, pour le bouton « Préremplir avec mes heures creuses ».
  final ValidSlots? offPeakSlots;

  /// Montant net estimé après frais Stripe et commission. `null` = ligne masquée.
  final double Function(double monthlyPrice)? estimateNet;
  final VoidCallback? onBack;

  /// Retourne l'URL de la photo choisie, ou `null` si annulé.
  final Future<String?> Function()? onPickPhoto;
  final ValueChanged<SubscriptionPlan>? onSaveDraft, onPublish;

  /// Enregistre une formule déjà publiée ou en pause.
  final ValueChanged<SubscriptionPlan>? onSave;
  final ValueChanged<SubscriptionPlan>? onPause, onResume, onDelete;

  /// Ouvre l'écran « Paiements par carte » existant.
  final VoidCallback? onOpenPayouts;

  @override
  State<SubscriptionEditorScreen> createState() => _SubscriptionEditorScreenState();
}

class _SubscriptionEditorScreenState extends State<SubscriptionEditorScreen> {
  late SubscriptionPlan _p = widget.initial ?? const SubscriptionPlan();
  late final _name = TextEditingController(text: _p.name);
  late final _desc = TextEditingController(text: _p.description);
  late final _price = TextEditingController(text: _p.monthlyPrice > 0 ? _num(_p.monthlyPrice) : '');
  late final _dServices = TextEditingController(text: '${_p.discountOtherServicesPct}');
  late final _dShop = TextEditingController(text: '${_p.discountShopPct}');
  late bool _publish = false;

  static String _num(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();
  static int _pct(String v) => (int.tryParse(v.trim()) ?? 0).clamp(0, 100);

  String _t(String k, [Map<String, Object> p = const {}]) => trS(context, k, p);

  /// Formule déjà enregistrée et sortie du brouillon : on enregistre sans repasser par « Publier ».
  bool get _live => _p.id != null && _p.status != PlanStatus.draft;

  @override
  void dispose() {
    for (final c in [_name, _desc, _price, _dServices, _dShop]) {
      c.dispose();
    }
    super.dispose();
  }

  void _set(SubscriptionPlan p) => setState(() => _p = p);

  void _sync() => _set(_p.copyWith(
        name: _name.text.trim(),
        description: _desc.text.trim(),
        monthlyPrice: double.tryParse(_price.text.trim().replaceAll(',', '.')) ?? 0,
        discountOtherServicesPct: _pct(_dServices.text),
        discountShopPct: _pct(_dShop.text),
      ));

  @override
  Widget build(BuildContext context) {
    final tablet = isTablet(context);
    final preview = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8), child: Text(_t('sub.preview').toUpperCase(), style: AppText.label())),
      SubscriptionPreviewCard(plan: _p, formatMoney: widget.formatMoney),
    ]);
    final form = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _presentation(),
      _gap,
      _content(),
      _gap,
      _slots(),
      _gap,
      _pricing(),
      _gap,
      _unused(),
      _gap,
      _seats(),
      if (!_live) ...[_gap, _visibility()],
      if (_p.id != null) ...[_gap, _manage()],
      if (!widget.gate.canPublish && !_live) ...[_gap, PayoutGateBanner(gate: widget.gate, compact: true, onTap: widget.onOpenPayouts)],
      if (!tablet) ...[const SizedBox(height: 16), preview],
      const SizedBox(height: 16),
      _buttons(),
    ]);
    return SubPage(
      navKey: 'abonnements',
      child: MaxWidth(
        width: tablet ? 1100 : 720,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ScreenTitle(_t(_p.id == null ? 'sub.edit.new' : 'sub.edit.edit'), onBack: widget.onBack),
          const SizedBox(height: 16),
          if (widget.prefilled) ...[InfoBox(text: _t('sub.edit.prefilled'), icon: Icons.auto_awesome, bg: AppColors.greenLight, fg: AppColors.greenOk), const SizedBox(height: 16)],
          if (tablet) Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: form), const SizedBox(width: 20), SizedBox(width: 340, child: preview)]) else form,
        ]),
      ),
    );
  }

  static const _gap = SizedBox(height: 12);

  Widget _section(String titleKey, List<Widget> children) => AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(_t(titleKey).toUpperCase(), style: AppText.label()),
          const SizedBox(height: 12),
          ...children,
        ]),
      );

  /// 1 · Nom, description courte, photo.
  Widget _presentation() => _section('sub.sec.presentation', [
        AppField(label: _t('sub.name'), controller: _name, onChanged: (_) => _sync()),
        const SizedBox(height: 12),
        AppField(label: _t('sub.description'), controller: _desc, maxLines: 2, onChanged: (_) => _sync()),
        const SizedBox(height: 12),
        FieldLabel(_t('sub.photo')),
        _DashedButton(
          label: _t(_p.photoUrl == null ? 'sub.photo.add' : 'sub.photo.change'),
          icon: Icons.photo_camera_outlined,
          height: 72,
          color: AppColors.textMuted,
          onTap: widget.onPickPhoto == null
              ? null
              : () async {
                  final url = await widget.onPickPhoto!();
                  if (url != null && mounted) _set(_p.copyWith(photoUrl: () => url));
                },
        ),
      ]);

  /// 2 · Prestations incluses + remises.
  Widget _content() => _section('sub.sec.content', [
        Text(_t('sub.services'), style: AppText.body(14.5, w: FontWeight.w700)),
        const SizedBox(height: 10),
        for (var i = 0; i < _p.services.length; i++) ...[_serviceBox(i), const SizedBox(height: 10)],
        _DashedButton(label: _t('sub.services.add'), icon: Icons.add_rounded, onTap: _addService),
        const SizedBox(height: 12),
        const Divider(height: 1, thickness: 1, color: AppColors.divider),
        const SizedBox(height: 12),
        // L'une sous l'autre : côte à côte, les libellés se chevauchaient.
        AppField(label: _t('sub.discount.services'), controller: _dServices, keyboard: TextInputType.number, suffix: const _Suffix('%'), onChanged: (_) => _sync()),
        const SizedBox(height: 12),
        AppField(label: _t('sub.discount.shop'), controller: _dShop, keyboard: TextInputType.number, suffix: const _Suffix('%'), onChanged: (_) => _sync()),
      ]);

  Widget _serviceBox(int i) {
    final s = _p.services[i];
    void replace(IncludedService? n) {
      final list = [..._p.services];
      if (n == null) {
        list.removeAt(i);
      } else {
        list[i] = n;
      }
      _set(_p.copyWith(services: list));
    }

    final q = s.quantityPerMonth ?? 1;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.border)),
      child: Column(children: [
        Row(children: [
          const IconTile(Icons.content_cut, bg: AppColors.goldBg, fg: AppColors.goldFg, size: 36),
          const SizedBox(width: 10),
          Expanded(child: Text(s.name, style: AppText.body(14.5, w: FontWeight.w700))),
          RoundIconButton(icon: Icons.close_rounded, bg: Colors.transparent, fg: AppColors.textMuted, onTap: () => replace(null)),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: Opacity(
              opacity: s.unlimited ? .45 : 1,
              child: _Stepper(
                label: _t('sub.qtyPerMonth', {'n': q}),
                onMinus: s.unlimited || q <= 1 ? null : () => replace(s.withQuantity(q - 1)),
                onPlus: s.unlimited ? null : () => replace(s.withQuantity(q + 1)),
              ),
            ),
          ),
          const SizedBox(width: 8),
          AppChip(_t('sub.unlimited'), active: s.unlimited, onTap: () => replace(s.withQuantity(s.unlimited ? 1 : null))),
        ]),
      ]),
    );
  }

  Future<void> _addService() async {
    final used = _p.services.map((s) => s.serviceId).toSet();
    final free = widget.catalog.where((s) => !used.contains(s.serviceId)).toList();
    final picked = await showAdaptiveSheet<IncludedService>(
      context,
      title: _t('sub.services.pick'),
      heightFactor: .7,
      builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < free.length; i++) ...[
          if (i > 0) const Divider(height: 1, color: AppColors.divider),
          ListRow(leading: const IconTile(Icons.content_cut, bg: AppColors.goldBg, fg: AppColors.goldFg, size: 36), title: free[i].name, onTap: () => Navigator.pop(ctx, free[i])),
        ]
      ]),
    );
    if (picked != null && mounted) _set(_p.copyWith(services: [..._p.services, picked.withQuantity(1)]));
  }

  /// 3 · Créneaux valides.
  Widget _slots() {
    final s = _p.slots;
    final custom = !s.isAll;
    void setSlots(ValidSlots v) => _set(_p.copyWith(slots: v));
    return _section('sub.sec.slots', [
      Segmented(
        items: [_t('sub.slots.all'), _t('sub.slots.custom')],
        selected: custom ? 1 : 0,
        onSelect: (i) => setSlots(i == 0 ? const ValidSlots.all() : (custom ? s : const ValidSlots(weekdays: {1, 2, 3, 4, 5}, ranges: [TimeRange(600, 960)]))),
      ),
      if (widget.offPeakSlots != null) ...[
        const SizedBox(height: 12),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SoftButton(_t('sub.slots.prefill'), icon: Icons.auto_awesome, bg: AppColors.greenLight, fg: AppColors.greenDark, iconColor: AppColors.greenOk, height: 44, expand: false, onTap: () => setSlots(widget.offPeakSlots!)),
        ),
      ],
      if (custom) ...[
        const SizedBox(height: 12),
        FieldLabel(_t('sub.days')),
        Row(children: [
          for (var d = 1; d <= 7; d++)
            Expanded(
              child: Padding(
                padding: EdgeInsetsDirectional.only(end: d < 7 ? 6 : 0),
                child: _DayDot(
                  label: _t('sub.d$d'),
                  semantic: _t('sub.day$d'),
                  active: s.weekdays.contains(d),
                  onTap: () => setSlots(ValidSlots(weekdays: s.weekdays.contains(d) ? ({...s.weekdays}..remove(d)) : {...s.weekdays, d}, ranges: s.ranges)),
                ),
              ),
            ),
        ]),
        const SizedBox(height: 12),
        FieldLabel(_t('sub.ranges')),
        for (var i = 0; i < s.ranges.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(children: [
              Expanded(child: SelectBox(value: _clock(s.ranges[i].startMinutes), onTap: () => _pickTime(i, true))),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text(_t('sub.to'), style: AppText.body(13, w: FontWeight.w600, c: AppColors.textMuted))),
              Expanded(child: SelectBox(value: _clock(s.ranges[i].endMinutes), onTap: () => _pickTime(i, false))),
              if (s.ranges.length > 1) RoundIconButton(icon: Icons.close_rounded, bg: Colors.transparent, fg: AppColors.textMuted, onTap: () => setSlots(ValidSlots(weekdays: s.weekdays, ranges: [...s.ranges]..removeAt(i)))),
            ]),
          ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: LinkText('+ ${_t('sub.ranges.add')}', color: AppColors.greenOk, onTap: () => setSlots(ValidSlots(weekdays: s.weekdays, ranges: [...s.ranges, const TimeRange(600, 960)]))),
        ),
      ],
    ]);
  }

  static String _clock(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

  Future<void> _pickTime(int index, bool start) async {
    final r = _p.slots.ranges[index];
    final cur = start ? r.startMinutes : r.endMinutes;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: cur ~/ 60, minute: cur % 60));
    if (t == null || !mounted) return;
    final m = t.hour * 60 + t.minute;
    final ranges = [..._p.slots.ranges]..[index] = start ? TimeRange(m, r.endMinutes) : TimeRange(r.startMinutes, m);
    _set(_p.copyWith(slots: ValidSlots(weekdays: _p.slots.weekdays, ranges: ranges)));
  }

  /// 4 · Prix mensuel + montant net + mention « Sans engagement ».
  Widget _pricing() {
    final net = widget.estimateNet != null && _p.monthlyPrice > 0 ? widget.estimateNet!(_p.monthlyPrice) : null;
    return _section('sub.sec.price', [
      AppField(
        label: _t('sub.price'),
        controller: _price,
        keyboard: const TextInputType.numberWithOptions(decimal: true),
        suffix: _Suffix('${widget.formatMoney(0, _p.currency).replaceAll(RegExp(r'[\d\s.,]'), '')} ${_t('sub.perMonth')}'),
        onChanged: (_) => _sync(),
      ),
      if (net != null) ...[const SizedBox(height: 6), Text(_t('sub.net', {'amount': widget.formatMoney(net, _p.currency)}), style: AppText.body(12, c: AppColors.textMuted, h: 1.45))],
      const SizedBox(height: 10),
      const Divider(height: 1, thickness: 1, color: AppColors.divider),
      const SizedBox(height: 10),
      Text(_t('sub.noCommitment'), style: AppText.body(12, c: AppColors.textMuted, h: 1.45)),
    ]);
  }

  /// 5 · Séances non utilisées.
  Widget _unused() => _section('sub.sec.unused', [
        _Choice(title: _t('sub.unused.lost'), selected: _p.unusedPolicy == UnusedSessionsPolicy.lost, onTap: () => _set(_p.copyWith(unusedPolicy: UnusedSessionsPolicy.lost))),
        const SizedBox(height: 10),
        _Choice(title: _t('sub.unused.carry'), selected: _p.unusedPolicy == UnusedSessionsPolicy.carryOverOneMonth, onTap: () => _set(_p.copyWith(unusedPolicy: UnusedSessionsPolicy.carryOverOneMonth))),
      ]);

  /// 6 · Nombre de places.
  Widget _seats() {
    final n = _p.seats;
    return _section('sub.sec.seats', [
      Segmented(items: [_t('sub.unlimited'), _t('sub.seats.limited')], selected: n == null ? 0 : 1, onSelect: (i) => _set(_p.copyWith(seats: () => i == 0 ? null : (n ?? 20)))),
      if (n != null) ...[
        const SizedBox(height: 12),
        _Stepper(
          label: _t('sub.seats.count', {'n': n}),
          height: 52,
          onMinus: n <= 1 || n <= _p.subscriberCount ? null : () => _set(_p.copyWith(seats: () => n - 1)),
          onPlus: () => _set(_p.copyWith(seats: () => n + 1)),
        ),
      ],
    ]);
  }

  /// 7 · Visibilité (formule nouvelle ou en brouillon).
  Widget _visibility() {
    final can = widget.gate.canPublish;
    return _section('sub.sec.visibility', [
      _Choice(title: _t('sub.publish'), subtitle: _t('sub.publish.sub'), selected: can && _publish, enabled: can, onTap: () => setState(() => _publish = true)),
      const SizedBox(height: 10),
      _Choice(title: _t('sub.keepDraft'), subtitle: _t('sub.keepDraft.sub'), selected: !can || !_publish, onTap: () => setState(() => _publish = false)),
    ]);
  }

  /// Actions sur une formule existante : pause / reprise, suppression.
  Widget _manage() {
    final n = _p.subscriberCount;
    final paused = _p.status == PlanStatus.paused;
    return DividedList(children: [
      if (_p.status != PlanStatus.draft)
        ListRow(
          leading: const IconTile(Icons.pause_rounded, bg: AppColors.amberBg, fg: AppColors.amberFg, size: 36),
          title: _t(paused ? 'sub.resume' : 'sub.pause'),
          subtitle: paused ? null : _t('sub.pause.sub'),
          minHeight: 60,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          onTap: () => (paused ? widget.onResume : widget.onPause)?.call(_p),
        ),
      ListRow(
        leading: IconTile(Icons.delete_outline_rounded, bg: n == 0 ? AppColors.redBg : AppColors.beige, fg: n == 0 ? AppColors.redFg : AppColors.textDisabled, size: 36),
        title: _t('sub.delete'),
        titleColor: n == 0 ? AppColors.redFg : AppColors.textDisabled,
        subtitle: n == 0 ? _t('sub.delete.sub') : _t('sub.delete.blocked', {'n': n}),
        minHeight: 60,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        onTap: n > 0
            ? null
            : () async {
                final ok = await showConfirm(context, icon: Icons.delete_outline_rounded, title: _t('sub.delete.confirmTitle'), text: _t('sub.delete.confirmText', {'name': _p.name}), confirm: _t('sub.delete'), cancel: _t('sub.cancel'));
                if (ok) widget.onDelete?.call(_p);
              },
      ),
    ]);
  }

  Widget _buttons() {
    if (_live) {
      return Row(children: [
        Expanded(child: SoftButton(_t('sub.cancel'), bg: AppColors.white, height: 52, onTap: widget.onBack)),
        const SizedBox(width: 10),
        Expanded(child: PrimaryButton(_t('sub.save'), height: 52, onTap: widget.onSave == null ? null : () => widget.onSave!(_p))),
      ]);
    }
    final can = widget.gate.canPublish;
    return Row(children: [
      Expanded(child: SoftButton(_t('sub.saveDraft'), bg: AppColors.white, height: 52, onTap: widget.onSaveDraft == null ? null : () => widget.onSaveDraft!(_p.copyWith(status: PlanStatus.draft)))),
      const SizedBox(width: 10),
      Expanded(
        child: can
            ? PrimaryButton(_t('sub.publish'), height: 52, onTap: widget.onPublish == null ? null : () => widget.onPublish!(_p.copyWith(status: PlanStatus.published)))
            : SoftButton(_t('sub.publish'), bg: const Color(0xFFDCD5C9), fg: const Color(0xFF6B6860), height: 52),
      ),
    ]);
  }
}

/// Carte de la formule telle que la cliente la voit.
class SubscriptionPreviewCard extends StatelessWidget {
  const SubscriptionPreviewCard({super.key, required this.plan, required this.formatMoney});
  final SubscriptionPlan plan;
  final MoneyFormatter formatMoney;

  @override
  Widget build(BuildContext context) {
    final p = plan;
    final lines = [...planContentLines(context, p), planSlotsSummary(context, p.slots), trS(context, 'sub.preview.noCommitment')];
    return AppCard(
      padding: EdgeInsets.zero,
      radius: AppRadius.hero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.hero),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(height: 96, child: p.photoUrl != null ? Image.network(p.photoUrl!, fit: BoxFit.cover) : ImageSlot(label: trS(context, 'sub.preview.photo'), radius: 0)),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.name.isEmpty ? trS(context, 'sub.preview.name') : p.name, style: AppText.title(20).copyWith(height: 1.25, color: p.name.isEmpty ? AppColors.textDisabled : AppColors.greenDeep)),
              if (p.description.isNotEmpty) ...[const SizedBox(height: 4), Text(p.description, style: AppText.body(13, c: AppColors.textMuted, h: 1.45))],
              const SizedBox(height: 10),
              Text.rich(TextSpan(children: [
                TextSpan(text: formatMoney(p.monthlyPrice, p.currency), style: AppText.display(28)),
                TextSpan(text: '  ${trS(context, 'sub.perMonth')}', style: AppText.body(13, w: FontWeight.w600, c: AppColors.textMuted)),
              ])),
              const SizedBox(height: 10),
              for (final l in lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Icon(Icons.check_rounded, size: 16, color: AppColors.green),
                    const SizedBox(width: 8),
                    Expanded(child: Text(l, style: AppText.body(13, w: FontWeight.w600, h: 1.3))),
                  ]),
                ),
              const SizedBox(height: 3),
              // Aperçu seulement : le bouton n'est pas actif côté salon.
              IgnorePointer(child: PrimaryButton(trS(context, 'sub.preview.cta'), height: 48)),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Suffix extends StatelessWidget {
  const _Suffix(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsetsDirectional.only(end: 14),
        child: Align(widthFactor: 1, alignment: AlignmentDirectional.centerEnd, child: Text(text.trim(), style: AppText.body(13, w: FontWeight.w700, c: AppColors.textMuted))),
      );
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.label, this.onMinus, this.onPlus, this.height = 44});
  final String label;
  final VoidCallback? onMinus, onPlus;
  final double height;
  @override
  Widget build(BuildContext context) {
    Widget btn(IconData icon, VoidCallback? onTap) => Opacity(opacity: onTap == null ? .4 : 1, child: RoundIconButton(icon: icon, bg: AppColors.beige, size: AppSpace.minTouch, onTap: onTap));
    return Container(
      height: height < AppSpace.minTouch ? AppSpace.minTouch : height,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(AppRadius.pill), border: Border.all(color: AppColors.border)),
      child: Row(children: [
        btn(Icons.remove_rounded, onMinus),
        Expanded(child: Text(label, textAlign: TextAlign.center, style: AppText.body(14, w: FontWeight.w700))),
        btn(Icons.add_rounded, onPlus),
      ]),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({required this.title, this.subtitle, required this.selected, this.onTap, this.enabled = true});
  final String title;
  final String? subtitle;
  final bool selected, enabled;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Opacity(
        opacity: enabled ? 1 : .45,
        child: Material(
          color: selected ? AppColors.greenSoft : Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: selected ? AppColors.green : AppColors.border, width: selected ? 2 : 1)),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: enabled ? onTap : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(children: [
                  Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(color: selected ? AppColors.green : const Color(0xFFCFC8BB), width: selected ? 6 : 1.5)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(title, style: AppText.body(14.5, w: FontWeight.w700)),
                      if (subtitle != null) Text(subtitle!, style: AppText.muted(12)),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        ),
      );
}

class _DayDot extends StatelessWidget {
  const _DayDot({required this.label, required this.semantic, required this.active, this.onTap});
  final String label, semantic;
  final bool active;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Semantics(
        label: semantic,
        selected: active,
        button: true,
        child: Material(
          color: active ? AppColors.greenDark : Colors.white,
          shape: StadiumBorder(side: active ? BorderSide.none : const BorderSide(color: AppColors.border)),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: SizedBox(height: AppSpace.minTouch, child: Center(child: ExcludeSemantics(child: Text(label, style: AppText.body(13.5, w: FontWeight.w700, c: active ? AppColors.cream : AppColors.greenDeep))))),
          ),
        ),
      );
}

class _DashedButton extends StatelessWidget {
  const _DashedButton({required this.label, required this.icon, this.onTap, this.height = 46, this.color = AppColors.greenOk});
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final double height;
  final Color color;
  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(height >= 60 ? 14 : height / 2), side: const BorderSide(color: Color(0xFFCFC8BB), width: 1.5)),
        child: InkWell(
          borderRadius: BorderRadius.circular(height >= 60 ? 14 : height / 2),
          onTap: onTap,
          child: SizedBox(
            height: height,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 8),
              Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: AppText.body(13.5, w: FontWeight.w700, c: color))),
            ]),
          ),
        ),
      );
}
