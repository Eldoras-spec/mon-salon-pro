import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:firebase_storage/firebase_storage.dart';

import '../models/product_model.dart';
import '../models/order_model.dart';
import '../providers/owner_providers.dart';
import '../services/app_localizations.dart';
import '../services/database_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../utils/currency_helper.dart';
import '../utils/number_format.dart';
import '../utils/media_compressor.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import 'main_app_scaffold.dart';
import 'owner_inventory_screen.dart' show OwnerInventoryTab;

final _db = DatabaseService();

/// Horizontal page gutter (phone / tablet).
double _gutter(BuildContext context) => isTablet(context) ? 28 : 20;

/// Display label for a stored product category. The Firestore value stays
/// the French key ('Cheveux', ...) — only the label is localized.
String _productCategoryLabel(AppLocalizations? l, String cat) {
  const keys = {
    'Cheveux': 'boutique_category_hair',
    'Visage': 'boutique_category_face',
    'Corps': 'boutique_category_body',
    'Ongles': 'boutique_category_nails',
    'Accessoires': 'boutique_category_accessories',
    'Autre': 'boutique_category_other',
  };
  final k = keys[cat];
  return k == null ? cat : (l?.tr(k) ?? cat);
}

/// Opens the product form: bottom sheet on phone, centered dialog
/// (max 600 px) on tablet.
void _openProductForm(
  BuildContext context, {
  required String salonId,
  String currency = 'MAD',
  ProductModel? product,
}) {
  final form = _ProductFormSheet(
    salonId: salonId,
    currency: currency,
    product: product,
  );
  if (isTablet(context)) {
    showDialog(
      context: context,
      builder: (_) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: isWideLayout(context) ? 720 : 600,
          ),
          child: form,
        ),
      ),
    );
    return;
  }
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => form,
  );
}

/// Full-width button showing a spinner while an async action runs.
class _BusyButton extends StatelessWidget {
  const _BusyButton({this.color = AppColors.green, this.height = 54});
  final Color color;
  final double height;
  @override
  Widget build(BuildContext context) => Container(
    height: height,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: color.withValues(alpha: .7),
      borderRadius: BorderRadius.circular(height / 2),
    ),
    child: const SizedBox(
      width: 22,
      height: 22,
      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
    ),
  );
}

class OwnerBoutiqueScreen extends ConsumerStatefulWidget {
  /// Merged "Stock & Produits" screen: shop products for sale, salon
  /// consumables and shop orders. [initialTab] lets shortcuts (dashboard
  /// tasks, notifications) land on the right tab.
  static const int tabSales = 0;
  static const int tabSupplies = 1;
  static const int tabOrders = 2;

  final int initialTab;
  const OwnerBoutiqueScreen({super.key, this.initialTab = 0});

  @override
  ConsumerState<OwnerBoutiqueScreen> createState() =>
      _OwnerBoutiqueScreenState();
}

