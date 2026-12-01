import 'package:flutter/material.dart';

import '../../l10n/sub_ai_strings.dart';
import '../../models/subscription_models.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import 'sub_page.dart';
import '../../widgets/ds/responsive.dart';
import '../../widgets/ds/ui.dart';

enum SubscriptionsLoadState { loading, error, ready }

/// Écran « Abonnements » (option A) : 3 tuiles, onglets Formules / Abonnées.
/// Toutes les données arrivent par paramètres, toutes les actions sortent par callbacks.
class SubscriptionsScreen extends StatefulWidget {
  const SubscriptionsScreen({
    super.key,
    required this.loadState,
    required this.gate,
    required this.formatMoney,
    required this.formatDate,
    this.stats,
    this.plans = const [],
    this.subscribers = const [],
    this.suggestion,
    this.proposal,
    this.initialTab = 0,
    this.onBack,
    this.onRetry,
    this.onCreate,
    this.onCreateFromSuggestion,
    this.onOpenPlan,
    this.onOpenSubscriber,
    this.onOpenPayouts,
  });

  final SubscriptionsLoadState loadState;
  final PayoutGate gate;
  final MoneyFormatter formatMoney;
  final DateFormatter formatDate;
  final SubscriptionStats? stats;
  final List<SubscriptionPlan> plans;
  final List<Subscriber> subscribers;

  /// Carte « heures creuses ». `null` = pas de suggestion.
  final OffPeakSuggestion? suggestion;

  /// Carte « Formule proposée » (ProposedPlanPageCard). Prioritaire sur [suggestion] ;
  /// quand elle est là, « Créer un abonnement » passe en bouton secondaire.
  final Widget? proposal;

  /// 0 = Formules, 1 = Abonnées.
  final int initialTab;
  final VoidCallback? onBack, onRetry, onCreate;
  final ValueChanged<OffPeakSuggestion>? onCreateFromSuggestion;
  final ValueChanged<SubscriptionPlan>? onOpenPlan;
  final ValueChanged<Subscriber>? onOpenSubscriber;

  /// Ouvre l'écran « Paiements par carte » existant.
  final VoidCallback? onOpenPayouts;

  @override
  State<SubscriptionsScreen> createState() => _SubscriptionsScreenState();
}

class _SubscriptionsScreenState extends State<SubscriptionsScreen> {
  late int _tab = widget.initialTab;
  SubscriberStatus? _status;
  String? _planId;
  String _query = '';

  String _t(String k, [Map<String, Object> p = const {}]) => trS(context, k, p);

