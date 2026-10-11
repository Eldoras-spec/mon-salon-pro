import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/inventory_model.dart';
import '../models/product_model.dart';
import '../providers/owner_providers.dart';
import '../services/app_localizations.dart';
import '../services/database_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import 'main_app_scaffold.dart';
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
Future<void> _showFormSheet(BuildContext context,
    {required String title, required Widget child}) {
  if (isTablet(context)) {
    return showAdaptiveSheet<void>(context, title: title, builder: (_) => child);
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
            Row(children: [
              Expanded(child: Text(title, style: AppText.title(23))),
              RoundIconButton(
                icon: Icons.close_rounded,
                bg: AppColors.beige,
                size: 40,
                onTap: () => Navigator.pop(ctx),
              ),
            ]),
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
            borderRadius: BorderRadius.circular(27)),
        child: const SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
                color: Colors.white, strokeWidth: 2)),
      );
}

class OwnerInventoryScreen extends ConsumerWidget {
  const OwnerInventoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final salonAsync = ref.watch(ownerSalonProvider);
    final inventoryAsync = ref.watch(ownerInventoryProvider);
    final tablet = isTablet(context);
    final hp = tablet ? 28.0 : 20.0;
    // Embedded in the tablet sidebar shell → no back button. Pushed as a
    // route (phone "+" sheet, dashboard tasks, notifications) → back.
    final inShell =
        context.findAncestorWidgetOfExactType<MainAppScaffold>() != null;

    void openAdd() {
      final salonId = salonAsync.value?.id;
      if (salonId != null) {
        _showAddItemSheet(context, salonId, salonAsync.value?.currency ?? 'MAD');
      }
    }

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(hp, tablet ? 24 : 12, hp, 32),
          child: MaxWidth(
            width: 1100,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ScreenTitle(
                  l?.tr('inventory_title') ?? 'Stock & Produits',
                  onBack: inShell ? null : () => Navigator.maybePop(context),
                  actions: [
                    Tooltip(
                      message: l?.tr('inventory_add_product') ??
                          'Ajouter un produit',
                      child: RoundIconButton(
                        icon: Icons.add_rounded,
                        bg: AppColors.green,
                        fg: Colors.white,
                        onTap: openAdd,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                inventoryAsync.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.symmetric(vertical: 60),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (e, _) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 60),
                    child: Center(
                        child: Text(
                            '${l?.tr('common_error_short') ?? 'Erreur'}: $e',
                            style: AppText.muted(14))),
                  ),
                  data: (items) {
                    final lowCount = items.where((i) => i.isLow).length;

                    final inventorySection = items.isEmpty
                        ? _EmptySection(
                            icon: Icons.inventory_2_outlined,
                            title: l?.tr('inventory_empty_title') ?? 'Aucun produit ajouté',
                            subtitle: l?.tr('inventory_empty_subtitle') ??
                                'Gérez vos produits et consommables en ajoutant des articles à votre inventaire.',
                            actionLabel: l?.tr('inventory_add_product') ?? 'Ajouter un produit',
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
                              DividedList(
                                children: [
                                  for (final item in items)
                                    _InventoryTile(
                                      item: item,
                                      onEdit: () =>
                                          _showEditQuantitySheet(context, item),
                                      onDelete: () =>
                                          _confirmDelete(context, item.id),
                                    ),
                                ],
                              ),
                            ],
                          );

                    // Two columns on tablet when the shop has products.
                    final hasProducts =
                        ref.watch(ownerProductsProvider).value?.isNotEmpty ??
                            false;

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Summary cards
                        Row(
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
                                valueColor:
                                    lowCount > 0 ? AppColors.orangeFg : null,
                                label: l?.tr('inventory_low_stock_tab') ?? 'Stock faible',
                                value: '$lowCount',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 22),
                        if (tablet && hasProducts)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: inventorySection),
                              const SizedBox(width: 20),
                              Expanded(child: _BoutiqueStockSection()),
                            ],
                          )
                        else ...[
                          inventorySection,
                          const SizedBox(height: 24),
                          // Boutique products section
                          _BoutiqueStockSection(),
                        ],
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showAddItemSheet(BuildContext context, String salonId, String currency) {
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
      text: l?.tr('inventory_delete_message') ?? 'Cette action est irréversible.',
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
      await _db.addInventoryItem(InventoryModel(
        id: '',
        salonId: widget.salonId,
        name: name,
        category: _category,
        quantity: qty,
        minQuantity: min,
        unit: _unit,
        price: price,
        createdAt: DateTime.now(),
      ));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      debugPrint('❌ addInventoryItem error: $e');
      if (mounted) {
        final l = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${l?.tr('common_error_short') ?? 'Erreur'}: $e'), backgroundColor: AppColors.redFg),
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
        _Field(label: l?.tr('inventory_product_name') ?? 'Nom du produit', controller: _nameCtrl),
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
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly])),
            const SizedBox(width: 12),
            Expanded(
                child: _Field(
                    label: l?.tr('inventory_alert_threshold') ?? 'Alerte stock (min)',
                    controller: _minCtrl,
                    keyboard: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly])),
          ],
        ),
        const SizedBox(height: 14),
        _Field(
            label: l?.tr('inventory_unit_price') ?? 'Prix unitaire (${CurrencyHelper.symbol(widget.currency)}, optionnel)',
            controller: _priceCtrl,
            keyboard:
                const TextInputType.numberWithOptions(decimal: true)),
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
    _qtyCtrl =
        TextEditingController(text: widget.item.quantity.toString());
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
            IconTile(Icons.inventory_2_outlined,
                bg: widget.item.isLow ? AppColors.orangeBg : AppColors.greenSoft,
                fg: widget.item.isLow ? AppColors.orangeFg : AppColors.green),
            const SizedBox(width: 12),
            Expanded(
              child: Text(widget.item.name,
                  style: AppText.body(15, w: FontWeight.w700)),
            ),
          ],
        ),
        const SizedBox(height: 18),
        _Field(
          label: '${l?.tr('inventory_new_quantity') ?? 'Nouvelle quantité'} (${_unitLabel(l, widget.item.unit)})',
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
                    Text(item.name,
                        style: AppText.body(14.5, w: FontWeight.w700)),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('${item.quantity} ${_unitLabel(l, item.unit)}',
                            style: AppText.body(12.5,
                                w: isLow ? FontWeight.w700 : FontWeight.w500,
                                c: isLow
                                    ? AppColors.orangeFg
                                    : AppColors.textMuted)),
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
                icon: const Icon(Icons.edit_outlined,
                    size: 19, color: AppColors.textMuted),
                onPressed: onEdit,
              ),
              IconButton(
                tooltip: l?.tr('common_delete') ?? 'Supprimer',
                icon: const Icon(Icons.delete_outline,
                    size: 19, color: AppColors.redFg),
                onPressed: onDelete,
              ),
            ],
          ),
        ),
      ),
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
          icon: const Icon(Icons.keyboard_arrow_down_rounded,
              color: AppColors.textMuted),
          style: AppText.body(14.5, w: FontWeight.w600),
          items: items
              .map((e) => DropdownMenuItem<T>(
                    value: e,
                    child: Text(label(e)),
                  ))
              .toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }
}

