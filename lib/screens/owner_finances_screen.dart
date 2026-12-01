import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../models/charge_model.dart';
import '../providers/owner_providers.dart';
import '../services/app_localizations.dart';
import '../services/database_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../utils/currency_helper.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';

final _db = DatabaseService();

typedef _MonthKey = (String salonId, int year, int month);

// Revenue for a (salon, month). Re-aggregated whenever nearby appointments
// change, so a RDV auto-completed by the CF shows up without reopening.
final _financeRevenueProvider =
    FutureProvider.autoDispose.family<double, _MonthKey>((ref, k) {
  ref.watch(ownerHomeAppointmentsProvider);
  return _db.getMonthlyRevenue(k.$1, k.$2, k.$3);
});

// Charges stream memoized per month — creating it inline in build()
// re-subscribed on every setState (flash of "no charges").
final _financeChargesProvider = StreamProvider.autoDispose
    .family<List<ChargeModel>, _MonthKey>((ref, k) {
  return _db.getCharges(k.$1, k.$3, k.$2);
});

// Revenue vs charges for the 6 months ending at the selected month (oldest
// first): one sum() aggregate + one charges query per month, one-shot.
final _financeTrendProvider = FutureProvider.autoDispose
    .family<List<(int year, int month, double revenue, double charges)>, _MonthKey>(
        (ref, k) async {
  final months = [
    for (var i = 5; i >= 0; i--) DateTime(k.$2, k.$3 - i),
  ];
  return Future.wait(months.map((m) async {
    final results = await Future.wait([
      _db.getMonthlyRevenue(k.$1, m.year, m.month),
      _db.getCharges(k.$1, m.month, m.year).first,
    ]);
    final charges = (results[1] as List<ChargeModel>)
        .fold<double>(0, (acc, c) => acc + c.amount);
    return (m.year, m.month, results[0] as double, charges);
  }));
});

// Stored charge types are French keys ('Loyer'…) → icon + semantic tone.
const _chargeTypeStyle = <String, (IconData, Color, Color)>{
  'Salaire': (Icons.people_outline_rounded, AppColors.greenLight, AppColors.greenOk),
  'Loyer': (Icons.home_outlined, AppColors.redBg, AppColors.redFg),
  'Produits': (Icons.shopping_bag_outlined, AppColors.orangeBg, AppColors.orangeFg),
  'Équipement': (Icons.build_outlined, AppColors.blueBg, AppColors.blueFg),
  'Factures': (Icons.receipt_outlined, AppColors.amberBg, AppColors.amberFg),
  'Marketing': (Icons.campaign_outlined, AppColors.plumBg, AppColors.plumFg),
  'Autre': (Icons.more_horiz_rounded, AppColors.beige, AppColors.textMuted),
};

class OwnerFinancesScreen extends ConsumerStatefulWidget {
  const OwnerFinancesScreen({super.key});

  @override
  ConsumerState<OwnerFinancesScreen> createState() =>
      _OwnerFinancesScreenState();
}

class _OwnerFinancesScreenState extends ConsumerState<OwnerFinancesScreen> {
  static const _monthKeys = [
    'finances_month_january', 'finances_month_february', 'finances_month_march',
    'finances_month_april', 'finances_month_may', 'finances_month_june',
    'finances_month_july', 'finances_month_august', 'finances_month_september',
    'finances_month_october', 'finances_month_november', 'finances_month_december',
  ];

  static const _monthFallbacks = [
    'Janvier', 'Février', 'Mars', 'Avril', 'Mai', 'Juin',
    'Juillet', 'Août', 'Septembre', 'Octobre', 'Novembre', 'Décembre',
  ];