  @override
  Widget build(BuildContext context) {
    final tablet = isTablet(context);
    final w = widget;
    return SubPage(
      navKey: 'abonnements',
      child: MaxWidth(
        width: tablet ? 1100 : 720,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ScreenTitle(
            _t('sub.title'),
            onBack: tablet ? null : w.onBack,
            actions: [if (tablet && w.loadState == SubscriptionsLoadState.ready) _createButton(height: 46, expand: false)],
          ),
          const SizedBox(height: 16),
          if (w.loadState == SubscriptionsLoadState.error)
            _ErrorCard(title: _t('sub.error.title'), text: _t('sub.error.text'), retry: _t('sub.retry'), onRetry: w.onRetry)
          else ...[
            if (w.gate != PayoutGate.active && w.loadState == SubscriptionsLoadState.ready) ...[
              PayoutGateBanner(gate: w.gate, onTap: w.onOpenPayouts),
              const SizedBox(height: 16),
            ],
            _stats(),
            const SizedBox(height: 16),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: SizedBox(
                width: tablet ? 320 : double.infinity,
                child: Segmented(items: [_t('sub.tab.plans'), _t('sub.tab.subscribers')], selected: _tab, onSelect: (i) => setState(() => _tab = i)),
              ),
            ),
            const SizedBox(height: 16),
            if (w.loadState == SubscriptionsLoadState.loading) const _Skeleton() else if (_tab == 0) _plans(tablet) else _subscribers(),
          ],
        ]),
      ),
    );
  }

  Widget _stats() {
    final s = widget.loadState == SubscriptionsLoadState.ready ? widget.stats : null;
    final usage = s?.usageRate;
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: _StatBox(value: s == null ? '–' : '${s.activeSubscribers}', label: _t('sub.stat.active'), color: AppColors.greenOk)),
        const SizedBox(width: 8),
        Expanded(child: _StatBox(value: s == null ? '–' : widget.formatMoney(s.monthlyRecurringRevenue, s.currency), label: _t('sub.stat.mrr'))),
        const SizedBox(width: 8),
        Expanded(child: _StatBox(value: usage == null ? '–' : '${(usage * 100).round()} %', label: _t('sub.stat.usage'))),
      ]),
    );
  }

  /// « Créer un abonnement » : vert, ou blanc quand la formule proposée occupe le bouton vert.
  Widget _createButton({double height = 54, bool expand = true}) => widget.proposal != null
      ? SoftButton(_t('sub.create'), icon: Icons.add_rounded, bg: AppColors.white, height: height, expand: expand, onTap: widget.onCreate)
      : PrimaryButton(_t('sub.create'), icon: Icons.add_rounded, height: height, expand: expand, onTap: widget.onCreate);

  Widget _plans(bool tablet) {
    final w = widget;
    final sug = w.proposal == null ? w.suggestion : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (w.proposal != null) ...[w.proposal!, const SizedBox(height: 12)],
      if (sug != null) ...[
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: AppColors.greenLight, borderRadius: BorderRadius.circular(AppRadius.card)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const IconTile(Icons.auto_awesome, bg: AppColors.greenDark, fg: AppColors.greenMint, size: 36),
              const SizedBox(width: 12),
              Expanded(child: Text(_t('sub.suggestion', {'slots': sug.slotsLabel, 'pct': sug.fillPercent}), style: AppText.body(14, w: FontWeight.w600, c: AppColors.greenDark, h: 1.5))),
            ]),
            const SizedBox(height: 12),
            PrimaryButton(_t('sub.suggestion.cta'), color: AppColors.greenDark, height: 44, expand: false, onTap: w.onCreateFromSuggestion == null ? null : () => w.onCreateFromSuggestion!(sug)),
          ]),
        ),
        const SizedBox(height: 12),
      ],
      if (w.plans.isEmpty)
        AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
          child: Column(children: [
            Container(width: 56, height: 56, decoration: const BoxDecoration(color: AppColors.greenLight, shape: BoxShape.circle), child: const Icon(Icons.autorenew_rounded, color: AppColors.greenOk)),
            const SizedBox(height: 12),
            Text(_t('sub.empty.title'), textAlign: TextAlign.center, style: AppText.title(20)),
            const SizedBox(height: 8),
            ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Text(_t('sub.empty.text'), textAlign: TextAlign.center, style: AppText.body(13.5, c: AppColors.textMuted, h: 1.5))),
            const SizedBox(height: 14),
            _createButton(height: 50, expand: false),
          ]),
        )
      else ...[
        ResponsiveGrid(
          gap: 12,
          children: [for (final p in w.plans) SubscriptionPlanCard(plan: p, formatMoney: w.formatMoney, onTap: w.onOpenPlan == null ? null : () => w.onOpenPlan!(p))],
        ),
        if (!tablet) ...[const SizedBox(height: 4), _createButton()],
      ],
    ]);
  }

  Widget _subscribers() {
    final w = widget;
    final q = _query.trim().toLowerCase();
    final list = w.subscribers.where((s) => (_status == null || s.status == _status) && (_planId == null || s.planId == _planId) && (q.isEmpty || s.clientName.toLowerCase().contains(q))).toList();
    const statuses = [null, ...SubscriberStatus.values];
    final planName = _planId == null ? _t('sub.filter.allPlans') : w.plans.where((p) => p.id == _planId).map((p) => p.name).firstOrNull ?? _t('sub.filter.allPlans');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 8, runSpacing: 8, children: [
        SizedBox(width: isTablet(context) ? 360 : double.infinity, child: AppField(hint: _t('sub.search'), icon: Icons.search_rounded, onChanged: (v) => setState(() => _query = v))),
        SizedBox(width: isTablet(context) ? 300 : double.infinity, child: SelectBox(value: planName, onTap: _pickPlan)),
      ]),
      const SizedBox(height: 12),
      ChipRow(
        items: [for (final s in statuses) _t(s == null ? 'sub.filter.all' : 'sub.filter.${s.name}')],
        selected: statuses.indexOf(_status),
        onSelect: (i) => setState(() => _status = statuses[i]),
      ),
      const SizedBox(height: 4),
      if (list.isEmpty)
        EmptyState(icon: Icons.group_outlined, title: _t('sub.noSubscribers'))
      else
        DividedList(children: [for (final s in list) _SubscriberRow(s: s, formatDate: w.formatDate, onTap: w.onOpenSubscriber == null ? null : () => w.onOpenSubscriber!(s))]),
    ]);
  }

  Future<void> _pickPlan() async {
    final plans = widget.plans.where((p) => p.id != null).toList();
    final picked = await showContentSheet<String>(
      context,
      title: _t('sub.fiche.plan'),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListRow(title: _t('sub.filter.allPlans'), onTap: () => Navigator.pop(context, '')),
        for (final p in plans) ...[const Divider(height: 1, color: AppColors.divider), ListRow(title: p.name, onTap: () => Navigator.pop(context, p.id))],
      ]),
    );
    if (picked != null && mounted) setState(() => _planId = picked.isEmpty ? null : picked);
  }
}