// ─── Boutique Products in Stock View ─────────────────────────────────────────

class _BoutiqueStockSection extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final productsAsync = ref.watch(ownerProductsProvider);

    return productsAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (products) {
        if (products.isEmpty) return const SizedBox.shrink();

        final lowStock = products.where((p) => p.isLowStock).toList();
        final currency = ref.watch(ownerSalonProvider).value?.currency ?? 'MAD';

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionLabel(
              l?.tr('inventory_boutique_products') ?? 'Produits Boutique',
              count: products.length,
              trailing: LinkText(
                l?.tr('inventory_see_all') ?? 'Voir tout',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const OwnerBoutiqueScreen()),
                ),
              ),
            ),
            const SizedBox(height: 8),
            if (lowStock.isNotEmpty) ...[
              InfoBox(
                icon: Icons.warning_amber_rounded,
                bg: AppColors.orangeBg,
                fg: AppColors.orangeFg,
                text: (l?.tr('inventory_boutique_low_stock_count') ??
                        '{count} produit(s) en stock bas')
                    .replaceAll('{count}', '${lowStock.length}'),
              ),
              const SizedBox(height: 10),
            ],
            DividedList(
              children: [
                for (final p in products.take(5)) _productRow(p, currency),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _productRow(ProductModel p, String currency) {
    final placeholder = Container(
      width: 44,
      height: 44,
      color: AppColors.greenSoft,
      child: const Icon(Icons.image_outlined,
          color: AppColors.greenBar, size: 20),
    );
    final (bg, fg) = p.stock <= 0
        ? (AppColors.redBg, AppColors.redFg)
        : p.isLowStock
            ? (AppColors.orangeBg, AppColors.orangeFg)
            : (AppColors.greenLight, AppColors.greenOk);
    return ListRow(
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: p.images.isNotEmpty
            ? Image.network(p.images.first,
                width: 44,
                height: 44,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => placeholder)
            : placeholder,
      ),
      title: p.name,
      subtitle: CurrencyHelper.format(p.price, currency),
      trailing: Pill('${p.stock}', bg: bg, fg: fg),
    );
  }
}