  late int _selectedMonth;
  late int _selectedYear;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedMonth = now.month;
    _selectedYear = now.year;
  }

  bool get _isCurrentMonth {
    final now = DateTime.now();
    return _selectedYear == now.year && _selectedMonth == now.month;
  }

  List<String> _getLocalizedMonths(AppLocalizations? l) {
    return List.generate(12, (i) =>
      l?.tr(_monthKeys[i]) ?? _monthFallbacks[i],
    );
  }

  void _prevMonth() {
    setState(() {
      if (_selectedMonth == 1) {
        _selectedMonth = 12;
        _selectedYear--;
      } else {
        _selectedMonth--;
      }
    });
  }

  void _nextMonth() {
    // No future months: there is nothing to account for yet.
    if (_isCurrentMonth) return;
    setState(() {
      if (_selectedMonth == 12) {
        _selectedMonth = 1;
        _selectedYear++;
      } else {
        _selectedMonth++;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tablet = isTablet(context);
    final salonAsync = ref.watch(ownerSalonProvider);
    final salonId = salonAsync.valueOrNull?.id;
    final currency = salonAsync.valueOrNull?.currency ?? 'MAD';
    final months = _getLocalizedMonths(l);

    final header = ScreenTitle(
      l?.tr('finances_title') ?? 'Finances',
      // On tablet the screen lives inside the sidebar shell (no route).
      onBack: tablet ? null : () => Navigator.maybePop(context),
      actions: [
        Tooltip(
          message: l?.tr('finances_add_charge') ?? 'Ajouter une charge',
          child: RoundIconButton(
            icon: Icons.add_rounded,
            bg: AppColors.green,
            fg: Colors.white,
            onTap: salonId == null
                ? null
                : () => _showAddChargeSheet(context, salonId),
          ),
        ),
      ],
    );

    final monthSelector = _MonthSelector(
      label: '${months[_selectedMonth - 1]} $_selectedYear',
      onPrev: _prevMonth,
      onNext: _isCurrentMonth ? null : _nextMonth,
    );

    final wide = isWideLayout(context);
    Widget? deskBody;
    Widget body;
    if (salonId == null) {
      body = monthSelector;
    } else {
      final key = (salonId, _selectedYear, _selectedMonth);
      final revenueAsync = ref.watch(_financeRevenueProvider(key));
      final loadingRevenue = revenueAsync.isLoading;
      final revenue = revenueAsync.valueOrNull ?? 0.0;
      final charges = ref.watch(_financeChargesProvider(key)).valueOrNull ??
          const <ChargeModel>[];
      final totalCharges =
          charges.fold<double>(0, (acc, c) => acc + c.amount);
      final fixedCharges = charges
          .where((c) => c.category == 'Fixe')
          .fold<double>(0, (acc, c) => acc + c.amount);
      final variableCharges = totalCharges - fixedCharges;
      final profit = revenue - totalCharges;
      String fmt(double v) => CurrencyHelper.format(v, currency);

      final revenueCard = _AmountCard(
        label: l?.tr('finances_revenue') ?? 'Revenus',
        value: loadingRevenue ? '...' : fmt(revenue),
        icon: Icons.trending_up_rounded,
        bg: AppColors.greenSoft,
        fg: AppColors.greenOk,
      );
      final chargesCard = _AmountCard(
        label: l?.tr('finances_charges') ?? 'Charges',
        value: fmt(totalCharges),
        icon: Icons.trending_down_rounded,
        bg: AppColors.redBg,
        fg: AppColors.redFg,
      );
      final profitHero = _ProfitHero(
        profit: loadingRevenue ? '...' : fmt(profit),
        breakdown: loadingRevenue
            ? null
            : (l?.tr('finances_profit_breakdown') ??
                    '{revenue} de revenus − {charges} de charges')
                .replaceAll('{revenue}', fmt(revenue))
                .replaceAll('{charges}', fmt(totalCharges)),
        margin: (!loadingRevenue && revenue > 0)
            ? (l?.tr('finances_net_margin') ?? 'Marge {pct} %')
                .replaceAll('{pct}',
                    (profit / revenue * 100).toStringAsFixed(0))
            : null,
      );
      final trend = ref.watch(_financeTrendProvider(key)).valueOrNull;
      final pnlRows = Column(children: [
              _PnlRow(
                label: l?.tr('finances_pnl_revenue_appointments') ??
                    'Revenus des RDV terminés',
                value: loadingRevenue ? '...' : '+ ${fmt(revenue)}',
                color: AppColors.greenOk,
              ),
              const Divider(height: 1, thickness: 1, color: AppColors.divider),
              _PnlRow(
                label: l?.tr('finances_pnl_fixed_charges') ?? 'Charges fixes',
                value: '− ${fmt(fixedCharges)}',
                color: AppColors.redFg,
              ),
              const Divider(height: 1, thickness: 1, color: AppColors.divider),
              _PnlRow(
                label: l?.tr('finances_pnl_variable_charges') ??
                    'Charges variables',
                value: '− ${fmt(variableCharges)}',
                color: AppColors.redFg,
              ),
              const Divider(height: 1, thickness: 1.5, color: AppColors.border),
              _PnlRow(
                label: l?.tr('finances_net_profit') ?? 'Bénéfice net',
                value: loadingRevenue ? '...' : fmt(profit),
                color: profit < 0 ? AppColors.redFg : AppColors.greenDeep,
                strong: true,
              ),
            ]);

      final left = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          monthSelector,
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: revenueCard),
            const SizedBox(width: 10),
            Expanded(child: chargesCard),
          ]),
          const SizedBox(height: 12),
          profitHero,
          const SizedBox(height: 12),
          _RevenueChargesChart(data: trend),
          const SizedBox(height: 20),
          SectionLabel(l?.tr('finances_pnl_title') ?? 'Compte de résultat'),
          const SizedBox(height: 8),
          AppCard(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: pnlRows,
          ),
        ],
      );

      if (wide) {
        deskBody = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: revenueCard),
                const SizedBox(width: 16),
                Expanded(child: chargesCard),
                const SizedBox(width: 16),
                Expanded(flex: 2, child: profitHero),
              ]),
            ),
            const SizedBox(height: 16),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                flex: 10,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _RevenueChargesChart(data: trend, barHeight: 150),
                  const SizedBox(height: 16),
                  AppCard(
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Text(
                        (l?.tr('finances_pnl_title') ?? 'Compte de résultat').toUpperCase(),
                        style: AppText.label(),
                      ),
                      const SizedBox(height: 4),
                      pnlRows,
                    ]),
                  ),
                ]),
              ),
              const SizedBox(width: 16),
              Expanded(
                flex: 12,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SectionLabel(
                    l?.tr('finances_monthly_charges') ?? 'Charges du mois',
                    count: charges.isEmpty ? null : charges.length,
                  ),
                  const SizedBox(height: 8),
                  if (charges.isEmpty)
                    _EmptyCharges(onAdd: () => _showAddChargeSheet(context, salonId))
                  else
                    DeskTable<ChargeModel>(
                      shrinkWrap: true,
                      columns: [
                        DeskCol(l?.tr('promotions_field_type') ?? 'Type', flex: 4),
                        DeskCol(l?.tr('finances_col_label') ?? 'Libellé', flex: 11),
                        DeskCol(l?.tr('finances_category_label') ?? 'Catégorie', flex: 5),
                        DeskCol(l?.tr('finances_amount_hint') ?? 'Montant', flex: 5, alignEnd: true),
                      ],
                      rows: charges,
                      cells: (c) {
                        final (icon, bg, fg) =
                            _chargeTypeStyle[c.type] ?? _chargeTypeStyle['Autre']!;
                        final fixed = c.category == 'Fixe';
                        return [
                          Tooltip(
                            message: _chargeTypeLabel(l, c.type),
                            child: IconTile(icon, bg: bg, fg: fg, size: 34, radius: 10),
                          ),
                          DeskCell2(c.label, _chargeTypeLabel(l, c.type)),
                          Pill(
                            _chargeCategoryLabel(l, c.category),
                            bg: fixed ? AppColors.blueBg : AppColors.goldBg,
                            fg: fixed ? AppColors.blueFg : AppColors.goldFg,
                          ),
                          Text(
                            CurrencyHelper.format(c.amount, currency),
                            maxLines: 1,
                            style: AppText.body(13.5, w: FontWeight.w800, c: AppColors.redFg),
                          ),
                        ];
                      },
                      trailing: (c) => IconButton(
                        icon: const Icon(Icons.delete_outline_rounded,
                            size: 19, color: AppColors.redFg),
                        tooltip: l?.tr('common_delete') ?? 'Supprimer',
                        onPressed: () => _confirmDeleteCharge(c, currency),
                      ),
                    ),
                ]),
              ),
            ]),
          ],
        );
      }

      final right = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(
            l?.tr('finances_monthly_charges') ?? 'Charges du mois',
            count: charges.isEmpty ? null : charges.length,
            trailing: charges.isNotEmpty
                ? PrimaryButton(
                    l?.tr('finances_add') ?? 'Ajouter',
                    icon: Icons.add_rounded,
                    height: 36,
                    expand: false,
                    onTap: () => _showAddChargeSheet(context, salonId),
                  )
                : null,
          ),
          const SizedBox(height: 8),
          if (charges.isEmpty)
            _EmptyCharges(onAdd: () => _showAddChargeSheet(context, salonId))
          else
            DividedList(children: [
              for (final c in charges)
                _ChargeRow(
                  charge: c,
                  currency: currency,
                  onDelete: () => _confirmDeleteCharge(c, currency),
                ),
            ]),
        ],
      );

      body = tablet
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: left),
                const SizedBox(width: 20),
                Expanded(child: right),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [left, const SizedBox(height: 22), right],
            );
    }

    if (wide) {
      // ── Web dashboard (Claude Design « Finances ») ──
      return Scaffold(
        backgroundColor: AppColors.cream,
        body: SafeArea(
          child: DeskPage(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DeskHeader(
                  l?.tr('finances_title') ?? 'Finances',
                  actions: [
                    _DeskMonthPill(
                      label: '${months[_selectedMonth - 1]} $_selectedYear',
                      onPrev: _prevMonth,
                      onNext: _isCurrentMonth ? null : _nextMonth,
                    ),
                    PrimaryButton(
                      l?.tr('finances_add_charge') ?? 'Ajouter une charge',
                      icon: Icons.add_rounded,
                      height: 44,
                      expand: false,
                      onTap: salonId == null
                          ? null
                          : () => _showAddChargeSheet(context, salonId),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                ?deskBody,
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
              tablet ? 28 : 20, tablet ? 24 : 12, tablet ? 28 : 20, 32),
          child: MaxWidth(
            width: tablet ? 1100 : 720,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                const SizedBox(height: 16),
                body,
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDeleteCharge(ChargeModel charge, String currency) async {
    final l = AppLocalizations.of(context);
    final ok = await showConfirm(
      context,
      icon: Icons.delete_outline_rounded,
      title: l?.tr('finances_delete_charge_title') ?? 'Supprimer cette charge ?',
      text: '${charge.label} · ${CurrencyHelper.format(charge.amount, currency)}',
      confirm: l?.tr('common_delete') ?? 'Supprimer',
      cancel: l?.tr('common_cancel') ?? 'Annuler',
    );
    if (!ok) return;
    await _db.deleteCharge(charge.id);
    // Tendance 6 mois = requête ponctuelle : à relancer après la suppression.
    if (mounted) ref.invalidate(_financeTrendProvider);
  }

  void _showAddChargeSheet(BuildContext context, String salonId) {
    final l = AppLocalizations.of(context);
    showAdaptiveSheet(
      context,
      title: l?.tr('finances_add_charge') ?? 'Ajouter une charge',
      heightFactor: .85,
      builder: (_) => _AddChargeSheet(
        salonId: salonId,
        month: _selectedMonth,
        year: _selectedYear,
        currency: ref.read(ownerSalonProvider).valueOrNull?.currency ?? 'MAD',
        // Tendance 6 mois = requête ponctuelle : à relancer après l'ajout.
        onSaved: () {
          if (mounted) ref.invalidate(_financeTrendProvider);
        },
      ),
    );
  }
}

// ── Add Charge Sheet ────────────────────────────────────────────────────────

class _AddChargeSheet extends StatefulWidget {
  const _AddChargeSheet({
    required this.salonId,
    required this.month,
    required this.year,
    this.currency = 'MAD',
    this.onSaved,
  });
  final String salonId;
  final int month;
  final int year;
  final String currency;
  final VoidCallback? onSaved;

  @override
  State<_AddChargeSheet> createState() => _AddChargeSheetState();
}

class _AddChargeSheetState extends State<_AddChargeSheet> {
  final _labelCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();
  String _category = 'Fixe';
  String _type = 'Autre';
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _labelCtrl.dispose();
    _amountCtrl.dispose();
    super.dispose();
  }

  Map<String, String> _localizedChargeTypes(AppLocalizations? l) => {
    'Salaire': l?.tr('finances_charge_salary') ?? 'Salaire',
    'Loyer': l?.tr('finances_charge_rent') ?? 'Loyer',
    'Produits': l?.tr('finances_charge_products') ?? 'Produits',
    'Équipement': l?.tr('finances_charge_equipment') ?? 'Équipement',
    'Factures': l?.tr('finances_charge_bills') ?? 'Factures',
    'Marketing': l?.tr('finances_charge_marketing') ?? 'Marketing',
    'Autre': l?.tr('finances_charge_other') ?? 'Autre',
  };

  static const _categories = ['Fixe', 'Variable'];

  Map<String, String> _localizedCategories(AppLocalizations? l) => {
    'Fixe': l?.tr('finances_category_fixed') ?? 'Fixe',
    'Variable': l?.tr('finances_category_variable') ?? 'Variable',
  };

  Future<void> _save() async {
    final label = _labelCtrl.text.trim();
    final amount =
        double.tryParse(_amountCtrl.text.replaceAll(',', '.'));
    final l = AppLocalizations.of(context);
    String? error;
    if (label.isEmpty) {
      error = l?.tr('finances_label_required') ?? 'Veuillez saisir un libellé.';
    } else if (amount == null || amount <= 0) {
      error = l?.tr('finances_amount_required') ?? 'Veuillez saisir un montant valide.';
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() => _error = null);

    setState(() => _saving = true);
    try {
      await _db.addCharge(ChargeModel(
        id: '',
        salonId: widget.salonId,
        label: label,
        category: _category,
        type: _type,
        amount: amount!,
        month: widget.month,
        year: widget.year,
        createdAt: DateTime.now(),
      ));
      widget.onSaved?.call();
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final chargeTypeLabels = _localizedChargeTypes(l);
    final categoryLabels = _localizedCategories(l);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FieldLabel(l?.tr('finances_type_label') ?? 'Type de charge'),
        Wrap(
          children: [
            for (final entry in _chargeTypeStyle.entries)
              Padding(
                padding: const EdgeInsets.only(right: 8, bottom: 8),
                child: AppChip(
                  chargeTypeLabels[entry.key] ?? entry.key,
                  active: _type == entry.key,
                  onTap: () => setState(() => _type = entry.key),
                  leading: Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Icon(
                      entry.value.$1,
                      size: 16,
                      color: _type == entry.key
                          ? AppColors.cream
                          : entry.value.$3,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        AppField(
          label: l?.tr('finances_label_hint') ??
              'Libellé (ex: Loyer local, Salaire Ahmed…)',
          controller: _labelCtrl,
          fill: AppColors.cream,
        ),
        const SizedBox(height: 14),
        FieldLabel(l?.tr('finances_amount_hint') ?? 'Montant'),
        TextFormField(
          controller: _amountCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[\d,\.]')),
          ],
          style: AppText.body(14.5, w: FontWeight.w600),
          decoration: InputDecoration(
            fillColor: AppColors.cream,
            suffixText: widget.currency,
            suffixStyle: AppText.body(14, w: FontWeight.w700, c: AppColors.textMuted),
          ),
        ),
        const SizedBox(height: 14),
        FieldLabel(l?.tr('finances_category_label') ?? 'Catégorie'),
        Segmented(
          items: [for (final c in _categories) categoryLabels[c] ?? c],
          selected: _categories.indexOf(_category),
          bg: AppColors.beige,
          onSelect: (i) => setState(() => _category = _categories[i]),
        ),
        if (_error != null) ...[
          const SizedBox(height: 14),
          InfoBox(
            text: _error!,
            icon: Icons.error_outline_rounded,
            bg: AppColors.redBg,
            fg: AppColors.redFg,
          ),
        ],
        const SizedBox(height: 22),
        if (_saving)
          const SizedBox(
            height: 54,
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                    color: AppColors.green, strokeWidth: 2),
              ),
            ),
          )
        else
          PrimaryButton(
            l?.tr('finances_save') ?? 'Enregistrer',
            onTap: _save,
          ),
      ],
    );
  }
}

// ── Charge Row ──────────────────────────────────────────────────────────────

class _ChargeRow extends StatelessWidget {
  const _ChargeRow({required this.charge, required this.onDelete, this.currency = 'MAD'});
  final ChargeModel charge;
  final VoidCallback onDelete;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final (icon, bg, fg) =
        _chargeTypeStyle[charge.type] ?? _chargeTypeStyle['Autre']!;

    return ListRow(
      leading: IconTile(icon, bg: bg, fg: fg, size: 40),
      title: charge.label,
      subtitle: _chargeSubtitle(context, charge),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            CurrencyHelper.format(charge.amount, currency),
            style: AppText.body(14, w: FontWeight.w800, c: AppColors.redFg),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline_rounded,
                size: 19, color: AppColors.textMuted),
            tooltip: l?.tr('common_delete') ?? 'Supprimer',
            onPressed: onDelete,
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
    );
  }
}

// ── Shared Widgets ──────────────────────────────────────────────────────────

class _MonthSelector extends StatelessWidget {
  const _MonthSelector({
    required this.label,
    required this.onPrev,
    required this.onNext,
  });
  final String label;
  final VoidCallback onPrev;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final canNext = onNext != null;
    return AppCard(
      padding: const EdgeInsets.all(6),
      child: Row(
        children: [
          RoundIconButton(
            icon: Icons.chevron_left_rounded,
            bg: AppColors.beige,
            onTap: onPrev,
          ),
          Expanded(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: AppText.body(15, w: FontWeight.w700),
            ),
          ),
          RoundIconButton(
            icon: Icons.chevron_right_rounded,
            bg: canNext ? AppColors.beige : AppColors.cream,
            fg: canNext ? AppColors.greenDeep : AppColors.textDisabled,
            onTap: onNext,
          ),
        ],
      ),
    );
  }
}

class _AmountCard extends StatelessWidget {
  const _AmountCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.bg,
    required this.fg,
  });
  final String label;
  final String value;
  final IconData icon;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            IconTile(icon, bg: bg, fg: fg, size: 30, radius: 15),
            const SizedBox(width: 8),
            Expanded(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.body(12, w: FontWeight.w600, c: AppColors.textMuted)),
            ),
          ]),
          const SizedBox(height: 10),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: AppText.display(21, c: fg)),
          ),
        ],
      ),
    );
  }
}

