import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/inventory_model.dart';
import '../providers/owner_providers.dart';
import '../services/app_localizations.dart';
import '../services/database_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import 'owner_boutique_screen.dart';
import '../utils/currency_helper.dart';

final _db = DatabaseService();

/// Display label for a stored inventory category (Firestore keeps the
/// French value, only the label is localized).
String _categoryLabel(AppLocalizations? l, String cat) {
  const keys = {
    'Produit': 'inventory_category_product',
    'Consommable': 'inventory_category_consumable',
    'Équipement': 'inventory_category_equipment',
  };
  final k = keys[cat];
  return k == null ? cat : (l?.tr(k) ?? cat);
}

/// Display label for a stored unit.
String _unitLabel(AppLocalizations? l, String unit) {
  const keys = {
    'unité': 'inventory_unit_piece',
    'ml': 'inventory_unit_ml',
    'L': 'inventory_unit_l',
    'g': 'inventory_unit_g',
    'kg': 'inventory_unit_kg',
  };
  final k = keys[unit];
  return k == null ? unit : (l?.tr(k) ?? unit);
}

/// Short form: bottom sheet on phone, centered dialog (max 600 px) on tablet.
Future<void> _showFormSheet(
  BuildContext context, {
  required String title,
  required Widget child,
}) {
  if (isTablet(context)) {
    return showAdaptiveSheet<void>(
      context,
      title: title,
      builder: (_) => child,
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(title, style: AppText.title(23))),
                RoundIconButton(
                  icon: Icons.close_rounded,
                  bg: AppColors.beige,
                  size: 40,
                  onTap: () => Navigator.pop(ctx),
                ),
              ],
            ),
            const SizedBox(height: 16),
            child,
          ],
        ),
      ),
    ),
  );
}

/// Full-width button showing a spinner while saving.
class _BusyButton extends StatelessWidget {
  const _BusyButton();
  @override
  Widget build(BuildContext context) => Container(
    height: 54,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: AppColors.green.withValues(alpha: .7),
      borderRadius: BorderRadius.circular(27),
    ),
    child: const SizedBox(
      width: 22,
      height: 22,
      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
    ),
  );
}

/// Former standalone "Stock" screen: consumables now live in the
/// "Consommables" tab of the merged Stock & Produits screen. Kept so every
/// existing entry point (tasks card, notifications) lands on that tab.
class OwnerInventoryScreen extends StatelessWidget {
  const OwnerInventoryScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      const OwnerBoutiqueScreen(initialTab: OwnerBoutiqueScreen.tabSupplies);
}

/// Consumables inventory, embedded as a tab of [OwnerBoutiqueScreen].
class OwnerInventoryTab extends ConsumerWidget {
  const OwnerInventoryTab({super.key});