/// Carte d'une formule (liste option A).
class SubscriptionPlanCard extends StatelessWidget {
  const SubscriptionPlanCard({super.key, required this.plan, required this.formatMoney, this.onTap});
  final SubscriptionPlan plan;
  final MoneyFormatter formatMoney;
  final VoidCallback? onTap;

  static (Color, Color) statusTone(PlanStatus s) => switch (s) {
        PlanStatus.published => (AppColors.greenLight, AppColors.greenOk),
        PlanStatus.draft => (const Color(0xFFEEEAE2), const Color(0xFF5E6B57)),
        PlanStatus.paused => (AppColors.amberBg, AppColors.amberFg),
      };

  @override
  Widget build(BuildContext context) {
    final p = plan;
    final tone = statusTone(p.status);
    final left = p.seatsLeft;
    final n = p.subscriberCount;
    Widget line(IconData icon, String text) => Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 15, color: AppColors.green),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: AppText.body(13, w: FontWeight.w600, h: 1.35))),
          ]),
        );
    return AppCard(
      onTap: onTap,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Text(p.name, style: AppText.body(15.5, w: FontWeight.w700, h: 1.3))),
          const SizedBox(width: 8),
          if (p.isFull) ...[Pill(trS(context, 'sub.full'), bg: AppColors.redBg, fg: AppColors.redFg), const SizedBox(width: 6)],
          Pill(trS(context, 'sub.status.${p.status.name}'), bg: tone.$1, fg: tone.$2, dot: true),
        ]),
        const SizedBox(height: 10),
        Text.rich(TextSpan(children: [
          TextSpan(text: formatMoney(p.monthlyPrice, p.currency), style: AppText.display(24)),
          TextSpan(text: '  ${trS(context, 'sub.perMonth')}', style: AppText.body(12.5, w: FontWeight.w600, c: AppColors.textMuted)),
        ])),
        line(Icons.card_giftcard_outlined, planContentSummary(context, p)),
        line(Icons.schedule_rounded, planSlotsSummary(context, p.slots)),
        const SizedBox(height: 10),
        const Divider(height: 1, thickness: 1, color: AppColors.divider),
        const SizedBox(height: 10),
        Row(children: [
          const Icon(Icons.group_outlined, size: 15, color: AppColors.textMuted),
          const SizedBox(width: 8),
          Expanded(child: Text(trS(context, n > 1 ? 'sub.subscribers.many' : 'sub.subscribers.one', {'n': n}), style: AppText.body(13, w: FontWeight.w700))),
          Text(
            left == null ? trS(context, 'sub.seats.unlimited') : (left > 0 ? trS(context, 'sub.seats.left', {'n': left}) : trS(context, 'sub.seats.none')),
            style: AppText.body(12.5, w: FontWeight.w700, c: left == 0 ? AppColors.redFg : AppColors.textMuted),
          ),
        ]),
      ]),
    );
  }
}

/// Bandeau « verrou Stripe » : un message par état, bouton vers « Paiements par carte ».
class PayoutGateBanner extends StatelessWidget {
  const PayoutGateBanner({super.key, required this.gate, this.onTap, this.compact = false});
  final PayoutGate gate;
  final VoidCallback? onTap;

  /// Version courte pour l'écran de création (texte « publication bloquée »).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (gate == PayoutGate.active) return const SizedBox.shrink();
    final (IconData icon, String? cta, Color bg, Color fg, Color btn) = switch (gate) {
      PayoutGate.notConnected => (Icons.credit_card, 'sub.gate.notConnected.cta', AppColors.greenLight, AppColors.greenOk, AppColors.green),
      PayoutGate.onboarding => (Icons.schedule_rounded, 'sub.gate.onboarding.cta', AppColors.amberBg, AppColors.amberFg, AppColors.green),
      PayoutGate.inReview => (Icons.verified_user_outlined, null, AppColors.blueBg, AppColors.blueFg, AppColors.green),
      PayoutGate.suspended => (Icons.block_rounded, 'sub.gate.fix', AppColors.redBg, AppColors.redFg, AppColors.redFg),
      _ => (Icons.warning_amber_rounded, 'sub.gate.fix', AppColors.redBg, AppColors.redFg, AppColors.redFg),
    };
    final text = compact
        ? trS(context, 'sub.publish.locked')
        : trS(context, gate == PayoutGate.notConnected ? 'sub.gate.notConnected.text' : (gate.needsFix ? 'sub.gate.keepVisible' : 'sub.gate.draftOnly'));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(AppRadius.card)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20, color: fg),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(trS(context, 'sub.gate.${gate.name}.title'), style: AppText.body(14.5, w: FontWeight.w700, c: fg, h: 1.35)),
              const SizedBox(height: 3),
              Text(text, style: AppText.body(12.5, h: 1.45)),
            ]),
          ),
        ]),
        if (cta != null) ...[const SizedBox(height: 12), PrimaryButton(trS(context, cta), color: btn, height: 44, expand: false, onTap: onTap)],
      ]),
    );
  }
}