class _ProfitHero extends StatelessWidget {
  const _ProfitHero({required this.profit, this.breakdown, this.margin});
  final String profit;
  final String? breakdown;
  final String? margin;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return HeroCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.account_balance_wallet_outlined,
                size: 16, color: AppColors.greenBar),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                (l?.tr('finances_net_profit') ?? 'Bénéfice net').toUpperCase(),
                style: AppText.label(c: AppColors.greenBar),
              ),
            ),
            if (margin != null)
              Pill(margin!,
                  bg: AppColors.cream.withValues(alpha: .14),
                  fg: AppColors.cream,
                  height: 22),
          ]),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(profit, style: AppText.display(38, c: AppColors.cream)),
          ),
          if (breakdown != null) ...[
            const SizedBox(height: 6),
            Text(breakdown!,
                style: AppText.body(12.5,
                    c: AppColors.cream.withValues(alpha: .75))),
          ],
        ],
      ),
    );
  }
}

class _PnlRow extends StatelessWidget {
  const _PnlRow({
    required this.label,
    required this.value,
    required this.color,
    this.strong = false,
  });
  final String label;
  final String value;
  final Color color;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: strong ? 52 : 46),
      child: Row(children: [
        Expanded(
          child: Text(
            label,
            style: strong
                ? AppText.body(14.5, w: FontWeight.w800)
                : AppText.body(13.5, w: FontWeight.w600, c: AppColors.textMuted),
          ),
        ),
        const SizedBox(width: 12),
        Text(
          value,
          style: strong
              ? AppText.display(18, c: color)
              : AppText.body(14, w: FontWeight.w700, c: color),
        ),
      ]),
    );
  }
}