  /// Opens the add-item form (the merged screen's "+" on this tab).
  static void openAdd(BuildContext context, WidgetRef ref) {
    final salon = ref.read(ownerSalonProvider).valueOrNull;
    if (salon == null) return;
    const OwnerInventoryTab()._showAddItemSheet(
      context,
      salon.id,
      salon.currency,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final inventoryAsync = ref.watch(ownerInventoryProvider);
    final tablet = isTablet(context);
    // Large screen: the DeskPage frame of the parent screen already pads.
    final wide = isWideLayout(context);
    final hp = wide ? 0.0 : (tablet ? 28.0 : 20.0);

    void openAdd() => OwnerInventoryTab.openAdd(context, ref);

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(hp, wide ? 0 : 8, hp, 32),
      child: MaxWidth(
        width: wide ? 1280 : 1100,
        child: inventoryAsync.when(
          loading: () => const Padding(
            padding: EdgeInsets.symmetric(vertical: 60),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (e, _) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 60),
            child: Center(
              child: Text(
                '${l?.tr('common_error_short') ?? 'Erreur'}: $e',
                style: AppText.muted(14),
              ),
            ),
          ),
          data: (items) {
            final lowCount = items.where((i) => i.isLow).length;

            final inventorySection = items.isEmpty
                ? _EmptySection(
                    icon: Icons.inventory_2_outlined,
                    title:
                        l?.tr('inventory_empty_title') ??
                        'Aucun produit ajouté',
                    subtitle:
                        l?.tr('inventory_empty_subtitle') ??
                        'Gérez vos produits et consommables en ajoutant des articles à votre inventaire.',
                    actionLabel:
                        l?.tr('inventory_add_product') ?? 'Ajouter un produit',
                    onAction: openAdd,
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SectionLabel(
                        l?.tr('inventory_section_title') ?? 'Inventaire',
                        count: items.length,
                      ),
                      const SizedBox(height: 8),
                      if (wide)
                        _InventoryTable(
                          items: items,
                          onEdit: (item) =>
                              _showEditQuantitySheet(context, item),
                          onDelete: (item) => _confirmDelete(context, item.id),
                        )
                      else
                      DividedList(
                        children: [
                          for (final item in items)
                            _InventoryTile(
                              item: item,
                              onEdit: () =>
                                  _showEditQuantitySheet(context, item),
                              onDelete: () => _confirmDelete(context, item.id),
                            ),
                        ],
                      ),
                    ],
                  );

            final summary = IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: StatTile(
                          icon: Icons.inventory_2_outlined,
                          label: l?.tr('inventory_products_tab') ?? 'Produits',
                          value: '${items.length}',
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: StatTile(
                          icon: Icons.warning_amber_rounded,
                          iconBg: AppColors.orangeBg,
                          iconFg: AppColors.orangeFg,
                          valueColor: lowCount > 0 ? AppColors.orangeFg : null,
                          label:
                              l?.tr('inventory_low_stock_tab') ??
                              'Stock faible',
                          value: '$lowCount',
                        ),
                      ),
                    ],
                  ),
                );

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Summary cards
                if (wide)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 620),
                      child: summary,
                    ),
                  )
                else
                  summary,
                const SizedBox(height: 22),
                inventorySection,
              ],
            );
          },
        ),
      ),
    );
  }

  void _showAddItemSheet(
    BuildContext context,
    String salonId,
    String currency,
  ) {
    final l = AppLocalizations.of(context);
    _showFormSheet(
      context,
      title: l?.tr('inventory_add_product') ?? 'Ajouter un produit',
      child: _AddItemSheet(salonId: salonId, currency: currency),
    );
  }

  void _showEditQuantitySheet(BuildContext context, InventoryModel item) {
    final l = AppLocalizations.of(context);
    _showFormSheet(
      context,
      title: l?.tr('inventory_edit_stock') ?? 'Modifier le stock',
      child: _EditQuantitySheet(item: item),
    );
  }

  Future<void> _confirmDelete(BuildContext context, String id) async {
    final l = AppLocalizations.of(context);
    final confirmed = await showConfirm(
      context,
      icon: Icons.delete_outline,
      title: l?.tr('inventory_delete_title') ?? 'Supprimer ce produit ?',
      text:
          l?.tr('inventory_delete_message') ?? 'Cette action est irréversible.',
      confirm: l?.tr('common_delete') ?? 'Supprimer',
      cancel: l?.tr('common_cancel') ?? 'Annuler',
    );
    if (confirmed == true) {
      await _db.deleteInventoryItem(id);
    }
  }
}

// ── Add Item Sheet ─────────────────────────────────────────────────────────

class _AddItemSheet extends StatefulWidget {
  const _AddItemSheet({required this.salonId, required this.currency});
  final String salonId;
  final String currency;

  @override
  State<_AddItemSheet> createState() => _AddItemSheetState();
}

class _AddItemSheetState extends State<_AddItemSheet> {
  final _nameCtrl = TextEditingController();
  final _qtyCtrl = TextEditingController(text: '1');
  final _minCtrl = TextEditingController(text: '2');
  final _priceCtrl = TextEditingController();
  String _category = 'Produit';
  String _unit = 'unité';
  bool _saving = false;

  final _categories = ['Produit', 'Consommable', 'Équipement'];
  final _units = ['unité', 'ml', 'L', 'g', 'kg'];