(Color, Color) subscriberStatusTone(SubscriberStatus s) => switch (s) {
      SubscriberStatus.active => (AppColors.greenLight, AppColors.greenOk),
      SubscriberStatus.paymentFailed => (AppColors.redBg, AppColors.redFg),
      SubscriberStatus.cancelScheduled => (AppColors.amberBg, AppColors.amberFg),
      SubscriberStatus.cancelled => (const Color(0xFFEEEAE2), const Color(0xFF5E6B57)),
    };

/// « Prochaine échéance le… », « Fin le… » selon le statut.
String subscriberNextLabel(BuildContext c, Subscriber s, DateFormatter f) {
  String d(DateTime? x) => x == null ? '–' : f(x);
  return switch (s.status) {
    SubscriberStatus.active => trS(c, 'sub.next', {'date': d(s.nextBillingDate)}),
    SubscriberStatus.paymentFailed => trS(c, 'sub.unpaid', {'date': d(s.nextBillingDate)}),
    SubscriberStatus.cancelScheduled => trS(c, 'sub.endsOn', {'date': d(s.endDate)}),
    SubscriberStatus.cancelled => trS(c, 'sub.endedOn', {'date': d(s.endDate)}),
  };
}

String subscriberUsage(Subscriber s) => s.sessionsIncluded == null ? '${s.sessionsUsed}' : '${s.sessionsUsed}/${s.sessionsIncluded}';

class _SubscriberRow extends StatelessWidget {
  const _SubscriberRow({required this.s, required this.formatDate, this.onTap});
  final Subscriber s;
  final DateFormatter formatDate;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final tone = subscriberStatusTone(s.status);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(children: [
          Avatar(s.clientName),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.clientName, style: AppText.body(14.5, w: FontWeight.w700)),
              const SizedBox(height: 3),
              Text(s.planName, style: AppText.muted(12.5)),
              const SizedBox(height: 5),
              Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Pill(trS(context, 'sub.sstatus.${s.status.name}'), bg: tone.$1, fg: tone.$2, height: 22),
                Text(subscriberNextLabel(context, s, formatDate), style: AppText.body(12, w: FontWeight.w600, c: const Color(0xFF5E6B57))),
              ]),
            ]),
          ),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
            Text(subscriberUsage(s), style: AppText.display(19)),
            Text(trS(context, 'sub.sessionsThisMonth'), style: AppText.body(11, w: FontWeight.w600, c: AppColors.textMuted)),
          ]),
        ]),
      ),
    );
  }
}

class _StatBox extends StatelessWidget {
  const _StatBox({required this.value, required this.label, this.color = AppColors.greenDeep});
  final String value, label;
  final Color color;
  @override
  Widget build(BuildContext context) => AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: Text(value, maxLines: 1, style: AppText.display(22, c: color))),
          const SizedBox(height: 6),
          Text(label, style: AppText.body(12, w: FontWeight.w600, c: AppColors.textMuted, h: 1.3)),
        ]),
      );
}

class _Skeleton extends StatelessWidget {
  const _Skeleton();
  @override
  Widget build(BuildContext context) => ResponsiveGrid(
        gap: 12,
        children: [for (final o in const [1.0, .7, .4, .25]) Opacity(opacity: o, child: Container(height: 150, decoration: BoxDecoration(color: const Color(0xFFECE7DE), borderRadius: BorderRadius.circular(AppRadius.card))))],
      );
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.title, required this.text, required this.retry, this.onRetry});
  final String title, text, retry;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
        child: Column(children: [
          Container(width: 56, height: 56, decoration: const BoxDecoration(color: AppColors.redBg, shape: BoxShape.circle), child: const Icon(Icons.wifi_off_rounded, color: AppColors.redFg)),
          const SizedBox(height: 12),
          Text(title, textAlign: TextAlign.center, style: AppText.title(20)),
          const SizedBox(height: 8),
          Text(text, textAlign: TextAlign.center, style: AppText.body(13.5, c: AppColors.textMuted, h: 1.5)),
          const SizedBox(height: 14),
          PrimaryButton(retry, icon: Icons.refresh_rounded, height: 46, expand: false, onTap: onRetry),
        ]),
      );
}