class _EmptyCharges extends StatelessWidget {
  const _EmptyCharges({required this.onAdd});
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: Column(
        children: [
          EmptyState(
            icon: Icons.receipt_long_outlined,
            title: l?.tr('finances_no_charges') ?? 'Aucune charge enregistrée',
            text: l?.tr('finances_no_charges_hint') ??
                'Loyer, fournitures, salaires...\nEnregistrez vos dépenses pour suivre la rentabilité.',
            boxed: false,
          ),
          PrimaryButton(
            l?.tr('finances_add_charge') ?? 'Ajouter une charge',
            icon: Icons.add_rounded,
            height: 46,
            expand: false,
            onTap: onAdd,
          ),
        ],
      ),
    );
  }
}

// Stored type/category values are French keys ('Loyer', 'Fixe'…); show
// them translated instead of raw.
const _chargeTypeKeys = {
  'Salaire': 'finances_charge_salary',
  'Loyer': 'finances_charge_rent',
  'Produits': 'finances_charge_products',
  'Équipement': 'finances_charge_equipment',
  'Factures': 'finances_charge_bills',
  'Marketing': 'finances_charge_marketing',
  'Autre': 'finances_charge_other',
};
const _chargeCategoryKeys = {
  'Fixe': 'finances_category_fixed',
  'Variable': 'finances_category_variable',
};