class _OwnerBoutiqueScreenState extends ConsumerState<OwnerBoutiqueScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tablet = isTablet(context);
    final hp = _gutter(context);
    // Embedded in the tablet sidebar shell → no back button. Pushed as a
    // route (phone "+" sheet, dashboard shortcuts, notifications) → back.
    final inShell =
        context.findAncestorWidgetOfExactType<MainAppScaffold>() != null;
    if (isWideLayout(context)) return _buildWide(l, inShell);
    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(hp, tablet ? 24 : 12, hp, 0),
              child: MaxWidth(
                width: 1100,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AnimatedBuilder(
                      animation: _tabController,
                      builder: (_, _) {
                        final tab = _tabController.index;
                        return ScreenTitle(
                          l?.tr('inventory_title') ?? 'Stock & Produits',
                          onBack: inShell
                              ? null
                              : () => Navigator.maybePop(context),
                          actions: [
                            // "+" adds to the visible tab; orders are
                            // created by clients, not from here.
                            if (tab != OwnerBoutiqueScreen.tabOrders)
                              Tooltip(
                                message: tab == OwnerBoutiqueScreen.tabSupplies
                                    ? (l?.tr('inventory_add_product') ??
                                          'Ajouter un produit')
                                    : (l?.tr('boutique_new_product') ??
                                          'Nouveau produit'),
                                child: RoundIconButton(
                                  icon: Icons.add_rounded,
                                  bg: AppColors.green,
                                  fg: Colors.white,
                                  onTap: () =>
                                      tab == OwnerBoutiqueScreen.tabSupplies
                                      ? OwnerInventoryTab.openAdd(context, ref)
                                      : _showProductForm(context),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 14),
                    MaxWidth(
                      width: 520,
                      child: AnimatedBuilder(
                        animation: _tabController,
                        builder: (_, _) => Segmented(
                          items: [
                            l?.tr('products_tab_sales') ?? 'Vente',
                            l?.tr('products_tab_supplies') ?? 'Consommables',
                            l?.tr('boutique_orders_tab') ?? 'Commandes',
                          ],
                          selected: _tabController.index,
                          onSelect: (i) => _tabController.animateTo(i),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: const [
                  _ProductsTab(),
                  OwnerInventoryTab(),
                  _OrdersTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Large-screen (web dashboard) layout: 1280 px page, no swipe between
  /// tabs (mouse), consumables and orders as tables.
  Widget _buildWide(AppLocalizations? l, bool inShell) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        child: AnimatedBuilder(
          animation: _tabController,
          builder: (context, _) {
            final tab = _tabController.index;
            return DeskPage(
              scroll: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DeskHeader(
                    l?.tr('inventory_title') ?? 'Stock & Produits',
                    onBack: inShell ? null : () => Navigator.maybePop(context),
                    actions: [
                      // "+" adds to the visible tab; orders are created by
                      // clients, not from here.
                      if (tab != OwnerBoutiqueScreen.tabOrders)
                        Tooltip(
                          message: tab == OwnerBoutiqueScreen.tabSupplies
                              ? (l?.tr('inventory_add_product') ??
                                    'Ajouter un produit')
                              : (l?.tr('boutique_new_product') ??
                                    'Nouveau produit'),
                          child: RoundIconButton(
                            icon: Icons.add_rounded,
                            bg: AppColors.green,
                            fg: Colors.white,
                            onTap: () => tab == OwnerBoutiqueScreen.tabSupplies
                                ? OwnerInventoryTab.openAdd(context, ref)
                                : _showProductForm(context),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: Segmented(
                        items: [
                          l?.tr('products_tab_sales') ?? 'Vente',
                          l?.tr('products_tab_supplies') ?? 'Consommables',
                          l?.tr('boutique_orders_tab') ?? 'Commandes',
                        ],
                        selected: tab,
                        onSelect: (i) => _tabController.index = i,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Expanded(
                    child: switch (tab) {
                      OwnerBoutiqueScreen.tabSupplies =>
                        const OwnerInventoryTab(),
                      OwnerBoutiqueScreen.tabOrders => const _OrdersTab(),
                      _ => const _ProductsTab(),
                    },
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  void _showProductForm(BuildContext context, {ProductModel? product}) {
    final salon = ref.read(ownerSalonProvider).valueOrNull;
    if (salon == null) return;
    _openProductForm(
      context,
      salonId: salon.id,
      currency: salon.currency,
      product: product,
    );
  }
}

// ─── Products Tab ────────────────────────────────────────────────────────────

class _ProductsTab extends ConsumerWidget {
  const _ProductsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final productsAsync = ref.watch(ownerProductsProvider);
    // Large screen: the DeskPage frame of the parent screen already pads.
    final wide = isWideLayout(context);
    final hp = wide ? 0.0 : _gutter(context);

    final l = AppLocalizations.of(context);
    return productsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(
        child: Text(
          '${l?.tr('common_error_short') ?? 'Erreur'}: $e',
          style: AppText.muted(14),
        ),
      ),
      data: (products) {
        if (products.isEmpty) {
          return ListView(
            padding: EdgeInsets.fromLTRB(hp, 12, hp, 32),
            children: [
              MaxWidth(
                width: 560,
                child: EmptyState(
                  icon: Icons.storefront_outlined,
                  title: l?.tr('boutique_no_products') ?? 'Aucun produit',
                  text:
                      l?.tr('boutique_no_products_hint') ??
                      'Ajoutez des produits pour créer votre boutique',
                ),
              ),
            ],
          );
        }

        // Group by category
        final categories = <String>{};
        for (final p in products) {
          categories.add(p.category);
        }
        final lowCount = products.where((p) => p.isLowStock).length;

        final stats = IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: StatTile(
                            icon: Icons.inventory_2_outlined,
                            value: '${products.length}',
                            label: l?.tr('boutique_products_tab') ?? 'Produits',
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: StatTile(
                            icon: Icons.warning_amber_rounded,
                            iconBg: AppColors.orangeBg,
                            iconFg: AppColors.orangeFg,
                            value: '$lowCount',
                            valueColor: lowCount > 0
                                ? AppColors.orangeFg
                                : null,
                            label: l?.tr('boutique_low_stock') ?? 'Stock bas',
                          ),
                        ),
                      ],
                    ),
                  );

        return ListView(
          padding: EdgeInsets.fromLTRB(hp, wide ? 0 : 8, hp, 32),
          children: [
            MaxWidth(
              width: wide ? 1280 : 1100,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Stats
                  if (wide)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 620),
                        child: stats,
                      ),
                    )
                  else
                    stats,
                  const SizedBox(height: 18),
                  for (final cat in categories) ...[
                    SectionLabel(
                      _productCategoryLabel(l, cat),
                      count: products.where((p) => p.category == cat).length,
                    ),
                    const SizedBox(height: 8),
                    _ProductGrid(
                      products: products
                          .where((p) => p.category == cat)
                          .toList(),
                      wide: wide,
                    ),
                    const SizedBox(height: 18),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 2 columns on phone, 3–4 on tablet (based on the available width).
class _ProductGrid extends StatelessWidget {
  const _ProductGrid({required this.products, this.wide = false});
  final List<ProductModel> products;

  /// Large screen: 5–6 columns.
  final bool wide;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        final cols = wide
            ? (w >= 1080 ? 6 : 5)
            : (w >= 900 ? 4 : (w >= 560 ? 3 : 2));
        const gap = 12.0;
        final rows = <Widget>[];
        for (var i = 0; i < products.length; i += cols) {
          rows.add(
            Padding(
              padding: const EdgeInsets.only(bottom: gap),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var j = 0; j < cols; j++) ...[
                    if (j > 0) const SizedBox(width: gap),
                    Expanded(
                      child: i + j < products.length
                          ? _ProductCard(product: products[i + j])
                          : const SizedBox(),
                    ),
                  ],
                ],
              ),
            ),
          );
        }
        return Column(children: rows);
      },
    );
  }
}

class _ProductCard extends ConsumerWidget {
  final ProductModel product;
  const _ProductCard({required this.product});

  Widget _placeholder() => Container(
    color: AppColors.greenSoft,
    child: const Center(
      child: Icon(Icons.image_outlined, color: AppColors.greenBar, size: 28),
    ),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final currency = ref.read(ownerSalonProvider).valueOrNull?.currency ?? 'MAD';
    final out = product.stock <= 0;
    final (stockBg, stockFg) = out
        ? (AppColors.redBg, AppColors.redFg)
        : product.isLowStock
        ? (AppColors.orangeBg, AppColors.orangeFg)
        : (AppColors.greenLight, AppColors.greenOk);
    return Opacity(
      opacity: product.isActive ? 1 : .72,
      child: AppCard(
        padding: const EdgeInsets.all(10),
        onTap: () => _handleAction(context, ref, 'edit'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: product.images.isNotEmpty
                        ? Image.network(
                            product.images.first,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => _placeholder(),
                          )
                        : _placeholder(),
                  ),
                  if (!product.isActive)
                    Positioned(
                      left: 6,
                      top: 6,
                      child: Pill(
                        l?.tr('boutique_inactive') ?? 'Inactif',
                        bg: Colors.white,
                        fg: AppColors.textMuted,
                      ),
                    ),
                  Positioned(
                    right: 4,
                    top: 4,
                    child: PopupMenuButton<String>(
                      // Stops the card tap from racing the menu open.
                      onOpened: () {},
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      onSelected: (val) => _handleAction(context, ref, val),
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: 'edit',
                          child: Row(
                            children: [
                              const Icon(
                                Icons.edit_outlined,
                                size: 18,
                                color: AppColors.greenDeep,
                              ),
                              const SizedBox(width: 10),
                              Text(
                                l?.tr('boutique_edit') ?? 'Modifier',
                                style: AppText.body(14),
                              ),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'toggle',
                          child: Row(
                            children: [
                              Icon(
                                product.isActive
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                                size: 18,
                                color: AppColors.greenDeep,
                              ),
                              const SizedBox(width: 10),
                              Text(
                                product.isActive
                                    ? (l?.tr('boutique_deactivate') ??
                                          'Désactiver')
                                    : (l?.tr('boutique_activate') ?? 'Activer'),
                                style: AppText.body(14),
                              ),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          child: Row(
                            children: [
                              const Icon(
                                Icons.delete_outline,
                                size: 18,
                                color: AppColors.redFg,
                              ),
                              const SizedBox(width: 10),
                              Text(
                                l?.tr('boutique_delete') ?? 'Supprimer',
                                style: AppText.body(14, c: AppColors.redFg),
                              ),
                            ],
                          ),
                        ),
                      ],
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: .92),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.more_horiz,
                          size: 16,
                          color: AppColors.greenDeep,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 36,
              child: Text(
                product.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppText.body(13.5, w: FontWeight.w700, h: 1.25),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    CurrencyHelper.format(product.price, currency),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body(14, w: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 4),
                Pill(
                  (l?.tr('boutique_stock') ?? 'Stock: {count}').replaceAll(
                    '{count}',
                    '${product.stock}',
                  ),
                  bg: stockBg,
                  fg: stockFg,
                  height: 22,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _handleAction(BuildContext context, WidgetRef ref, String action) {
    switch (action) {
      case 'edit':
        _openProductForm(
          context,
          salonId: product.salonId,
          currency: ref.read(ownerSalonProvider).valueOrNull?.currency ?? 'MAD',
          product: product,
        );
        break;
      case 'toggle':
        _db.updateProduct(product.id, {'isActive': !product.isActive});
        break;
      case 'delete':
        _confirmDeleteProduct(context);
        break;
    }
  }

  Future<void> _confirmDeleteProduct(BuildContext context) async {
    final l = AppLocalizations.of(context);
    final ok = await showConfirm(
      context,
      icon: Icons.delete_outline,
      title: l?.tr('boutique_delete_title') ?? 'Supprimer ce produit ?',
      text:
          (l?.tr('boutique_delete_message') ??
                  '{name} sera supprimé définitivement.')
              .replaceAll('{name}', product.name),
      confirm: l?.tr('common_delete') ?? 'Supprimer',
      cancel: l?.tr('common_cancel') ?? 'Annuler',
    );
    if (!ok) return;
    // Delete product images from Storage
    for (final url in product.images) {
      try {
        FirebaseStorage.instance.refFromURL(url).delete();
      } catch (_) {}
    }
    _db.deleteProduct(product.id);
  }
}

// ─── Product Form Sheet ──────────────────────────────────────────────────────

class _ProductFormSheet extends StatefulWidget {
  final String salonId;
  final String currency;
  final ProductModel? product;
  const _ProductFormSheet({
    required this.salonId,
    this.currency = 'MAD',
    this.product,
  });

  @override
  State<_ProductFormSheet> createState() => _ProductFormSheetState();
}

class _ProductFormSheetState extends State<_ProductFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _nameCtrl;
  late TextEditingController _descCtrl;
  late TextEditingController _priceCtrl;
  late TextEditingController _stockCtrl;
  late TextEditingController _thresholdCtrl;
  late TextEditingController _categoryCtrl;
  late TextEditingController _citiesCtrl;
  late TextEditingController _feeCtrl;
  late TextEditingController _daysCtrl;
  String _deliveryType = 'pickup';
  // 'card' | 'cod' | 'both'. Only surfaced in UI when delivery enabled AND
  // salon has Stripe Connect chargesEnabled. Persisted regardless.
  String _paymentOptions = 'both';
  bool _isActive = true;
  List<String> _imageUrls = [];
  final List<XFile> _newImages = [];
  bool _saving = false;

  final _categories = [
    'Cheveux',
    'Visage',
    'Corps',
    'Ongles',
    'Accessoires',
    'Autre',
  ];

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    _nameCtrl = TextEditingController(text: p?.name ?? '');
    _descCtrl = TextEditingController(text: p?.description ?? '');
    _priceCtrl = TextEditingController(
      text: p != null ? formatDecimal(p.price) : '',
    );
    _stockCtrl = TextEditingController(text: p != null ? '${p.stock}' : '');
    _thresholdCtrl = TextEditingController(
      text: p != null ? '${p.lowStockThreshold}' : '5',
    );
    _categoryCtrl = TextEditingController(
      text: p?.category ?? _categories.first,
    );
    _deliveryType = p?.deliveryType ?? 'pickup';
    _paymentOptions = p?.paymentOptions ?? 'both';
    _citiesCtrl = TextEditingController(
      text: p?.deliveryCities.join(', ') ?? '',
    );
    _feeCtrl = TextEditingController(
      text: p != null && p.deliveryFee > 0 ? formatDecimal(p.deliveryFee) : '',
    );
    _daysCtrl = TextEditingController(
      text: p != null && p.deliveryDays > 0 ? '${p.deliveryDays}' : '',
    );
    _isActive = p?.isActive ?? true;
    _imageUrls = List.from(p?.images ?? []);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _priceCtrl.dispose();
    _stockCtrl.dispose();
    _thresholdCtrl.dispose();
    _categoryCtrl.dispose();
    _citiesCtrl.dispose();
    _feeCtrl.dispose();
    _daysCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    if (_imageUrls.length + _newImages.length >= 3) {
      final l = AppLocalizations.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l?.tr('boutique_photos_max') ?? 'Maximum 3 photos'),
        ),
      );
      return;
    }
    final picker = ImagePicker();
    final picked = await picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;

    // Compress
    if (!mounted) return;
    final compressOverlay = MediaCompressor.showCompressionOverlay(
      context,
      isVideo: false,
    );
    final result = await MediaCompressor.compressImage(picked);
    compressOverlay.remove();
    if (!mounted) return;
    if (result == null) {
      await MediaCompressor.showSizeErrorDialog(
        context,
        isVideo: false,
        afterCompression: false,
      );
      return;
    }
    if (result.compressedSize > MediaCompressor.maxImageSizeBytes) {
      await MediaCompressor.showSizeErrorDialog(
        context,
        isVideo: false,
        afterCompression: true,
      );
      return;
    }
    setState(() => _newImages.add(result.file));
  }

  Future<List<String>> _uploadImages() async {
    final urls = <String>[];
    final storage = FirebaseStorage.instance;
    for (final file in _newImages) {
      final ref = storage.ref(
        'products/${widget.salonId}/${DateTime.now().millisecondsSinceEpoch}_${urls.length}.jpg',
      );
      await MediaCompressor.upload(
        ref,
        file,
        SettableMetadata(cacheControl: 'public, max-age=604800'),
      );
      urls.add(await ref.getDownloadURL());
    }
    return urls;
  }

  /// New product → absolute stock. Edit → apply only the owner's delta, so
  /// an order decremented between opening and saving the form isn't
  /// overwritten by the stale value shown in the field.
  Object _stockWrite() {
    final typed = int.tryParse(_stockCtrl.text.trim()) ?? 0;
    final p = widget.product;
    if (p == null) return typed;
    return FieldValue.increment(typed - p.stock);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    try {
      final uploadedUrls = await _uploadImages();
      final allImages = [..._imageUrls, ...uploadedUrls];

      final data = {
        'salonId': widget.salonId,
        'name': _nameCtrl.text.trim(),
        'description': _descCtrl.text.trim(),
        'price': parseDecimal(_priceCtrl.text) ?? 0.0,
        'images': allImages,
        'category': _categoryCtrl.text.trim(),
        'stock': _stockWrite(),
        'lowStockThreshold': int.tryParse(_thresholdCtrl.text.trim()) ?? 5,
        'deliveryType': _deliveryType,
        'deliveryCities': _deliveryType == 'cities'
            ? _citiesCtrl.text
                  .trim()
                  .split(',')
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .toList()
            : <String>[],
        'deliveryFee': _feeCtrl.text.trim().isEmpty
            ? 0.0
            : (parseDecimal(_feeCtrl.text) ?? 0.0),
        'deliveryDays': _daysCtrl.text.trim().isEmpty
            ? 0
            : (int.tryParse(_daysCtrl.text.trim()) ?? 0),
        // 'pickup' implies COD at the salon — payment options are irrelevant.
        // For delivery products we persist the salon's chosen options.
        'paymentOptions': _deliveryType == 'pickup' ? 'cod' : _paymentOptions,
        'isActive': _isActive,
      };

      if (widget.product != null) {
        await _db.updateProduct(widget.product!.id, data);
      } else {
        data['createdAt'] = DateTime.now();
        await _db.addProduct(
          ProductModel(
            id: '',
            salonId: widget.salonId,
            name: data['name'] as String,
            description: data['description'] as String,
            price: data['price'] as double,
            images: allImages,
            category: data['category'] as String,
            stock: data['stock'] as int,
            lowStockThreshold: data['lowStockThreshold'] as int,
            deliveryType: data['deliveryType'] as String,
            deliveryCities: List<String>.from(data['deliveryCities'] as List),
            deliveryFee: data['deliveryFee'] as double,
            deliveryDays: data['deliveryDays'] as int,
            paymentOptions: data['paymentOptions'] as String,
            isActive: _isActive,
            createdAt: DateTime.now(),
          ),
        );
      }

      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        final l = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${l?.tr('common_error_short') ?? 'Erreur'}: $e'),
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
    final isEdit = widget.product != null;
    final tablet = isTablet(context);
    // On tablet the form lives in a centered Dialog, which already lifts
    // itself above the keyboard.
    final viewInsets = tablet ? 0.0 : MediaQuery.of(context).viewInsets.bottom;
    final screenHeight = MediaQuery.of(context).size.height;
    final sheetHeight = tablet
        ? math.min(780.0, screenHeight * 0.88)
        : screenHeight * 0.92;
    final symbol = CurrencyHelper.symbol(widget.currency);

    final content = Column(
      children: [
        if (!tablet)
          // Handle
          Container(
            margin: const EdgeInsets.only(top: 12),
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: const Color(0xFFDDD6CA),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        // Header
        Padding(
          padding: EdgeInsets.fromLTRB(22, tablet ? 22 : 14, 22, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  isEdit
                      ? (l?.tr('boutique_edit_product') ??
                            'Modifier le produit')
                      : (l?.tr('boutique_new_product') ?? 'Nouveau produit'),
                  style: AppText.title(23),
                ),
              ),
              RoundIconButton(
                icon: Icons.close_rounded,
                bg: AppColors.beige,
                size: 40,
                onTap: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
        // Form
        Expanded(
          child: Form(
            key: _formKey,
            child: _twoColumnList(
              left: [
                // Images
                FieldLabel(l?.tr('boutique_photos') ?? 'Photos (max 3)'),
                SizedBox(
                  height: 88,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      // Existing images
                      ..._imageUrls.map(
                        (url) => _ImageTile(
                          imageUrl: url,
                          onRemove: () =>
                              setState(() => _imageUrls.remove(url)),
                        ),
                      ),
                      // New images
                      ..._newImages.map(
                        (file) => _ImageTile(
                          file: file,
                          onRemove: () =>
                              setState(() => _newImages.remove(file)),
                        ),
                      ),
                      // Add button
                      if (_imageUrls.length + _newImages.length < 3)
                        Padding(
                          padding: const EdgeInsets.only(right: 10, top: 4),
                          child: Material(
                            color: AppColors.cream,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                              side: const BorderSide(
                                color: AppColors.border,
                                width: 1.5,
                              ),
                            ),
                            child: InkWell(
                              customBorder: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                              onTap: _pickImage,
                              child: const SizedBox(
                                width: 80,
                                height: 80,
                                child: Icon(
                                  Icons.add_photo_alternate_outlined,
                                  color: AppColors.green,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),

                _buildField(
                  l?.tr('boutique_product_name') ?? 'Nom du produit',
                  _nameCtrl,
                  required: true,
                ),
                _buildField(
                  l?.tr('boutique_description') ?? 'Description',
                  _descCtrl,
                  maxLines: 2,
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _buildField(
                        '${l?.tr('boutique_price') ?? 'Prix'} ($symbol)',
                        _priceCtrl,
                        required: true,
                        keyboard: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _buildField(
                        l?.tr('boutique_delivery_days') ??
                            'Délai de livraison (jours)',
                        _daysCtrl,
                        keyboard: TextInputType.number,
                      ),
                    ),
                  ],
                ),

                // Category dropdown
                FieldLabel(l?.tr('inventory_category') ?? 'Catégorie'),
                DropdownButtonFormField<String>(
                  value: _categoryCtrl.text.trim().isEmpty
                      ? _categories.first
                      : _categoryCtrl.text,
                  style: AppText.body(14.5, w: FontWeight.w600),
                  borderRadius: BorderRadius.circular(16),
                  // A custom category (imported / renamed) stays selectable.
                  items: [
                    ..._categories,
                    if (_categoryCtrl.text.trim().isNotEmpty && !_categories.contains(_categoryCtrl.text)) _categoryCtrl.text,
                  ]
                      .map(
                        (c) => DropdownMenuItem(
                          value: c,
                          child: Text(_productCategoryLabel(l, c)),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => _categoryCtrl.text = v ?? '',
                ),
                const SizedBox(height: 16),

                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _buildField(
                        l?.tr('boutique_stock_label') ?? 'Stock',
                        _stockCtrl,
                        required: true,
                        keyboard: TextInputType.number,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _buildField(
                        l?.tr('boutique_alert_threshold') ?? 'Seuil alerte',
                        _thresholdCtrl,
                        keyboard: TextInputType.number,
                      ),
                    ),
                  ],
                ),
              ],
              right: [
                const SizedBox(height: 4),
                SectionLabel(l?.tr('boutique_delivery') ?? 'Livraison'),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  value: _deliveryType,
                  style: AppText.body(14.5, w: FontWeight.w600),
                  borderRadius: BorderRadius.circular(16),
                  isExpanded: true,
                  decoration: InputDecoration(
                    hintText:
                        l?.tr('boutique_delivery_mode_hint') ??
                        'Mode de livraison',
                    prefixIcon: const Icon(
                      Icons.local_shipping_outlined,
                      size: 18,
                      color: AppColors.green,
                    ),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'pickup',
                      child: Text(
                        l?.tr('boutique_delivery_pickup') ??
                            'Retrait en magasin uniquement',
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'national',
                      child: Text(
                        l?.tr('boutique_delivery_national') ??
                            'Livraison dans tout le pays',
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'cities',
                      child: Text(
                        l?.tr('boutique_delivery_cities') ??
                            'Livraison par ville',
                      ),
                    ),
                  ],
                  onChanged: (v) =>
                      setState(() => _deliveryType = v ?? 'pickup'),
                ),
                const SizedBox(height: 16),
                if (_deliveryType == 'cities')
                  _buildField(
                    l?.tr('boutique_delivery_cities_label') ??
                        'Villes de livraison',
                    _citiesCtrl,
                    hint:
                        l?.tr('boutique_delivery_cities_hint') ??
                        'ex : Casablanca, Rabat, Marrakech…',
                  ),
                if (_deliveryType != 'pickup')
                  _buildField(
                    (l?.tr('boutique_delivery_fee_label') ??
                            'Frais de livraison ({currency})')
                        .replaceAll('{currency}', symbol),
                    _feeCtrl,
                    keyboard: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    hint: l?.tr('boutique_delivery_fee_hint') ?? '0 = gratuit',
                  ),

                // Payment method picker — only when delivery active AND
                // the salon can actually accept card payments. For pickup
                // products we always implicitly charge cash at the salon.
                if (_deliveryType != 'pickup')
                  StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                    stream: FirebaseFirestore.instance
                        .collection('salons')
                        .doc(widget.salonId)
                        .snapshots(),
                    builder: (context, snap) {
                      final data = snap.data?.data() ?? {};
                      final raw = data['stripeConnect'];
                      final connect = raw is Map
                          ? Map<String, dynamic>.from(raw)
                          : <String, dynamic>{};
                      final chargesEnabled = connect['chargesEnabled'] == true;
                      if (!chargesEnabled) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FieldLabel(
                              l?.tr('boutique_payment_label') ??
                                  'Mode de paiement accepté',
                            ),
                            DropdownButtonFormField<String>(
                              value: _paymentOptions == 'cod'
                                  ? 'cod'
                                  : (_paymentOptions == 'card'
                                        ? 'card'
                                        : 'both'),
                              style: AppText.body(14.5, w: FontWeight.w600),
                              borderRadius: BorderRadius.circular(16),
                              isExpanded: true,
                              decoration: const InputDecoration(
                                prefixIcon: Icon(
                                  Icons.credit_card_outlined,
                                  size: 18,
                                  color: AppColors.green,
                                ),
                              ),
                              items: [
                                DropdownMenuItem(
                                  value: 'both',
                                  child: Text(
                                    l?.tr('boutique_payment_both') ??
                                        'Carte ou à la livraison',
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'card',
                                  child: Text(
                                    l?.tr('boutique_payment_card') ??
                                        'Carte bancaire uniquement',
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'cod',
                                  child: Text(
                                    l?.tr('boutique_payment_cod') ??
                                        'Paiement à la livraison uniquement',
                                  ),
                                ),
                              ],
                              onChanged: (v) =>
                                  setState(() => _paymentOptions = v ?? 'both'),
                            ),
                          ],
                        ),
                      );
                    },
                  ),

                // Active toggle
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.cream,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l?.tr('boutique_active_product') ??
                                  'Produit actif',
                              style: AppText.body(14.5, w: FontWeight.w700),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              l?.tr('boutique_visible_to_clients') ??
                                  'Visible par les clients',
                              style: AppText.muted(12.5),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      AppToggle(
                        value: _isActive,
                        onChanged: (v) => setState(() => _isActive = v),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
        // Save button — bottom padding: safe-area when keyboard closed, 12 when open
        Padding(
          padding: EdgeInsets.fromLTRB(
            22,
            8,
            22,
            viewInsets > 0
                ? 12
                : MediaQuery.of(context).padding.bottom + (tablet ? 20 : 12),
          ),
          child: _saving
              ? const _BusyButton()
              : PrimaryButton(
                  isEdit
                      ? (l?.tr('boutique_save') ?? 'Enregistrer')
                      : (l?.tr('boutique_add_product') ?? 'Ajouter le produit'),
                  icon: isEdit ? Icons.check_rounded : Icons.add_rounded,
                  onTap: _save,
                ),
        ),
      ],
    );

    if (tablet) {
      return SizedBox(height: sheetHeight, child: content);
    }

    // Wrap in Padding(viewInsets) so the keyboard pushes the entire sheet
    // up — keeps the save button visible. Earlier we tried shrinking the
    // sheet height (sheetHeight - viewInsets) but that only resized the
    // box without lifting it above the keyboard, so the bottom content
    // still ended up hidden.
    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: sheetHeight,
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.sheet),
          ),
        ),
        child: content,
      ),
    );
  }

  /// Phone / tablet: one scrolling column (product fields then delivery
  /// fields). Large screen (720 px dialog): the two groups side by side.
  Widget _twoColumnList({
    required List<Widget> left,
    required List<Widget> right,
  }) {
    const padding = EdgeInsets.fromLTRB(22, 12, 22, 20);
    if (!isWideLayout(context)) {
      return ListView(padding: padding, children: [...left, ...right]);
    }
    return ListView(
      padding: padding,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: left,
              ),
            ),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: right,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildField(
    String label,
    TextEditingController ctrl, {
    bool required = false,
    TextInputType? keyboard,
    int maxLines = 1,
    String? hint,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FieldLabel(label, required: required),
          TextFormField(
            controller: ctrl,
            keyboardType: keyboard,
            maxLines: maxLines,
            style: AppText.body(14.5, w: FontWeight.w600),
            decoration: InputDecoration(hintText: hint),
            validator: required
                ? (v) => (v == null || v.trim().isEmpty)
                      ? (AppLocalizations.of(context)?.tr('common_required') ??
                            'Requis')
                      : null
                : null,
          ),
        ],
      ),
    );
  }
}

class _ImageTile extends StatelessWidget {
  final String? imageUrl;
  final XFile? file;
  final VoidCallback onRemove;
  const _ImageTile({this.imageUrl, this.file, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 10, top: 4),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              image: DecorationImage(
                image: imageUrl != null
                    ? NetworkImage(imageUrl!) as ImageProvider
                    : MediaCompressor.imageProvider(file!),
                fit: BoxFit.cover,
              ),
            ),
          ),
          Positioned(
            top: -4,
            right: -4,
            child: GestureDetector(
              onTap: onRemove,
              child: Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: AppColors.redFg,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
                child: const Icon(Icons.close, size: 13, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Orders Tab ──────────────────────────────────────────────────────────────

enum _OrdersFilter { twoWeeks, month, threeMonths, all }

DateTime? _filterCutoff(_OrdersFilter f) {
  final now = DateTime.now();
  switch (f) {
    case _OrdersFilter.twoWeeks:
      return now.subtract(const Duration(days: 14));
    case _OrdersFilter.month:
      return now.subtract(const Duration(days: 30));
    case _OrdersFilter.threeMonths:
      return now.subtract(const Duration(days: 90));
    case _OrdersFilter.all:
      return null;
  }
}

class _OrdersTab extends ConsumerStatefulWidget {
  const _OrdersTab();

  @override
  ConsumerState<_OrdersTab> createState() => _OrdersTabState();
}

class _OrdersTabState extends ConsumerState<_OrdersTab> {
  _OrdersFilter _filter = _OrdersFilter.twoWeeks;
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';
  // Large screen: order shown in the side panel.
  String? _selectedId;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Strip every non-digit then drop a single leading 0 so the local
  /// format ("0625111667") matches the stored E.164 form ("+212625111667").
  /// Country codes longer than 1 digit aren't stripped here — the
  /// `endsWith` check below absorbs them by matching the trailing digits.
  String _normalizeDigits(String s) {
    final digits = s.replaceAll(RegExp(r'\D'), '');
    return digits.startsWith('0') ? digits.substring(1) : digits;
  }

  /// Lowercased substring match on client name, phone (digits-only), and
  /// item names. Returns true when the query is empty so the search field
  /// doesn't gate the list when idle.
  bool _matchesSearch(OrderModel o) {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return true;
    if (o.clientName.toLowerCase().contains(q)) return true;
    final qDigits = _normalizeDigits(q);
    if (qDigits.isNotEmpty) {
      final phoneDigits = _normalizeDigits(o.clientPhone);
      if (phoneDigits.endsWith(qDigits) || phoneDigits.contains(qDigits)) {
        return true;
      }
    }
    for (final item in o.items) {
      if (item.name.toLowerCase().contains(q)) return true;
    }
    return false;
  }

  String _filterLabel(AppLocalizations? l, _OrdersFilter f) {
    switch (f) {
      case _OrdersFilter.twoWeeks:
        return l?.tr('boutique_filter_2weeks') ?? '2 dernières semaines';
      case _OrdersFilter.month:
        return l?.tr('boutique_filter_month') ?? 'Ce mois';
      case _OrdersFilter.threeMonths:
        return l?.tr('boutique_filter_3months') ?? '3 derniers mois';
      case _OrdersFilter.all:
        return l?.tr('boutique_filter_all') ?? 'Toutes les commandes';
    }
  }

  /// Large-screen layout: search + period on one line, orders table, the
  /// selected order's detail (same content as the card) in a side panel.
  Widget _buildWide(
    AppLocalizations? l,
    AsyncValue<List<OrderModel>> ordersAsync,
    Widget search,
    Widget filter,
  ) {
    // Pills never overflow a narrow cell: they scale down instead.
    Widget fit(Widget w) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: w,
    );
    final cellText = AppText.body(13, w: FontWeight.w600);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: search),
            const SizedBox(width: 12),
            SizedBox(width: 260, child: filter),
          ],
        ),
        const SizedBox(height: 16),
        Expanded(
          child: ordersAsync.when(
            loading: () => const Center(
              child: CircularProgressIndicator(color: AppColors.green),
            ),
            error: (e, _) => Center(
              child: Text(
                '${l?.tr('common_error_short') ?? 'Erreur'}: $e',
                style: AppText.muted(14),
              ),
            ),
            data: (orders) {
              final filtered = _searchQuery.trim().isEmpty
                  ? orders
                  : orders.where(_matchesSearch).toList();
              final currency =
                  ref.read(ownerSalonProvider).valueOrNull?.currency ?? 'MAD';

              if (filtered.isEmpty) {
                return SingleChildScrollView(
                  child: MaxWidth(
                    width: 560,
                    child: EmptyState(
                      icon: Icons.receipt_long_outlined,
                      title: l?.tr('boutique_no_orders') ?? 'Aucune commande',
                    ),
                  ),
                );
              }

              final selected = filtered
                  .where((o) => o.id == _selectedId)
                  .firstOrNull;
              // Panel open → fewer columns (actions are in the panel).
              final compact = selected != null;

              final dateCol = DeskCol(
                l?.tr('boutique_col_date') ?? 'Date',
                flex: 9,
              );
              final clientCol = DeskCol(
                l?.tr('appt_col_client') ?? 'Client',
                flex: 15,
              );
              final totalCol = DeskCol(
                l?.tr('appointments_total') ?? 'Total',
                flex: 10,
                alignEnd: true,
              );
              final statusCol = DeskCol(
                l?.tr('appt_col_status') ?? 'Statut',
                flex: 12,
              );

              final table = DeskTable<OrderModel>(
                rows: filtered,
                selected: (o) => o.id == _selectedId,
                onTap: (o) => setState(
                  () => _selectedId = o.id == _selectedId ? null : o.id,
                ),
                columns: compact
                    ? [dateCol, clientCol, totalCol, statusCol]
                    : [
                        dateCol,
                        clientCol,
                        DeskCol(
                          l?.tr('appointments_client_phone') ?? 'Téléphone',
                          flex: 13,
                        ),
                        DeskCol(
                          l?.tr('boutique_col_items') ?? 'Articles',
                          flex: 7,
                        ),
                        DeskCol(
                          l?.tr('boutique_delivery') ?? 'Livraison',
                          flex: 10,
                        ),
                        DeskCol(
                          l?.tr('boutique_col_payment') ?? 'Paiement',
                          flex: 16,
                        ),
                        totalCol,
                        statusCol,
                        const DeskCol('', flex: 22, alignEnd: true),
                      ],
                cells: (o) {
                  final card = _OrderCard(order: o, currency: currency);
                  final date = Text(
                    '${o.createdAt.day}/${o.createdAt.month}/${o.createdAt.year}',
                    style: cellText,
                  );
                  final client = Text(
                    o.clientName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body(13.5, w: FontWeight.w700),
                  );
                  final total = Text(
                    CurrencyHelper.format(o.grandTotal, currency),
                    maxLines: 1,
                    style: AppText.body(13.5, w: FontWeight.w800),
                  );
                  final status = fit(card.statusPill(l));
                  if (compact) return [date, client, total, status];
                  final itemCount = o.items.fold<int>(
                    0,
                    (s, i) => s + i.quantity,
                  );
                  final actions = card.actionsFor(
                    context,
                    l,
                    height: 34,
                    expand: false,
                  );
                  return [
                    date,
                    client,
                    Text(
                      o.clientPhone,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: cellText,
                    ),
                    Text('$itemCount', style: cellText),
                    fit(
                      Pill(
                        o.deliveryMethod == 'delivery'
                            ? (l?.tr('boutique_delivery_short') ?? 'Livraison')
                            : (l?.tr('boutique_pickup_short') ?? 'Retrait'),
                        icon: o.deliveryMethod == 'delivery'
                            ? Icons.delivery_dining_outlined
                            : Icons.store_outlined,
                        bg: AppColors.blueBg,
                        fg: AppColors.blueFg,
                      ),
                    ),
                    fit(card._paymentPill(l)),
                    total,
                    status,
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      alignment: WrapAlignment.end,
                      children: actions,
                    ),
                  ];
                },
              );

              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: table),
                  if (selected != null) ...[
                    const SizedBox(width: 16),
                    DeskPanel(
                      width: 480,
                      onClose: () => setState(() => _selectedId = null),
                      child: _OrderCard(
                        key: ValueKey('order_panel_${selected.id}'),
                        order: selected,
                        currency: currency,
                        flat: true,
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  void _onFilterChanged(_OrdersFilter v) {
    setState(() => _filter = v);
    // Re-subscribe the Firestore stream to the new window.
    ref.read(ownerOrdersCutoffProvider.notifier).state = _filterCutoff(v);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final ordersAsync = ref.watch(ownerOrdersProvider);
    final tablet = isTablet(context);
    final hp = _gutter(context);

    final search = TextField(
      controller: _searchCtrl,
      onChanged: (v) => setState(() => _searchQuery = v),
      style: AppText.body(14.5, w: FontWeight.w600),
      decoration: InputDecoration(
        hintText:
            l?.tr('boutique_orders_search_hint') ??
            'Rechercher : client, téléphone, produit…',
        prefixIcon: const Icon(
          Icons.search,
          size: 18,
          color: AppColors.textMuted,
        ),
        suffixIcon: _searchQuery.isEmpty
            ? null
            : IconButton(
                icon: const Icon(
                  Icons.clear,
                  size: 18,
                  color: AppColors.textMuted,
                ),
                onPressed: () {
                  _searchCtrl.clear();
                  setState(() => _searchQuery = '');
                },
              ),
      ),
    );

    final filter = PopupMenuButton<_OrdersFilter>(
      initialValue: _filter,
      tooltip: '',
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      onSelected: _onFilterChanged,
      itemBuilder: (_) => _OrdersFilter.values
          .map(
            (f) => PopupMenuItem(
              value: f,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _filterLabel(l, f),
                      style: AppText.body(
                        14,
                        w: f == _filter ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                  if (f == _filter)
                    const Icon(
                      Icons.check_rounded,
                      size: 18,
                      color: AppColors.green,
                    ),
                ],
              ),
            ),
          )
          .toList(),
      child: SelectBox(
        value: _filterLabel(l, _filter),
        icon: Icons.calendar_today_outlined,
      ),
    );

    if (isWideLayout(context)) {
      return _buildWide(l, ordersAsync, search, filter);
    }

    return Column(
      children: [
        // Search + period filter
        Padding(
          padding: EdgeInsets.fromLTRB(hp, 8, hp, 12),
          child: MaxWidth(
            width: 1100,
            child: tablet
                ? Row(
                    children: [
                      Expanded(flex: 3, child: search),
                      const SizedBox(width: 10),
                      Expanded(flex: 2, child: filter),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [search, const SizedBox(height: 10), filter],
                  ),
          ),
        ),
        Expanded(
          child: ordersAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(
              child: Text(
                '${l?.tr('common_error_short') ?? 'Erreur'}: $e',
                style: AppText.muted(14),
              ),
            ),
            data: (orders) {
              // Server-side filter via ownerOrdersCutoffProvider — the stream
              // already only returns docs within the window. The search query
              // is the only client-side narrowing on top.
              final filtered = _searchQuery.trim().isEmpty
                  ? orders
                  : orders.where(_matchesSearch).toList();
              final currency =
                  ref.read(ownerSalonProvider).valueOrNull?.currency ?? 'MAD';

              if (filtered.isEmpty) {
                return ListView(
                  padding: EdgeInsets.fromLTRB(hp, 4, hp, 32),
                  children: [
                    MaxWidth(
                      width: 560,
                      child: EmptyState(
                        icon: Icons.receipt_long_outlined,
                        title: l?.tr('boutique_no_orders') ?? 'Aucune commande',
                      ),
                    ),
                  ],
                );
              }

              if (tablet) {
                return ListView(
                  padding: EdgeInsets.fromLTRB(hp, 4, hp, 32),
                  children: [
                    MaxWidth(
                      width: 1100,
                      child: ResponsiveGrid(
                        tabletColumns: 2,
                        gap: 14,
                        children: [
                          for (final o in filtered)
                            _OrderCard(order: o, currency: currency),
                        ],
                      ),
                    ),
                  ],
                );
              }

              return ListView.separated(
                padding: EdgeInsets.fromLTRB(hp, 4, hp, 32),
                itemCount: filtered.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (_, i) =>
                    _OrderCard(order: filtered[i], currency: currency),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _OrderCard extends StatelessWidget {
  final OrderModel order;
  final String currency;
  /// true = no card wrapper (large-screen side panel).
  final bool flat;
  const _OrderCard({
    super.key,
    required this.order,
    this.currency = 'MAD',
    this.flat = false,
  });

  /// Effective status for display: legacy paid-pending orders (created
  /// before the webhook auto-confirms paid card orders) are presented as
  /// "Confirmée" so the owner doesn't see a misleading "En attente" badge.
  String get _effectiveStatus {
    if (order.status == 'pending' && order.paymentStatus == 'paid') {
      return 'confirmed';
    }
    return order.status;
  }

  (Color, Color) get _statusColors {
    switch (_effectiveStatus) {
      case 'pending':
        return (AppColors.amberBg, AppColors.amberFg);
      case 'confirmed':
        return (AppColors.blueBg, AppColors.blueFg);
      case 'delivered':
        return (AppColors.greenLight, AppColors.greenOk);
      case 'cancelled':
        return (AppColors.redBg, AppColors.redFg);
      default:
        return (AppColors.beige, AppColors.textMuted);
    }
  }

  String _statusLabelLocalized(AppLocalizations? l) {
    switch (_effectiveStatus) {
      case 'pending':
        return l?.tr('boutique_status_pending') ?? 'En attente';
      case 'confirmed':
        return l?.tr('boutique_status_confirmed') ?? 'Confirmée';
      case 'delivered':
        // Pickup orders are "récupérées" by the client, not "livrées".
        return order.deliveryMethod == 'pickup'
            ? (l?.tr('boutique_status_picked_up') ?? 'Récupérée')
            : (l?.tr('boutique_status_delivered') ?? 'Livrée');
      case 'cancelled':
        return l?.tr('boutique_status_cancelled') ?? 'Annulée';
      default:
        return order.statusLabel;
    }
  }

  /// Payment pill: answers "how does the client pay" at a glance.
  Widget _paymentPill(AppLocalizations? l) {
    final isCard = order.paymentMethod == 'card';
    final isPaid =
        order.paymentStatus == 'paid' || order.paymentStatus == 'deposit_paid';
    if (isCard && isPaid) {
      return Pill(
        l?.tr('order_pay_card_paid') ?? 'Payé par carte',
        icon: Icons.check_circle,
        bg: AppColors.greenLight,
        fg: AppColors.greenOk,
      );
    }
    if (isCard) {
      return Pill(
        l?.tr('order_pay_card_pending') ?? 'Carte — en attente',
        icon: Icons.credit_card,
        bg: AppColors.amberBg,
        fg: AppColors.amberFg,
      );
    }
    if (order.deliveryMethod == 'delivery') {
      return Pill(
        l?.tr('order_pay_cod_delivery') ?? 'Paiement à la livraison',
        icon: Icons.payments_outlined,
        bg: AppColors.beige,
        fg: AppColors.textMuted,
      );
    }
    return Pill(
      l?.tr('order_pay_at_salon') ?? 'Paiement au salon',
      icon: Icons.payments_outlined,
      bg: AppColors.beige,
      fg: AppColors.textMuted,
    );
  }

  /// Status pill (shared by the card and the large-screen table).
  Widget statusPill(AppLocalizations? l) {
    final (statusBg, statusFg) = _statusColors;
    return Pill(
      _statusLabelLocalized(l),
      bg: statusBg,
      fg: statusFg,
      dot: true,
    );
  }

  /// Order actions (shared by the card and the large-screen table).
  List<Widget> actionsFor(
    BuildContext context,
    AppLocalizations? l, {
    double height = 42,
    bool expand = true,
  }) => [
      if (order.status == 'pending' || order.status == 'confirmed')
        DangerButton(
          l?.tr('boutique_cancel') ?? 'Annuler',
          height: height,
          expand: expand,
          onTap: () => _confirmCancelOrder(context, order),
        ),
      // "Confirmer" is only shown for COD/pickup pending orders.
      // - Card unpaid: hidden (owner can't validate an order whose
      //   payment hasn't landed yet — they only get Annuler).
      // - Card already paid: hidden too (auto-confirmed by webhook;
      //   legacy paid-pending docs flow straight to "Livrée").
      if (order.status == 'pending' && order.paymentMethod != 'card')
        PrimaryButton(
          l?.tr('boutique_confirm') ?? 'Confirmer',
          icon: Icons.check_rounded,
          height: height,
          expand: expand,
          onTap: () => _db.updateOrderStatus(order.id, 'confirmed'),
        ),
      if (order.status == 'confirmed' ||
          (order.status == 'pending' && order.paymentStatus == 'paid'))
        PrimaryButton(
          // Label adapts to the delivery method: "Livrée" only
          // makes sense when the salon actually delivers. For
          // in-store pickup the action is the client coming to
          // collect it → "Récupérée".
          order.deliveryMethod == 'pickup'
              ? (l?.tr('boutique_picked_up') ?? 'Récupérée')
              : (l?.tr('boutique_delivered') ?? 'Livrée'),
          icon: Icons.check_rounded,
          height: height,
          expand: expand,
          onTap: () => _db.updateOrderStatus(order.id, 'delivered'),
        ),
      // Failed-delivery return: only delivered + delivery method
      // orders get this. Owner ticks which items came back in good
      // shape → those get +stock, the rest stay deducted as lost.
      if (order.status == 'delivered' && order.deliveryMethod == 'delivery')
        SoftButton(
          l?.tr('boutique_mark_returned_short') ?? 'Retourné',
          icon: Icons.assignment_return_outlined,
          bg: AppColors.amberBg,
          fg: AppColors.amberFg,
          height: height,
          expand: expand,
          onTap: () => _showReturnDialog(context, order),
        ),
    ];

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final (statusBg, statusFg) = _statusColors;

    // Actions (same conditions as before, restyled).
    final actions = actionsFor(context, l);

    final body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      order.clientName,
                      style: AppText.body(15, w: FontWeight.w800),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${order.createdAt.day}/${order.createdAt.month}/${order.createdAt.year}',
                      style: AppText.muted(12.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Pill(
                _statusLabelLocalized(l),
                bg: statusBg,
                fg: statusFg,
                dot: true,
              ),
              // Room for the side panel's close button.
              if (flat) const SizedBox(width: 44),
            ],
          ),
          const SizedBox(height: 10),
          // Delivery + payment pills. Two pills side by side so the
          // owner gets the answer to both "where" and "how he pays"
          // at a glance, without parsing a long subtitle string.
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              Pill(
                order.deliveryMethod == 'delivery'
                    ? (l?.tr('boutique_delivery_short') ?? 'Livraison')
                    : (l?.tr('boutique_pickup_short') ?? 'Retrait'),
                icon: order.deliveryMethod == 'delivery'
                    ? Icons.delivery_dining_outlined
                    : Icons.store_outlined,
                bg: AppColors.blueBg,
                fg: AppColors.blueFg,
              ),
              _paymentPill(l),
            ],
          ),
          const Divider(height: 24, color: AppColors.divider),
          // Items
          ...order.items.map(
            (item) => Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Text(
                    '${item.quantity}×',
                    style: AppText.body(
                      13,
                      w: FontWeight.w700,
                      c: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      item.name,
                      style: AppText.body(13.5, w: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    CurrencyHelper.format(item.total, currency),
                    style: AppText.body(13.5, w: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ),
          if (order.deliveryFee > 0)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l?.tr('boutique_delivery') ?? 'Livraison',
                      style: AppText.muted(12.5),
                    ),
                  ),
                  Text(
                    CurrencyHelper.format(order.deliveryFee, currency),
                    style: AppText.muted(12.5),
                  ),
                ],
              ),
            ),
          const Divider(height: 22, color: AppColors.divider),
          // Total
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                l?.tr('boutique_total') ?? 'Total:',
                style: AppText.body(
                  13,
                  w: FontWeight.w700,
                  c: AppColors.textMuted,
                ),
              ),
              const Spacer(),
              Text(
                CurrencyHelper.format(order.grandTotal, currency),
                style: AppText.display(20),
              ),
            ],
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                for (var i = 0; i < actions.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(child: actions[i]),
                ],
              ],
            ),
          ],
          const SizedBox(height: 12),
          // Address if delivery
          if (order.deliveryMethod == 'delivery' && order.clientAddress != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.location_on_outlined,
                    size: 15,
                    color: AppColors.textMuted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      order.clientAddress!,
                      style: AppText.body(12.5, c: AppColors.textMuted),
                    ),
                  ),
                ],
              ),
            ),
          // Phone
          Row(
            children: [
              const Icon(
                Icons.phone_outlined,
                size: 15,
                color: AppColors.textMuted,
              ),
              const SizedBox(width: 6),
              Text(
                order.clientPhone,
                style: AppText.body(12.5, c: AppColors.textMuted),
              ),
            ],
          ),
        ],
      );
    // Large-screen side panel: the panel itself is the card.
    if (flat) return body;
    return AppCard(padding: const EdgeInsets.all(16), child: body);
  }

  void _showReturnDialog(BuildContext context, OrderModel o) {
    showDialog<void>(
      context: context,
      builder: (_) => _ReturnOrderDialog(order: o),
    );
  }
}

class _ReturnOrderDialog extends StatefulWidget {
  const _ReturnOrderDialog({required this.order});
  final OrderModel order;

  @override
  State<_ReturnOrderDialog> createState() => _ReturnOrderDialogState();
}

class _ReturnOrderDialogState extends State<_ReturnOrderDialog> {
  // Default everything to "returned in good condition" so the common case
  // (full successful return) takes one tap. Owner unchecks lost/damaged.
  late final Set<String> _returnedIds = widget.order.items
      .map((i) => i.productId)
      .where((id) => id.isNotEmpty)
      .toSet();
  bool _saving = false;

  Future<void> _confirm() async {
    setState(() => _saving = true);
    try {
      await _db.markOrderReturned(widget.order.id, _returnedIds.toList());
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        final l = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${l?.tr('common_error_short') ?? 'Erreur'}: $e'),
          ),
        );
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 80),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const IconTile(
                    Icons.assignment_return_outlined,
                    bg: AppColors.amberBg,
                    fg: AppColors.amberFg,
                    size: 42,
                    radius: 21,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      l?.tr('boutique_return_dialog_title') ??
                          'Retour de livraison',
                      style: AppText.title(21),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                l?.tr('boutique_return_dialog_body') ??
                    'Cochez les produits revenus en bon état — leur stock sera restauré.',
                style: AppText.body(13.5, c: AppColors.textMuted, h: 1.45),
              ),
              const SizedBox(height: 14),
              // Item checkboxes — capped height for many-item carts.
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: ListView(
                  shrinkWrap: true,
                  children: widget.order.items
                      .where((i) => i.productId.isNotEmpty)
                      .map((item) {
                        final checked = _returnedIds.contains(item.productId);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Material(
                            color: checked
                                ? AppColors.greenSoft
                                : AppColors.cream,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: BorderSide(
                                color: checked
                                    ? AppColors.green
                                    : AppColors.border,
                              ),
                            ),
                            child: InkWell(
                              customBorder: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              onTap: () {
                                setState(() {
                                  if (checked) {
                                    _returnedIds.remove(item.productId);
                                  } else {
                                    _returnedIds.add(item.productId);
                                  }
                                });
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 11,
                                ),
                                child: Row(
                                  children: [
                                    AnimatedContainer(
                                      duration: const Duration(
                                        milliseconds: 150,
                                      ),
                                      width: 22,
                                      height: 22,
                                      decoration: BoxDecoration(
                                        color: checked
                                            ? AppColors.green
                                            : Colors.white,
                                        borderRadius: BorderRadius.circular(7),
                                        border: checked
                                            ? null
                                            : Border.all(
                                                color: const Color(0xFFCFC8BB),
                                                width: 1.5,
                                              ),
                                      ),
                                      child: checked
                                          ? const Icon(
                                              Icons.check_rounded,
                                              size: 15,
                                              color: Colors.white,
                                            )
                                          : null,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        '${item.quantity}× ${item.name}',
                                        style: AppText.body(
                                          13.5,
                                          w: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      })
                      .toList(),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _returnedIds.isEmpty
                    ? (l?.tr('boutique_return_dialog_none') ??
                          'Aucun produit ne sera ré-attribué au stock.')
                    : (l?.tr('boutique_return_dialog_some') ??
                              '{count} produit(s) seront ré-attribué(s) au stock.')
                          .replaceAll('{count}', '${_returnedIds.length}'),
                style: AppText.muted(12.5),
              ),
              const SizedBox(height: 18),
              _saving
                  ? const _BusyButton(color: AppColors.amberFg, height: 50)
                  : PrimaryButton(
                      l?.tr('boutique_return_dialog_confirm') ??
                          'Confirmer le retour',
                      color: AppColors.amberFg,
                      height: 50,
                      onTap: _confirm,
                    ),
              const SizedBox(height: 8),
              SoftButton(
                l?.tr('common_cancel') ?? 'Annuler',
                onTap: _saving ? null : () => Navigator.pop(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Cancelling an order used to be a single tap. Paid-by-card orders also
/// warn that no automatic refund is issued from the app.
Future<void> _confirmCancelOrder(BuildContext context, OrderModel order) async {
  final l = AppLocalizations.of(context);
  final paidByCard = order.paymentStatus == 'paid';
  final ok = await showConfirm(
    context,
    icon: Icons.close_rounded,
    title: l?.tr('boutique_cancel_confirm_title') ?? 'Annuler cette commande ?',
    text: paidByCard
        ? (l?.tr('boutique_cancel_paid_warning') ??
              'Cette commande a été payée par carte : le remboursement n\'est pas automatique.')
        : (l?.tr('boutique_cancel_confirm_body') ??
              'La commande passera au statut « Annulée ».'),
    confirm: l?.tr('common_confirm') ?? 'Confirmer',
    cancel: l?.tr('common_back') ?? 'Retour',
  );
  if (ok == true)
    await DatabaseService().updateOrderStatus(order.id, 'cancelled');
}