  @override
  void dispose() {
    _nameCtrl.dispose();
    _qtyCtrl.dispose();
    _minCtrl.dispose();
    _priceCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    final qty = int.tryParse(_qtyCtrl.text) ?? 1;
    final min = int.tryParse(_minCtrl.text) ?? 2;
    final price = double.tryParse(_priceCtrl.text.replaceAll(',', '.'));

    setState(() => _saving = true);
    try {
      await _db.addInventoryItem(
        InventoryModel(
          id: '',
          salonId: widget.salonId,
          name: name,
          category: _category,
          quantity: qty,
          minQuantity: min,
          unit: _unit,
          price: price,
          createdAt: DateTime.now(),
        ),
      );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      debugPrint('❌ addInventoryItem error: $e');
      if (mounted) {
        final l = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${l?.tr('common_error_short') ?? 'Erreur'}: $e'),
            backgroundColor: AppColors.redFg,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Field(
          label: l?.tr('inventory_product_name') ?? 'Nom du produit',
          controller: _nameCtrl,
        ),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FieldLabel(l?.tr('inventory_category') ?? 'Catégorie'),
                  _DropdownField<String>(
                    value: _category,
                    items: _categories,
                    label: (c) => _categoryLabel(l, c),
                    onChanged: (v) => setState(() => _category = v!),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FieldLabel(l?.tr('inventory_unit') ?? 'Unité'),
                  _DropdownField<String>(
                    value: _unit,
                    items: _units,
                    label: (u) => _unitLabel(l, u),
                    onChanged: (v) => setState(() => _unit = v!),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _Field(
                label: l?.tr('inventory_quantity') ?? 'Quantité',
                controller: _qtyCtrl,
                keyboard: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _Field(
                label:
                    l?.tr('inventory_alert_threshold') ?? 'Alerte stock (min)',
                controller: _minCtrl,
                keyboard: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _Field(
          label:
              l?.tr('inventory_unit_price') ??
              'Prix unitaire (${CurrencyHelper.symbol(widget.currency)}, optionnel)',
          controller: _priceCtrl,
          keyboard: const TextInputType.numberWithOptions(decimal: true),
        ),
        const SizedBox(height: 22),
        _saving
            ? const _BusyButton()
            : PrimaryButton(
                l?.tr('common_add') ?? 'Ajouter',
                icon: Icons.add_rounded,
                onTap: _save,
              ),
      ],
    );
  }
}

// ── Edit Quantity Sheet ────────────────────────────────────────────────────

class _EditQuantitySheet extends StatefulWidget {
  const _EditQuantitySheet({required this.item});
  final InventoryModel item;

  @override
  State<_EditQuantitySheet> createState() => _EditQuantitySheetState();
}

class _EditQuantitySheetState extends State<_EditQuantitySheet> {
  late final TextEditingController _qtyCtrl;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _qtyCtrl = TextEditingController(text: widget.item.quantity.toString());
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final qty = int.tryParse(_qtyCtrl.text);
    if (qty == null) return;
    setState(() => _saving = true);
    try {
      await _db.updateInventoryItem(widget.item.id, {'quantity': qty});
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconTile(
              Icons.inventory_2_outlined,
              bg: widget.item.isLow ? AppColors.orangeBg : AppColors.greenSoft,
              fg: widget.item.isLow ? AppColors.orangeFg : AppColors.green,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                widget.item.name,
                style: AppText.body(15, w: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        _Field(
          label:
              '${l?.tr('inventory_new_quantity') ?? 'Nouvelle quantité'} (${_unitLabel(l, widget.item.unit)})',
          controller: _qtyCtrl,
          keyboard: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        ),
        const SizedBox(height: 22),
        _saving
            ? const _BusyButton()
            : PrimaryButton(
                l?.tr('common_save') ?? 'Enregistrer',
                icon: Icons.check_rounded,
                onTap: _save,
              ),
      ],
    );
  }
}

// ── Inventory Tile ─────────────────────────────────────────────────────────

class _InventoryTile extends StatelessWidget {
  const _InventoryTile({
    required this.item,
    required this.onEdit,
    required this.onDelete,
  });
  final InventoryModel item;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final isLow = item.isLow;
    return InkWell(
      onTap: onEdit,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
          child: Row(
            children: [
              IconTile(
                Icons.inventory_2_outlined,
                bg: isLow ? AppColors.orangeBg : AppColors.greenSoft,
                fg: isLow ? AppColors.orangeFg : AppColors.green,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.name,
                      style: AppText.body(14.5, w: FontWeight.w700),
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${item.quantity} ${_unitLabel(l, item.unit)}',
                          style: AppText.body(
                            12.5,
                            w: isLow ? FontWeight.w700 : FontWeight.w500,
                            c: isLow ? AppColors.orangeFg : AppColors.textMuted,
                          ),
                        ),
                        Pill(_categoryLabel(l, item.category), height: 20),
                        if (isLow)
                          Pill(
                            l?.tr('inventory_low_stock_tab') ?? 'Stock faible',
                            icon: Icons.warning_amber_rounded,
                            bg: AppColors.orangeBg,
                            fg: AppColors.orangeFg,
                            height: 20,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: l?.tr('inventory_edit_stock') ?? 'Modifier le stock',
                icon: const Icon(
                  Icons.edit_outlined,
                  size: 19,
                  color: AppColors.textMuted,
                ),
                onPressed: onEdit,
              ),
              IconButton(
                tooltip: l?.tr('common_delete') ?? 'Supprimer',
                icon: const Icon(
                  Icons.delete_outline,
                  size: 19,
                  color: AppColors.redFg,
                ),
                onPressed: onDelete,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Large-screen table of the consumables (same data and actions as
/// [_InventoryTile]).
class _InventoryTable extends StatelessWidget {
  const _InventoryTable({
    required this.items,
    required this.onEdit,
    required this.onDelete,
  });
  final List<InventoryModel> items;
  final ValueChanged<InventoryModel> onEdit;
  final ValueChanged<InventoryModel> onDelete;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return DeskTable<InventoryModel>(
      shrinkWrap: true,
      rows: items,
      onTap: onEdit,
      columns: [
        DeskCol(l?.tr('inventory_col_name') ?? 'Nom', flex: 32),
        DeskCol(l?.tr('inventory_category') ?? 'Catégorie', flex: 16),
        DeskCol(l?.tr('inventory_quantity') ?? 'Quantité', flex: 14),
        const DeskCol('', flex: 14),
      ],
      trailing: (item) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: l?.tr('inventory_edit_stock') ?? 'Modifier le stock',
            icon: const Icon(
              Icons.edit_outlined,
              size: 19,
              color: AppColors.textMuted,
            ),
            onPressed: () => onEdit(item),
          ),
          IconButton(
            tooltip: l?.tr('common_delete') ?? 'Supprimer',
            icon: const Icon(
              Icons.delete_outline,
              size: 19,
              color: AppColors.redFg,
            ),
            onPressed: () => onDelete(item),
          ),
        ],
      ),
      cells: (item) {
        final isLow = item.isLow;
        return [
          Row(
            children: [
              IconTile(
                Icons.inventory_2_outlined,
                bg: isLow ? AppColors.orangeBg : AppColors.greenSoft,
                fg: isLow ? AppColors.orangeFg : AppColors.green,
                size: 34,
                radius: 11,
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.body(13.5, w: FontWeight.w700),
                ),
              ),
            ],
          ),
          Pill(_categoryLabel(l, item.category), height: 22),
          Text(
            '${item.quantity} ${_unitLabel(l, item.unit)}',
            style: AppText.body(
              13.5,
              w: FontWeight.w700,
              c: isLow ? AppColors.orangeFg : AppColors.greenDeep,
            ),
          ),
          if (isLow)
            Pill(
              l?.tr('inventory_low_stock_tab') ?? 'Stock faible',
              icon: Icons.warning_amber_rounded,
              bg: AppColors.orangeBg,
              fg: AppColors.orangeFg,
              height: 22,
            )
          else
            const SizedBox.shrink(),
        ];
      },
    );
  }
}

// ── Shared Widgets ─────────────────────────────────────────────────────────

class _EmptySection extends StatelessWidget {
  const _EmptySection({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onAction,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 22),
      child: Column(
        children: [
          EmptyState(icon: icon, title: title, text: subtitle, boxed: false),
          Center(
            child: PrimaryButton(
              actionLabel,
              icon: Icons.add_rounded,
              height: 48,
              expand: false,
              onTap: onAction,
            ),
          ),
        ],
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.controller,
    this.keyboard = TextInputType.text,
    this.inputFormatters,
  });
  final String label;
  final TextEditingController controller;
  final TextInputType keyboard;
  final List<TextInputFormatter>? inputFormatters;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(label),
        TextField(
          controller: controller,
          keyboardType: keyboard,
          inputFormatters: inputFormatters,
          style: AppText.body(14.5, w: FontWeight.w600),
        ),
      ],
    );
  }
}

class _DropdownField<T> extends StatelessWidget {
  const _DropdownField({
    required this.value,
    required this.items,
    required this.label,
    required this.onChanged,
  });
  final T value;
  final List<T> items;
  final String Function(T) label;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.field),
        border: Border.all(color: AppColors.border),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          borderRadius: BorderRadius.circular(16),
          icon: const Icon(
            Icons.keyboard_arrow_down_rounded,
            color: AppColors.textMuted,
          ),
          style: AppText.body(14.5, w: FontWeight.w600),
          items: items
              .map((e) => DropdownMenuItem<T>(value: e, child: Text(label(e))))
              .toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }
}

// ─── Boutique Products in Stock View ─────────────────────────────────────────