String _chargeTypeLabel(AppLocalizations? l, String type) =>
    _chargeTypeKeys[type] != null ? (l?.tr(_chargeTypeKeys[type]!) ?? type) : type;

String _chargeCategoryLabel(AppLocalizations? l, String category) =>
    _chargeCategoryKeys[category] != null
        ? (l?.tr(_chargeCategoryKeys[category]!) ?? category)
        : category;

String _chargeSubtitle(BuildContext context, ChargeModel c) {
  final l = AppLocalizations.of(context);
  return '${_chargeTypeLabel(l, c.type)} · ${_chargeCategoryLabel(l, c.category)}';
}

/// Web header month selector: ‹ Mois Année › in a white pill.
class _DeskMonthPill extends StatelessWidget {
  const _DeskMonthPill({required this.label, required this.onPrev, required this.onNext});
  final String label;
  final VoidCallback onPrev;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final canNext = onNext != null;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        RoundIconButton(icon: Icons.chevron_left_rounded, bg: AppColors.beige, size: 36, onTap: onPrev),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 130),
          child: Text(label, textAlign: TextAlign.center, style: AppText.body(14, w: FontWeight.w700)),
        ),
        RoundIconButton(
          icon: Icons.chevron_right_rounded,
          bg: canNext ? AppColors.beige : AppColors.cream,
          fg: canNext ? AppColors.greenDeep : AppColors.textDisabled,
          size: 36,
          onTap: onNext,
        ),
      ]),
    );
  }
}

/// "Revenus vs charges": paired bars for the last 6 months, the selected
/// month (last pair) highlighted.
class _RevenueChargesChart extends StatelessWidget {
  const _RevenueChargesChart({required this.data, this.barHeight = 92});
  final double barHeight;
  final List<(int year, int month, double revenue, double charges)>? data;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final rows = data;
    final maxV = rows == null
        ? 0.0
        : rows.fold<double>(0, (m, r) => [m, r.$3, r.$4].reduce((a, b) => a > b ? a : b));
    final barH = barHeight;

    Widget legend(Color c, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(t, style: AppText.muted(12)),
        ]);

    Widget bar(double v, Color c) => Container(
          width: 12,
          height: maxV <= 0 ? 4 : (v / maxV * barH).clamp(4, barH).toDouble(),
          decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(6)),
        );

    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Text(l?.tr('finances_trend_title') ?? 'Revenus vs charges',
                style: AppText.body(15, w: FontWeight.w700)),
          ),
          legend(AppColors.greenBar, l?.tr('finances_revenue') ?? 'Revenus'),
          const SizedBox(width: 12),
          legend(const Color(0xFFD9CDB8), l?.tr('finances_charges') ?? 'Charges'),
        ]),
        const SizedBox(height: 16),
        SizedBox(
          height: barH + 26,
          child: rows == null
              ? const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (var i = 0; i < rows.length; i++)
                      Expanded(
                        child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              bar(rows[i].$3, i == rows.length - 1 ? AppColors.green : AppColors.greenBar),
                              const SizedBox(width: 4),
                              bar(rows[i].$4, const Color(0xFFD9CDB8)),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            DateFormat.MMM(locale).format(DateTime(rows[i].$1, rows[i].$2)),
                            maxLines: 1,
                            style: AppText.body(11.5,
                                w: i == rows.length - 1 ? FontWeight.w800 : FontWeight.w600,
                                c: i == rows.length - 1 ? AppColors.greenDeep : AppColors.textMuted),
                          ),
                        ]),
                      ),
                  ],
                ),
        ),
      ]),
    );
  }
}
