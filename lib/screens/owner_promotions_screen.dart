import 'dart:math';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/promotion_model.dart';
import '../models/review_reward_model.dart';
import '../models/salon_model.dart';
import '../providers/owner_providers.dart';
import '../providers/owner_tasks_provider.dart';
import '../services/app_localizations.dart';
import '../services/database_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/responsive.dart';
import '../config/site_config.dart';
import '../widgets/ds/ui.dart';

final _db = DatabaseService();

String _buildShareText(
  PromotionModel promo,
  String? slug, [
  AppLocalizations? l,
]) {
  final buf = StringBuffer();
  buf.writeln(promo.title);
  buf.writeln(promo.description);
  if (promo.discountPercent != null) {
    buf.writeln(
      (l?.tr('promotions_share_discount') ?? '-{percent}% de réduction !')
          .replaceAll('{percent}', promo.discountPercent!.toStringAsFixed(0)),
    );
  }
  if (promo.promoCode != null) {
    buf.writeln(
      (l?.tr('promotions_share_code') ?? 'Code promo : {code}').replaceAll(
        '{code}',
        promo.promoCode!,
      ),
    );
  }
  if (promo.expiresAt != null) {
    buf.writeln(
      (l?.tr('promotions_share_valid_until') ?? "Valable jusqu'au {date}")
          .replaceAll(
            '{date}',
            '${promo.expiresAt!.day}/${promo.expiresAt!.month}/${promo.expiresAt!.year}',
          ),
    );
  }
  if (slug != null && slug.isNotEmpty) {
    buf.writeln(
      '\n${(l?.tr('promotions_share_book_now') ?? 'Réservez maintenant : {url}').replaceAll('{url}', '$kSiteOrigin/s/$slug')}',
    );
  }
  return buf.toString().trimRight();
}

Future<void> _sharePromo(
  PromotionModel promo,
  String? slug, [
  AppLocalizations? l,
]) async {
  final text = _buildShareText(promo, slug, l);
  await Share.share(text);
}

Future<void> _sharePromoWhatsApp(
  PromotionModel promo,
  String? slug, [
  AppLocalizations? l,
]) async {
  final text = _buildShareText(promo, slug, l);
  final encoded = Uri.encodeComponent(text);
  final url = Uri.parse('https://wa.me/?text=$encoded');
  if (await canLaunchUrl(url)) {
    await launchUrl(url, mode: LaunchMode.externalApplication);
  }
}

void _showShareDialog(
  BuildContext context,
  PromotionModel promo,
  String? slug,
) {
  final l = AppLocalizations.of(context);
  showDialog(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: RoundIconButton(
                  icon: Icons.close_rounded,
                  bg: AppColors.beige,
                  size: 36,
                  onTap: () => Navigator.pop(ctx),
                ),
              ),
              Container(
                width: 56,
                height: 56,
                decoration: const BoxDecoration(
                  color: AppColors.greenSoft,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.check_circle_rounded,
                  color: AppColors.greenOk,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                l?.tr('promotions_created_dialog_title') ?? 'Promotion créée !',
                textAlign: TextAlign.center,
                style: AppText.title(21),
              ),
              const SizedBox(height: 8),
              Text(
                l?.tr('promotions_share_question') ??
                    'Souhaitez-vous partager cette offre ?',
                textAlign: TextAlign.center,
                style: AppText.muted(14),
              ),
              const SizedBox(height: 18),
              SoftButton(
                'WhatsApp',
                icon: Icons.chat_rounded,
                iconColor: AppColors.whatsapp,
                bg: AppColors.whatsapp.withValues(alpha: 0.14),
                height: 50,
                onTap: () {
                  Navigator.pop(ctx);
                  _sharePromoWhatsApp(promo, slug, l);
                },
              ),
              const SizedBox(height: 8),
              PrimaryButton(
                l?.tr('promotions_share') ?? 'Partager',
                icon: Icons.ios_share_rounded,
                height: 50,
                onTap: () {
                  Navigator.pop(ctx);
                  _sharePromo(promo, slug, l);
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Visual tone (icon + colors) of a promotion type.
({IconData icon, Color bg, Color fg}) _promoTone(String type) {
  switch (type) {
    case 'conditional':
    case 'special':
      return (
        icon: Icons.tune_rounded,
        bg: AppColors.plumBg,
        fg: AppColors.plumFg,
      );
    case 'code':
      return (
        icon: Icons.sell_outlined,
        bg: AppColors.terraBg,
        fg: AppColors.terraFg,
      );
    case 'percent':
      return (
        icon: Icons.percent_rounded,
        bg: AppColors.blueBg,
        fg: AppColors.blueFg,
      );
    default:
      return (
        icon: Icons.local_offer_outlined,
        bg: AppColors.greenSoft,
        fg: AppColors.greenOk,
      );
  }
}

class OwnerPromotionsScreen extends ConsumerStatefulWidget {
  const OwnerPromotionsScreen({super.key});

  @override
  ConsumerState<OwnerPromotionsScreen> createState() =>
      _OwnerPromotionsScreenState();
}

class _OwnerPromotionsScreenState extends ConsumerState<OwnerPromotionsScreen> {
  // 0 = Promotions · 1 = Fidélité & IA · 2 = Avis Google
  int _tab = 0;
  // Default: both groups collapsed (show only headers + counts).
  // Drill-down = tap to expand inline.
  final Set<String> _expandedGroups = {};
  // Default: hide expired/inactive. Toggle reveals them.
  bool _showInactive = false;

  bool _isExpanded(String key) => _expandedGroups.contains(key);

  void _toggleGroup(String key) {
    setState(() {
      if (_expandedGroups.contains(key)) {
        _expandedGroups.remove(key);
      } else {
        _expandedGroups.add(key);
      }
    });
  }

  void _openAdd([String type = 'percent']) {
    final salon = ref.read(ownerSalonProvider).valueOrNull;
    if (salon != null) {
      _showAddPromoSheet(
        context,
        salon.id,
        initialType: type,
        services: salon.services,
        slug: salon.slug,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final canPop = Navigator.of(context).canPop();

    if (isWideLayout(context)) return _buildWide(l, canPop);

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          child: MaxWidth(
            width: 860,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ScreenTitle(
                  l?.tr('promotions_title') ?? 'Offres & Promotions',
                  onBack: canPop ? () => Navigator.pop(context) : null,
                  actions: [
                    RoundIconButton(
                      icon: Icons.add_rounded,
                      bg: AppColors.green,
                      fg: Colors.white,
                      onTap: () => _openAdd(),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Segmented(
                  items: [
                    l?.tr('promotions_tab_promos') ?? 'Promotions',
                    l?.tr('promotions_tab_loyalty') ?? 'Fidélité & IA',
                    l?.tr('promotions_tab_reviews') ?? 'Avis Google',
                  ],
                  selected: _tab,
                  onSelect: (i) => setState(() => _tab = i),
                ),
                const SizedBox(height: 16),
                if (_tab == 0) _buildPromosTab(l),
                if (_tab == 1) _buildLoyaltyTab(),
                if (_tab == 2) _buildReviewsTab(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Large-screen (web dashboard) layout: same tabs and content, 1280 px
  /// page, promotions and pending reviews rendered as tables.
  Widget _buildWide(AppLocalizations? l, bool canPop) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        child: DeskPage(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DeskHeader(
                l?.tr('promotions_title') ?? 'Offres & Promotions',
                onBack: canPop ? () => Navigator.pop(context) : null,
                actions: [
                  Tooltip(
                    message: l?.tr('promotions_new_title') ?? 'Nouvelle promotion',
                    child: RoundIconButton(
                      icon: Icons.add_rounded,
                      bg: AppColors.green,
                      fg: Colors.white,
                      onTap: () => _openAdd(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Segmented(
                    items: [
                      l?.tr('promotions_tab_promos') ?? 'Promotions',
                      l?.tr('promotions_tab_loyalty') ?? 'Fidélité & IA',
                      l?.tr('promotions_tab_reviews') ?? 'Avis Google',
                    ],
                    selected: _tab,
                    onSelect: (i) => setState(() => _tab = i),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              if (_tab == 0) _buildPromosTab(l),
              if (_tab == 1) _buildLoyaltyTab(),
              if (_tab == 2) _buildReviewsTab(),
            ],
          ),
        ),
      ),
    );
  }

  // ── Tab 0 : Promotions ───────────────────────────────────────────────────

  Widget _buildPromosTab(AppLocalizations? l) {
    final salonAsync = ref.watch(ownerSalonProvider);
    final promosAsync = ref.watch(ownerPromotionsProvider);
    final tablet = isTablet(context);
    final wide = isWideLayout(context);

    return promosAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.only(top: 60),
        child: Center(child: CircularProgressIndicator(color: AppColors.green)),
      ),
      error: (e, _) => Padding(
        padding: const EdgeInsets.only(top: 40),
        child: Center(
          child: Text(
            '${l?.tr('common_error_short') ?? 'Erreur'}: $e',
            textAlign: TextAlign.center,
            style: AppText.muted(13.5),
          ),
        ),
      ),
      data: (promos) {
        final activeCount = promos.where((p) => p.isVisibleToClient).length;

        // Apply the active-only filter unless user opted in.
        final visible = _showInactive
            ? promos
            : promos.where((p) => p.isActive && !p.isExpired).toList();
        final aiPromos = visible.where((p) => p.isAiGenerated).toList();
        final manualPromos = visible.where((p) => !p.isAiGenerated).toList();
        final hiddenCount = promos.length - visible.length;
        final slug = salonAsync.valueOrNull?.slug;

        final types = [
          (
            type: 'percent',
            title: l?.tr('promotions_type_percent') ?? 'Réduction en %',
            desc:
                l?.tr('promotions_type_percent_desc') ??
                'Ex : -20% sur les soins du visage',
          ),
          (
            type: 'conditional',
            title:
                l?.tr('promotions_type_conditional') ?? 'Offre conditionnelle',
            desc:
                l?.tr('promotions_type_conditional_desc') ??
                'Réduction avec conditions (minimum, jours, heures)',
          ),
          (
            type: 'code',
            title: l?.tr('promotions_type_code') ?? 'Code promo',
            desc:
                l?.tr('promotions_type_code_desc') ??
                'Créez un code réservé à vos clients fidèles',
          ),
        ];

        final statsRow = IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: StatTile(
                  value: '$activeCount',
                  label: l?.tr('promotions_active') ?? 'Actives',
                  valueColor: AppColors.greenOk,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: StatTile(
                  value: '${promos.length}',
                  label: l?.tr('promotions_total') ?? 'Total',
                ),
              ),
            ],
          ),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Stats row
            if (wide)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: statsRow,
                ),
              )
            else
              statsRow,
            const SizedBox(height: 16),

            // Types (tappable shortcuts)
            SectionLabel(
              l?.tr('promotions_create_title') ?? 'Créer une promotion',
            ),
            const SizedBox(height: 4),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < types.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: AppCard(
                        onTap: () => _openAdd(types[i].type),
                        padding: EdgeInsets.symmetric(
                          vertical: 14,
                          horizontal: tablet ? 14 : 8,
                        ),
                        child: Column(
                          children: [
                            IconTile(
                              _promoTone(types[i].type).icon,
                              bg: AppColors.greenSoft,
                              fg: AppColors.greenOk,
                              size: 40,
                              radius: 20,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              types[i].title,
                              textAlign: TextAlign.center,
                              style: AppText.body(
                                12.5,
                                w: FontWeight.w700,
                                h: 1.25,
                              ),
                            ),
                            if (tablet) ...[
                              const SizedBox(height: 4),
                              Text(
                                types[i].desc,
                                textAlign: TextAlign.center,
                                style: AppText.muted(12),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 18),

            // Promotions list — grouped by source (AI vs manual) with inline
            // drill-down (tap header to expand). Inactive/expired hidden
            // behind a toggle.
            SectionLabel(
              l?.tr('promotions_my_promotions') ?? 'Mes promotions',
              trailing: (hiddenCount > 0 || _showInactive)
                  ? LinkText(
                      _showInactive
                          ? (l?.tr('promotions_hide_inactive') ??
                                'Masquer inactives')
                          : (l?.tr('promotions_show_inactive') ??
                                    'Voir inactives ({n})')
                                .replaceAll('{n}', '$hiddenCount'),
                      onTap: () =>
                          setState(() => _showInactive = !_showInactive),
                    )
                  : null,
            ),
            const SizedBox(height: 6),
            if (visible.isEmpty)
              _EmptyPromos(onAdd: () => _openAdd())
            else ...[
              // Only render the AI promos block when the master switch
              // (`salon.aiPromosEnabled`) is ON. The 4 rule cards are
              // children of the master toggle in the user mental model,
              // not an independent feature.
              if (aiPromos.isNotEmpty &&
                  salonAsync.valueOrNull?.aiPromosEnabled == true) ...[
                _PromoGroupSection(
                  icon: Icons.auto_awesome_rounded,
                  iconBg: AppColors.greenDark,
                  iconColor: AppColors.greenMint,
                  label:
                      l?.tr('promotions_group_ai') ??
                      'Réductions intelligentes',
                  count: aiPromos.length,
                  expanded: _isExpanded('ai'),
                  onToggle: () => _toggleGroup('ai'),
                  promos: aiPromos,
                  slug: slug,
                  onPromoToggle: (id, val) =>
                      _db.togglePromotionActive(id, val),
                  onPromoDelete: (id) => _confirmDelete(context, id),
                  wide: wide,
                ),
                const SizedBox(height: 10),
              ],
              if (manualPromos.isNotEmpty)
                _PromoGroupSection(
                  icon: Icons.person_outline_rounded,
                  iconBg: AppColors.blueBg,
                  iconColor: AppColors.blueFg,
                  label:
                      l?.tr('promotions_group_manual') ??
                      'Promotions manuelles',
                  count: manualPromos.length,
                  expanded: _isExpanded('manual'),
                  onToggle: () => _toggleGroup('manual'),
                  promos: manualPromos,
                  slug: slug,
                  onPromoToggle: (id, val) =>
                      _db.togglePromotionActive(id, val),
                  onPromoDelete: (id) => _confirmDelete(context, id),
                  wide: wide,
                ),
            ],
          ],
        );
      },
    );
  }

  // ── Tab 1 : Fidélité & IA ────────────────────────────────────────────────

  Widget _buildLoyaltyTab() {
    final salonAsync = ref.watch(ownerSalonProvider);
    return salonAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.only(top: 60),
        child: Center(child: CircularProgressIndicator(color: AppColors.green)),
      ),
      error: (_, _) => const SizedBox.shrink(),
      data: (salon) {
        if (salon == null) return const SizedBox.shrink();
        return ResponsiveGrid(
          gap: 12,
          children: [
            _RewardToggle(salon: salon),
            _AiPromoToggle(salon: salon),
          ],
        );
      },
    );
  }

  // ── Tab 2 : Avis Google ──────────────────────────────────────────────────

  Widget _buildReviewsTab() {
    final salonAsync = ref.watch(ownerSalonProvider);
    return salonAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.only(top: 60),
        child: Center(child: CircularProgressIndicator(color: AppColors.green)),
      ),
      error: (_, _) => const SizedBox.shrink(),
      data: (salon) {
        if (salon == null) return const SizedBox.shrink();
        final cfg = salon.googleReviewReward;
        final enabled = cfg['enabled'] == true;
        return _GoogleReviewSection(
          salonId: salon.id,
          config: cfg,
          enabled: enabled,
        );
      },
    );
  }

  void _showAddPromoSheet(
    BuildContext context,
    String salonId, {
    String initialType = 'percent',
    List<Map<String, dynamic>> services = const [],
    String? slug,
  }) {
    final l = AppLocalizations.of(context);
    showAdaptiveSheet(
      context,
      title: l?.tr('promotions_new_title') ?? 'Nouvelle promotion',
      builder: (_) => _AddPromoSheet(
        salonId: salonId,
        initialType: initialType,
        services: services,
        slug: slug,
        existingCodes: (ref.read(ownerPromotionsProvider).valueOrNull ?? const [])
            .map((p) => (p.promoCode ?? '').toUpperCase())
            .where((c) => c.isNotEmpty)
            .toSet(),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, String id) async {
    final l = AppLocalizations.of(context);
    final confirmed = await showConfirm(
      context,
      icon: Icons.delete_outline_rounded,
      title: l?.tr('promotions_delete_title') ?? 'Supprimer cette promotion ?',
      text:
          l?.tr('promotions_delete_message') ??
          'Elle ne sera plus visible par les clients.',
      confirm: l?.tr('common_delete') ?? 'Supprimer',
      cancel: l?.tr('common_cancel') ?? 'Annuler',
    );
    if (confirmed) {
      await _db.deletePromotion(id);
    }
  }
}

// ── Add Promo Sheet ─────────────────────────────────────────────────────────

class _AddPromoSheet extends StatefulWidget {
  const _AddPromoSheet({
    required this.salonId,
    required this.initialType,
    required this.services,
    this.slug,
    this.existingCodes = const {},
  });
  final String salonId;
  final String initialType;
  final List<Map<String, dynamic>> services;
  final String? slug;
  // Codes already used by this salon's promotions (upper-cased).
  final Set<String> existingCodes;

  @override
  State<_AddPromoSheet> createState() => _AddPromoSheetState();
}

class _AddPromoSheetState extends State<_AddPromoSheet> {
  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _percentCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _minAmountCtrl = TextEditingController();
  late String _type;
  DateTime? _expiresAt;
  bool _saving = false;
  bool _allServices = true;
  final Set<String> _selectedServices = {};
  // Conditional fields
  final Set<String> _validDays = {};
  String? _validHoursStart;
  String? _validHoursEnd;
  // Inline error banner — bottom-sheet wizards hide global SnackBars, so
  // validation messages used to silently disappear under the modal.
  String? _errorMsg;

  // Stored keys = lowercase French day names, the convention shared with
  // workingHours, booking.js and the client app. Labels go through i18n.
  static const _daysList = [
    'lundi',
    'mardi',
    'mercredi',
    'jeudi',
    'vendredi',
    'samedi',
    'dimanche',
  ];
  static const _dayLabelKeys = {
    'lundi': 'day_monday',
    'mardi': 'day_tuesday',
    'mercredi': 'day_wednesday',
    'jeudi': 'day_thursday',
    'vendredi': 'day_friday',
    'samedi': 'day_saturday',
    'dimanche': 'day_sunday',
  };

  static const _typeKeys = ['percent', 'conditional', 'code'];

  List<String> _typeLabels(AppLocalizations? l) => [
    l?.tr('promotions_type_selector_percent') ?? 'Réduction %',
    l?.tr('promotions_type_selector_conditional') ?? 'Conditionnelle',
    l?.tr('promotions_type_selector_code') ?? 'Code promo',
  ];

  @override
  void initState() {
    super.initState();
    _type = widget.initialType;
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _percentCtrl.dispose();
    _codeCtrl.dispose();
    _minAmountCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.now().add(const Duration(days: 30)),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    // Valid through the END of the chosen day — midnight at its start made
    // the promo stop the day before the date the owner picked.
    if (picked != null) {
      setState(
        () => _expiresAt = DateTime(
          picked.year,
          picked.month,
          picked.day,
          23,
          59,
          59,
        ),
      );
    }
  }

  Future<void> _pickHour({required bool start}) async {
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: start ? 9 : 12, minute: 0),
    );
    if (time != null) {
      final v =
          '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
      setState(() {
        if (start) {
          _validHoursStart = v;
        } else {
          _validHoursEnd = v;
        }
      });
    }
  }

  void _showError(String msg) {
    if (!mounted) return;
    setState(() => _errorMsg = msg);
  }

  Future<void> _save() async {
    final l = AppLocalizations.of(context);
    setState(() => _errorMsg = null);
    final desc = _descCtrl.text.trim();

    // Title comes from a different field per type:
    //   - code → the code itself doubles as the display title (no separate
    //     title field shown — owners think of "PROMO10" as the promo's name).
    //   - percent / conditional → free-form title above the % input.
    String title;
    String? code;
    if (_type == 'code') {
      code = _codeCtrl.text.trim().toUpperCase();
      if (code.isEmpty) {
        _showError(
          l?.tr('promotions_error_code_required') ??
              'Veuillez saisir un code promo.',
        );
        return;
      }
      if (widget.existingCodes.contains(code)) {
        _showError(
          l?.tr('promotions_error_code_taken') ?? 'Ce code promo existe déjà.',
        );
        return;
      }
      title = code;
    } else {
      title = _titleCtrl.text.trim();
      if (title.isEmpty) {
        _showError(
          l?.tr('promotions_error_title_required') ??
              'Veuillez saisir un titre pour la promotion.',
        );
        return;
      }
    }

    // Discount % is required for ALL types now — a code without a
    // discount percent is useless (was previously skipped for `code`
    // type, leaving promoCode docs with `discountPercent: undefined`
    // and the website silently applying 0% off).
    final percent = double.tryParse(_percentCtrl.text.replaceAll(',', '.'));
    if (percent == null || percent <= 0 || percent > 100) {
      _showError(
        l?.tr('promotions_error_percent_invalid') ??
            'Le pourcentage doit être un nombre entre 1 et 100.',
      );
      return;
    }

    if ((_type == 'percent' || _type == 'conditional') &&
        !_allServices &&
        _selectedServices.isEmpty) {
      _showError(
        l?.tr('promotions_error_services_required') ??
            'Sélectionnez au moins un service ou choisissez « Tous les services ».',
      );
      return;
    }

    setState(() => _saving = true);
    try {
      // For percent/conditional type: null = all services, otherwise selected list
      List<String>? serviceNames;
      if ((_type == 'percent' || _type == 'conditional') &&
          !_allServices &&
          _selectedServices.isNotEmpty) {
        serviceNames = _selectedServices.toList();
      }

      // Conditional fields
      double? minAmount;
      List<String>? validDays;
      String? hoursStart;
      String? hoursEnd;
      if (_type == 'conditional') {
        final minText = _minAmountCtrl.text.trim();
        if (minText.isNotEmpty) {
          minAmount = double.tryParse(minText.replaceAll(',', '.'));
        }
        if (_validDays.isNotEmpty) validDays = _validDays.toList();
        hoursStart = _validHoursStart;
        hoursEnd = _validHoursEnd;
      }

      final promo = PromotionModel(
        id: '',
        salonId: widget.salonId,
        title: title,
        description: desc,
        type: _type,
        discountPercent: percent,
        promoCode: code,
        applicableServiceNames: serviceNames,
        expiresAt: _expiresAt,
        isActive: true,
        createdAt: DateTime.now(),
        minAmount: minAmount,
        validDays: validDays,
        validHoursStart: hoursStart,
        validHoursEnd: hoursEnd,
      );
      await _db.addPromotion(promo);
      if (mounted) {
        Navigator.pop(context);
        _showShareDialog(context, promo, widget.slug);
      }
    } catch (_) {
      _showError(
        l?.tr('common_save_error') ?? 'Enregistrement impossible. Réessayez.',
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final typeIndex = _typeKeys.indexOf(_type);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Type selector
        FieldLabel(l?.tr('promotions_field_type') ?? 'Type'),
        ChipRow(
          items: _typeLabels(l),
          selected: typeIndex,
          scroll: false,
          onSelect: (i) => setState(() {
            _type = _typeKeys[i];
            _errorMsg = null;
          }),
        ),
        const SizedBox(height: 8),

        // For percent/conditional: free-form title.
        // For 'code': the code itself doubles as the title — first
        // field is the code, no separate title.
        if (_type == 'code')
          AppField(
            label:
                l?.tr('promotions_code_hint') ?? 'Code promo (ex: BIENVENUE20)',
            controller: _codeCtrl,
            hint: 'BIENVENUE20',
            fill: AppColors.cream,
          )
        else
          AppField(
            label: l?.tr('promotions_field_title') ?? 'Titre *',
            controller: _titleCtrl,
            fill: AppColors.cream,
          ),
        const SizedBox(height: 14),
        AppField(
          label:
              l?.tr('promotions_field_description_optional') ??
              'Description (optionnel)',
          controller: _descCtrl,
          maxLines: 2,
          fill: AppColors.cream,
        ),
        const SizedBox(height: 14),

        // Discount % — required for all 3 types now (used to be only
        // percent + conditional, which left code-type promos with no
        // discount and the website applying 0%).
        AppField(
          label:
              l?.tr('promotions_field_percent') ??
              'Pourcentage de réduction (%)',
          controller: _percentCtrl,
          hint: '20',
          keyboard: const TextInputType.numberWithOptions(decimal: true),
          fill: AppColors.cream,
          suffix: Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              '%',
              style: AppText.body(
                14.5,
                w: FontWeight.w700,
                c: AppColors.textMuted,
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),

        if (_type == 'percent' || _type == 'conditional') ...[
          // Service selection
          FieldLabel(l?.tr('promotions_apply_on') ?? 'Appliquer sur'),
          Wrap(
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 8, bottom: 8),
                child: AppChip(
                  l?.tr('promotions_all_services') ?? 'Tous les services',
                  active: _allServices,
                  onTap: () => setState(() {
                    _allServices = true;
                    _selectedServices.clear();
                  }),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8, bottom: 8),
                child: AppChip(
                  l?.tr('promotions_specific_services') ??
                      'Services spécifiques',
                  active: !_allServices,
                  onTap: () => setState(() => _allServices = false),
                ),
              ),
            ],
          ),
          if (!_allServices && widget.services.isNotEmpty) ...[
            const SizedBox(height: 4),
            _ServicesMultiSelect(
              l: l,
              services: widget.services,
              selected: _selectedServices,
              onChanged: (next) => setState(() {
                _selectedServices
                  ..clear()
                  ..addAll(next);
              }),
            ),
          ],
          if (!_allServices && widget.services.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                l?.tr('promotions_no_services') ??
                    'Aucun service configuré dans votre salon.',
                style: AppText.muted(12.5),
              ),
            ),
          const SizedBox(height: 14),
        ],

        // ── Conditional-specific fields ──
        if (_type == 'conditional') ...[
          // Min amount
          AppField(
            label:
                l?.tr('promotions_min_amount') ??
                'Dépense minimum (MAD) — optionnel',
            controller: _minAmountCtrl,
            hint: '200',
            keyboard: const TextInputType.numberWithOptions(decimal: true),
            fill: AppColors.cream,
          ),
          const SizedBox(height: 14),

          // Valid days
          FieldLabel(
            l?.tr('promotions_valid_days') ?? 'Jours valides (optionnel)',
          ),
          Row(
            children: [
              for (final day in _daysList)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2.5),
                    child: _DayButton(
                      label: (l?.tr(_dayLabelKeys[day]!) ?? day).characters
                          .take(3)
                          .toString(),
                      selected: _validDays.contains(day),
                      onTap: () => setState(() {
                        if (_validDays.contains(day)) {
                          _validDays.remove(day);
                        } else {
                          _validDays.add(day);
                        }
                      }),
                    ),
                  ),
                ),
            ],
          ),
          if (_validDays.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                l?.tr('promotions_all_days_hint') ??
                    'Tous les jours si aucun sélectionné',
                style: AppText.muted(12),
              ),
            ),
          const SizedBox(height: 14),

          // Valid hours
          FieldLabel(
            l?.tr('promotions_valid_hours') ?? 'Heures valides (optionnel)',
          ),
          Row(
            children: [
              Expanded(
                child: _PickerBox(
                  icon: Icons.schedule_rounded,
                  text:
                      _validHoursStart ??
                      (l?.tr('promotions_hours_from') ?? 'De'),
                  placeholder: _validHoursStart == null,
                  onTap: () => _pickHour(start: true),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text('→', style: AppText.muted(14)),
              ),
              Expanded(
                child: _PickerBox(
                  icon: Icons.schedule_rounded,
                  text: _validHoursEnd ?? (l?.tr('promotions_hours_to') ?? 'À'),
                  placeholder: _validHoursEnd == null,
                  onTap: () => _pickHour(start: false),
                ),
              ),
              if (_validHoursStart != null || _validHoursEnd != null)
                IconButton(
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: AppColors.textMuted,
                  ),
                  onPressed: () => setState(() {
                    _validHoursStart = null;
                    _validHoursEnd = null;
                  }),
                ),
            ],
          ),
          if (_validHoursStart == null && _validHoursEnd == null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                l?.tr('promotions_all_day_hint') ??
                    'Toute la journée si non défini',
                style: AppText.muted(12),
              ),
            ),
          const SizedBox(height: 14),
        ],

        // Expiry date picker
        _PickerBox(
          icon: Icons.calendar_today_outlined,
          text: _expiresAt == null
              ? (l?.tr('promotions_expiry_date') ??
                    "Date d'expiration (optionnel)")
              : (l?.tr('promotions_expiry_label') ?? 'Expire le {date}').replaceAll(
                  '{date}',
                  '${_expiresAt!.day}/${_expiresAt!.month}/${_expiresAt!.year}',
                ),
          placeholder: _expiresAt == null,
          onTap: _pickDate,
          onClear: _expiresAt != null
              ? () => setState(() => _expiresAt = null)
              : null,
        ),
        const SizedBox(height: 20),

        // Inline validation banner — bottom-sheet hides global SnackBars.
        // Placed right above the CTA so it's visible where the owner taps.
        if (_errorMsg != null) ...[
          InfoBox(
            text: _errorMsg!,
            icon: Icons.error_outline_rounded,
            bg: AppColors.redBg,
            fg: AppColors.redFg,
          ),
          const SizedBox(height: 12),
        ],

        _saving
            ? const SizedBox(
                height: 54,
                child: Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      color: AppColors.green,
                      strokeWidth: 2.4,
                    ),
                  ),
                ),
              )
            : PrimaryButton(
                l?.tr('promotions_publish') ?? 'Publier',
                onTap: _save,
              ),
      ],
    );
  }
}

class _DayButton extends StatelessWidget {
  const _DayButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? AppColors.greenDark : AppColors.beige,
    borderRadius: BorderRadius.circular(21),
    child: InkWell(
      borderRadius: BorderRadius.circular(21),
      onTap: onTap,
      child: SizedBox(
        height: 42,
        child: Center(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.clip,
            style: AppText.body(
              12,
              w: FontWeight.w700,
              c: selected ? AppColors.cream : AppColors.greenDeep,
            ),
          ),
        ),
      ),
    ),
  );
}

/// Tappable field-like box (date / time pickers) with optional clear button.
class _PickerBox extends StatelessWidget {
  const _PickerBox({
    required this.icon,
    required this.text,
    required this.placeholder,
    required this.onTap,
    this.onClear,
  });
  final IconData icon;
  final String text;
  final bool placeholder;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(AppRadius.field),
    child: Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: AppColors.cream,
        borderRadius: BorderRadius.circular(AppRadius.field),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: AppColors.green),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              overflow: TextOverflow.ellipsis,
              style: AppText.body(
                14.5,
                w: FontWeight.w600,
                c: placeholder ? AppColors.textDisabled : AppColors.greenDeep,
              ),
            ),
          ),
          if (onClear != null)
            GestureDetector(
              onTap: onClear,
              child: const Padding(
                padding: EdgeInsets.all(4),
                child: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: AppColors.textMuted,
                ),
              ),
            )
          else
            const Icon(
              Icons.keyboard_arrow_down_rounded,
              color: AppColors.textMuted,
            ),
        ],
      ),
    ),
  );
}

// ── Promo groups & cards ─────────────────────────────────────────────────────

class _PromoGroupSection extends StatelessWidget {
  const _PromoGroupSection({
    required this.icon,
    required this.iconBg,
    required this.iconColor,
    required this.label,
    required this.count,
    required this.expanded,
    required this.onToggle,
    required this.promos,
    required this.slug,
    required this.onPromoToggle,
    required this.onPromoDelete,
    this.wide = false,
  });

  /// Large-screen layout: promotions as a table instead of cards.
  final bool wide;
  final IconData icon;
  final Color iconBg;
  final Color iconColor;
  final String label;
  final int count;
  final bool expanded;
  final VoidCallback onToggle;
  final List<PromotionModel> promos;
  final String? slug;
  final void Function(String id, bool value) onPromoToggle;
  final void Function(String id) onPromoDelete;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          padding: EdgeInsets.zero,
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                IconTile(icon, bg: iconBg, fg: iconColor, size: 40, radius: 13),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: AppText.body(15, w: FontWeight.w700),
                  ),
                ),
                CountBadge(count),
                const SizedBox(width: 6),
                AnimatedRotation(
                  turns: expanded ? 0.5 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: const Icon(
                    Icons.keyboard_arrow_down_rounded,
                    color: AppColors.textMuted,
                    size: 24,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (expanded && wide) ...[
          const SizedBox(height: 10),
          _PromoTable(
            promos: promos,
            slug: slug,
            onPromoToggle: onPromoToggle,
            onPromoDelete: onPromoDelete,
          ),
        ] else if (expanded) ...[
          const SizedBox(height: 10),
          ResponsiveGrid(
            gap: 10,
            children: [
              for (final p in promos)
                _PromoTile(
                  promo: p,
                  slug: slug,
                  onToggle: (val) => onPromoToggle(p.id, val),
                  onDelete: () => onPromoDelete(p.id),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Large-screen table of one promotion group (same data and actions as
/// [_PromoTile]).
class _PromoTable extends StatelessWidget {
  const _PromoTable({
    required this.promos,
    required this.slug,
    required this.onPromoToggle,
    required this.onPromoDelete,
  });
  final List<PromotionModel> promos;
  final String? slug;
  final void Function(String id, bool value) onPromoToggle;
  final void Function(String id) onPromoDelete;

  String _typeLabel(AppLocalizations? l, String type) {
    switch (type) {
      case 'conditional':
      case 'special':
        return l?.tr('promotions_type_selector_conditional') ??
            'Conditionnelle';
      case 'code':
        return l?.tr('promotions_type_selector_code') ?? 'Code promo';
      default:
        return l?.tr('promotions_type_selector_percent') ?? 'Réduction %';
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final muted = AppText.body(13, w: FontWeight.w600, c: AppColors.textMuted);
    // Share + delete only for manual promos (AI promos are managed by the
    // Smart Discounts rules).
    final hasActions = promos.any((p) => !p.isAiGenerated);
    return DeskTable<PromotionModel>(
      shrinkWrap: true,
      rows: promos,
      columns: [
        DeskCol(l?.tr('promotions_col_active') ?? 'Actif', flex: 8),
        DeskCol(l?.tr('promotions_col_title') ?? 'Titre', flex: 26),
        DeskCol(l?.tr('promotions_field_type') ?? 'Type', flex: 13),
        DeskCol(l?.tr('promotions_col_discount') ?? 'Réduction', flex: 10),
        DeskCol(l?.tr('promotions_col_code') ?? 'Code', flex: 12),
        DeskCol(l?.tr('promotions_col_expiry') ?? 'Expiration', flex: 11),
        DeskCol(l?.tr('promotions_col_uses') ?? 'Utilisations', flex: 10),
      ],
      trailing: hasActions
          ? (p) => p.isAiGenerated
                ? const SizedBox.shrink()
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: l?.tr('promotions_share') ?? 'Partager',
                        icon: const Icon(
                          Icons.ios_share_rounded,
                          size: 19,
                          color: AppColors.greenDeep,
                        ),
                        onPressed: () => _sharePromo(p, slug, l),
                      ),
                      IconButton(
                        tooltip: l?.tr('common_delete') ?? 'Supprimer',
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 19,
                          color: AppColors.redFg,
                        ),
                        onPressed: () => onPromoDelete(p.id),
                      ),
                    ],
                  )
          : null,
      cells: (p) {
        final isExpired = p.isExpired;
        final tone = _promoTone(p.type);
        final pct = p.discountPercent;
        final hasDiscount = pct != null && pct > 0;
        final forClient =
            p.targetedClientId != null && p.targetedClientName != null
            ? (l?.tr('promotions_for_client') ?? 'Pour {name}').replaceAll(
                '{name}',
                p.targetedClientName!,
              )
            : null;
        return [
          // Expired promos can't be re-activated (same as the card).
          if (isExpired)
            const SizedBox.shrink()
          else
            AppToggle(
              value: p.isActive,
              onChanged: (v) => onPromoToggle(p.id, v),
            ),
          Row(
            children: [
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      p.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.body(
                        13.5,
                        w: FontWeight.w700,
                        c: isExpired ? AppColors.textMuted : AppColors.greenDeep,
                      ),
                    ),
                    if (forClient != null)
                      Text(
                        forClient,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.body(
                          12,
                          w: FontWeight.w600,
                          c: AppColors.green,
                        ),
                      ),
                  ],
                ),
              ),
              if (p.isAiGenerated) ...[
                const SizedBox(width: 6),
                Pill(
                  l?.tr('promotions_badge_ai') ?? '⚡',
                  bg: AppColors.greenDark,
                  fg: AppColors.greenMint,
                  height: 22,
                ),
              ],
            ],
          ),
          Row(
            children: [
              IconTile(
                tone.icon,
                bg: isExpired ? AppColors.beige : tone.bg,
                fg: isExpired ? AppColors.textDisabled : tone.fg,
                size: 28,
                radius: 9,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  _typeLabel(l, p.type),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.body(13, w: FontWeight.w600),
                ),
              ),
            ],
          ),
          hasDiscount
              ? Pill(
                  '-${pct.toStringAsFixed(0)}%',
                  bg: isExpired ? AppColors.beige : AppColors.greenSoft,
                  fg: isExpired ? AppColors.textMuted : AppColors.greenOk,
                )
              : Text('—', style: muted),
          p.promoCode != null && p.promoCode!.isNotEmpty
              ? Container(
                  height: 24,
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.cream,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Text(
                    p.promoCode!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body(
                      11.5,
                      w: FontWeight.w800,
                    ).copyWith(letterSpacing: 1.2),
                  ),
                )
              : Text('—', style: muted),
          // Rule-based AI promos have no per-instance expiry.
          if (isExpired)
            Pill(
              l?.tr('promotions_badge_expired') ?? 'Expirée',
              bg: AppColors.beige,
              fg: AppColors.textMuted,
            )
          else if (p.expiresAt != null && !p.isAiRuleBased)
            Text(
              '${p.expiresAt!.day}/${p.expiresAt!.month}/${p.expiresAt!.year}',
              style: AppText.body(13, w: FontWeight.w600),
            )
          else
            Text('—', style: muted),
          // Redemption counter: only meaningful for rule-based AI promos.
          if (p.isAiRuleBased)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.people_outline_rounded,
                  size: 15,
                  color: AppColors.green,
                ),
                const SizedBox(width: 5),
                Text(
                  '${p.redemptionCount}',
                  style: AppText.body(
                    13,
                    w: FontWeight.w700,
                    c: AppColors.green,
                  ),
                ),
              ],
            )
          else
            const SizedBox.shrink(),
        ];
      },
    );
  }
}

class _PromoTile extends StatelessWidget {
  const _PromoTile({
    required this.promo,
    required this.onToggle,
    required this.onDelete,
    this.slug,
  });
  final PromotionModel promo;
  final ValueChanged<bool> onToggle;
  final VoidCallback onDelete;
  final String? slug;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final isExpired = promo.isExpired;
    final tone = _promoTone(promo.type);

    final pct = promo.discountPercent;
    final hasDiscount = pct != null && pct > 0;
    // Hide the code chip when the title IS the code (common case for
    // owners who reuse the code as the promo's display name).
    final codeIsRedundant =
        promo.promoCode != null &&
        promo.promoCode!.trim().toLowerCase() ==
            promo.title.trim().toLowerCase();

    final pills = <Widget>[
      if (promo.isAiGenerated)
        Pill(
          l?.tr('promotions_badge_ai') ?? '⚡',
          bg: AppColors.greenDark,
          fg: AppColors.greenMint,
        ),
      if (isExpired)
        Pill(
          l?.tr('promotions_badge_expired') ?? 'Expirée',
          bg: AppColors.beige,
          fg: AppColors.textMuted,
        )
      else if (hasDiscount)
        Pill(
          '-${pct.toStringAsFixed(0)}%',
          bg: AppColors.greenSoft,
          fg: AppColors.greenOk,
        ),
      if (promo.promoCode != null && !codeIsRedundant)
        Container(
          height: 24,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.cream,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.border),
          ),
          child: Text(
            promo.promoCode!,
            style: AppText.body(
              11.5,
              w: FontWeight.w800,
            ).copyWith(letterSpacing: 1.2),
          ),
        ),
    ];

    String? subtitle;
    IconData? subtitleIcon;
    if (promo.isAiRuleBased) {
      // Rule-based AI promo (1 doc per aiReason, applies to every eligible
      // client). The per-instance description / client name / expiry don't
      // make sense here — show a redemption counter instead. Backend
      // increments `redemptionCount` atomically at each redemption.
      final n = promo.redemptionCount;
      subtitleIcon = Icons.people_outline_rounded;
      if (n == 0) {
        subtitle =
            l?.tr('promotions_ai_no_redemptions') ??
            'Aucune utilisation pour le moment';
      } else {
        // FR/EN/ES split on n==1; AR's plural rules are richer but the
        // _other variant is OK for 2+ in this UX (avoids dual/few/many).
        final key = n == 1
            ? 'promotions_ai_redemption_count_one'
            : 'promotions_ai_redemption_count_other';
        final fallback = n == 1
            ? '1 personne a profité de cette offre'
            : '$n personnes ont profité de cette offre';
        subtitle = (l?.tr(key) ?? fallback).replaceAll('{n}', '$n');
      }
    } else if (promo.description.trim().isNotEmpty) {
      // Manual promos: show ONLY the start of the description (1 line).
      subtitle = promo.description;
    }

    return AppCard(
      padding: const EdgeInsets.all(14),
      color: isExpired ? AppColors.beige : AppColors.white,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconTile(
                tone.icon,
                bg: isExpired ? AppColors.white : tone.bg,
                fg: isExpired ? AppColors.textDisabled : tone.fg,
                size: 40,
                radius: 13,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        // Active/expired status as a small dot.
                        Container(
                          width: 7,
                          height: 7,
                          margin: const EdgeInsetsDirectional.only(end: 7),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: !isExpired && promo.isActive
                                ? AppColors.green
                                : AppColors.textDisabled,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            promo.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.body(
                              14.5,
                              w: FontWeight.w700,
                              c: isExpired
                                  ? AppColors.textMuted
                                  : AppColors.greenDeep,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          if (subtitleIcon != null) ...[
                            Icon(
                              subtitleIcon,
                              size: 13,
                              color: AppColors.green,
                            ),
                            const SizedBox(width: 4),
                          ],
                          Expanded(
                            child: Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: subtitleIcon != null
                                  ? AppText.body(
                                      12,
                                      w: FontWeight.w600,
                                      c: AppColors.green,
                                    )
                                  : AppText.muted(12),
                            ),
                          ),
                        ],
                      ),
                    ],
                    // Show "Pour {name}" only when the promo actually targets
                    // ONE specific client (manual targeted, or transitional
                    // old per-client AI doc still in flight). Rule-based AI
                    // promos have `targetedClientId == null`.
                    if (promo.targetedClientId != null &&
                        promo.targetedClientName != null) ...[
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          const Icon(
                            Icons.person_outline_rounded,
                            size: 13,
                            color: AppColors.green,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              (l?.tr('promotions_for_client') ?? 'Pour {name}')
                                  .replaceAll(
                                    '{name}',
                                    promo.targetedClientName!,
                                  ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.body(
                                12,
                                w: FontWeight.w600,
                                c: AppColors.green,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    // Rule-based AI promos have no per-instance expiry (they
                    // stay live as long as the rule is enabled). Old
                    // per-client AI docs still carry a +7d expiry — show it
                    // for those, hide for rule-based.
                    if (promo.expiresAt != null &&
                        !isExpired &&
                        !promo.isAiRuleBased) ...[
                      const SizedBox(height: 3),
                      Text(
                        (l?.tr('promotions_expiry_label') ?? 'Expire le {date}')
                            .replaceAll(
                              '{date}',
                              '${promo.expiresAt!.day}/${promo.expiresAt!.month}/${promo.expiresAt!.year}',
                            ),
                        style: AppText.muted(11.5),
                      ),
                    ],
                    if (pills.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(spacing: 6, runSpacing: 6, children: pills),
                    ],
                  ],
                ),
              ),
              if (!isExpired) ...[
                const SizedBox(width: 8),
                AppToggle(value: promo.isActive, onChanged: onToggle),
              ],
            ],
          ),
          // Share + delete only for manual promos (AI promos are managed by
          // the Smart Discounts rules).
          if (!promo.isAiGenerated) ...[
            const Divider(height: 22, color: AppColors.divider),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                SoftButton(
                  l?.tr('promotions_share') ?? 'Partager',
                  icon: Icons.ios_share_rounded,
                  height: 36,
                  expand: false,
                  onTap: () => _sharePromo(promo, slug, l),
                ),
                const SizedBox(width: 6),
                DangerButton(
                  l?.tr('common_delete') ?? 'Supprimer',
                  icon: Icons.delete_outline_rounded,
                  height: 36,
                  expand: false,
                  onTap: onDelete,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _EmptyPromos extends StatelessWidget {
  const _EmptyPromos({required this.onAdd});
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AppCard(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
      child: Column(
        children: [
          EmptyState(
            icon: Icons.local_offer_outlined,
            title: l?.tr('promotions_empty_title') ?? 'Aucune promotion créée',
            text:
                l?.tr('promotions_empty_subtitle') ??
                'Créez des offres attractives pour fidéliser\nvos clients et attirer de nouvelles réservations.',
            boxed: false,
          ),
          PrimaryButton(
            l?.tr('promotions_empty_button') ?? 'Créer une promotion',
            icon: Icons.add_rounded,
            height: 48,
            expand: false,
            onTap: onAdd,
          ),
        ],
      ),
    );
  }
}

// ── Shared form widgets ──────────────────────────────────────────────────────

/// Title + subtitle + value chip, slider below (loyalty & smart-discount
/// config forms).
class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.title,
    required this.subtitle,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    this.divisions,
    required this.onChanged,
  });
  final String title;
  final String subtitle;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppText.body(14, w: FontWeight.w700)),
                  Text(subtitle, style: AppText.muted(12)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Pill(
              valueLabel,
              bg: AppColors.greenSoft,
              fg: AppColors.greenOk,
              height: 28,
            ),
          ],
        ),
        SliderTheme(
          data: SliderThemeData(
            activeTrackColor: AppColors.green,
            inactiveTrackColor: AppColors.greenLight,
            thumbColor: AppColors.green,
            overlayColor: AppColors.green.withValues(alpha: 0.1),
            trackHeight: 4,
          ),
          child: Slider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

/// Title + subtitle on the left, toggle on the right.
class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: AppText.body(14, w: FontWeight.w700)),
            Text(subtitle, style: AppText.muted(12)),
          ],
        ),
      ),
      const SizedBox(width: 8),
      AppToggle(value: value, onChanged: onChanged),
    ],
  );
}

/// Settings card header : icon tile + title/subtitle + trailing (toggle or spinner).
class _SettingHeader extends StatelessWidget {
  const _SettingHeader({
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    required this.title,
    required this.subtitle,
    required this.trailing,
  });
  final IconData icon;
  final Color iconBg, iconFg;
  final String title, subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      IconTile(icon, bg: iconBg, fg: iconFg, size: 40, radius: 13),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: AppText.body(15, w: FontWeight.w700)),
            Text(subtitle, style: AppText.muted(12.5)),
          ],
        ),
      ),
      const SizedBox(width: 8),
      trailing,
    ],
  );
}

const Widget _smallSpinner = SizedBox(
  width: 22,
  height: 22,
  child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.green),
);

// ── Google Review Reward Section ─────────────────────────────────────────────

/// Normalise un lien d'avis Google. Accepte un lien d'avis direct OU un lien
/// Google Maps (repli pour les owners qui ne savent pas récupérer le direct).
/// Seule transformation gratuite : un lien `g.page/r/...` sans le suffixe
/// `/review` est complété pour ouvrir directement le formulaire d'étoiles.
/// Les liens Maps (maps.app.goo.gl / google.com/maps) et
/// `writereview?placeid=` passent inchangés. Doit rester aligné avec
/// `_normalizeGoogleReviewUrl` côté serveur (botTools.ts).
String _normalizeGoogleReviewUrl(String raw) {
  var url = raw.trim();
  if (url.isEmpty) return url;
  final lower = url.toLowerCase();
  if (lower.contains('g.page/r/') && !lower.contains('/review')) {
    url = '${url.replaceAll(RegExp(r'/+$'), '')}/review';
  }
  return url;
}

class _GoogleReviewSection extends StatefulWidget {
  const _GoogleReviewSection({
    required this.salonId,
    required this.config,
    required this.enabled,
  });
  final String salonId;
  final Map<String, dynamic> config;
  final bool enabled;

  @override
  State<_GoogleReviewSection> createState() => _GoogleReviewSectionState();
}

class _GoogleReviewSectionState extends State<_GoogleReviewSection> {
  void _showLinkHelp(BuildContext ctx) {
    final l = AppLocalizations.of(context);
    showDialog(
      context: ctx,
      builder: (dCtx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l?.tr('promotions_google_review_how_to_link') ??
                      'Comment obtenir le lien ?',
                  style: AppText.title(20),
                ),
                const SizedBox(height: 10),
                Flexible(
                  child: SingleChildScrollView(
                    child: Text(
                      l?.tr('promotions_google_review_how_to_link_body') ??
                          '⭐ Idéal — lien d\'avis direct (le client note tout de suite) :\n'
                              '1. Ouvrez votre profil Google Business\n'
                              '2. « Demandez des avis » → copiez le lien (format https://g.page/r/...)\n\n'
                              'Pas sûr ? Collez simplement votre lien Google Maps :\n'
                              '1. Ouvrez Google Maps → cherchez votre salon\n'
                              '2. « Partager » → copiez le lien (https://maps.app.goo.gl/...)\n\n'
                              'Les deux fonctionnent — le lien direct rapporte plus d\'avis.',
                      style: AppText.body(13.5, h: 1.5),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                PrimaryButton(
                  l?.tr('common_ok') ?? 'OK',
                  height: 48,
                  onTap: () => Navigator.pop(dCtx),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showSettingsDialog({bool forceEnable = false}) {
    final l = AppLocalizations.of(context);
    final percentCtrl = TextEditingController(
      text: '${widget.config['discountPercent'] ?? 10}',
    );
    final mapsUrlCtrl = TextEditingController(
      text: widget.config['googleMapsUrl'] ?? '',
    );
    bool saving = false;
    // Inline error — SnackBars render under a modal bottom sheet.
    String? error;

    showAdaptiveSheet(
      context,
      title:
          l?.tr('promotions_google_review_settings') ??
          'Paramètres de la récompense',
      heightFactor: .7,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppField(
              label:
                  l?.tr('promotions_google_review_discount') ??
                  'Réduction offerte (%)',
              controller: percentCtrl,
              keyboard: TextInputType.number,
              hint: l?.tr('promotions_review_discount_hint') ?? 'Ex : 10',
              fill: AppColors.cream,
              suffix: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  '%',
                  style: AppText.body(
                    14.5,
                    w: FontWeight.w700,
                    c: AppColors.textMuted,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            AppField(
              label:
                  l?.tr('promotions_google_review_maps_url') ??
                  'Lien d\'avis Google ou Maps',
              trailingLabel: GestureDetector(
                onTap: () => _showLinkHelp(ctx),
                child: const Icon(
                  Icons.help_outline_rounded,
                  size: 18,
                  color: AppColors.textMuted,
                ),
              ),
              controller: mapsUrlCtrl,
              icon: Icons.link_rounded,
              hint: 'https://g.page/r/... ou https://maps.app.goo.gl/...',
              keyboard: TextInputType.url,
              fill: AppColors.cream,
            ),
            if (error != null) ...[
              const SizedBox(height: 12),
              InfoBox(
                text: error!,
                icon: Icons.error_outline_rounded,
                bg: AppColors.redBg,
                fg: AppColors.redFg,
              ),
            ],
            const SizedBox(height: 20),
            saving
                ? const SizedBox(
                    height: 54,
                    child: Center(child: _smallSpinner),
                  )
                : PrimaryButton(
                    l?.tr('common_save') ?? 'Enregistrer',
                    onTap: () async {
                      final percent =
                          int.tryParse(percentCtrl.text.trim()) ?? 10;
                      final mapsUrl = _normalizeGoogleReviewUrl(
                        mapsUrlCtrl.text,
                      );
                      if (percent <= 0 || percent > 100) return;
                      if (forceEnable && mapsUrl.isEmpty) {
                        setDlgState(
                          () => error =
                              l?.tr('promotions_google_review_url_required') ??
                              'Merci d\'entrer votre lien d\'avis ou Google Maps pour activer la récompense.',
                        );
                        return;
                      }
                      setDlgState(() {
                        saving = true;
                        error = null;
                      });
                      final newConfig = {
                        'enabled': forceEnable ? true : widget.enabled,
                        'discountPercent': percent,
                        'googleMapsUrl': mapsUrl,
                      };
                      try {
                        await _db.updateGoogleReviewReward(
                          widget.salonId,
                          newConfig,
                        );
                        if (ctx.mounted) Navigator.pop(ctx);
                      } catch (_) {
                        // Spinner used to stay stuck on a failed write.
                        if (ctx.mounted) {
                          setDlgState(() {
                            saving = false;
                            error =
                                l?.tr('common_save_error') ??
                                'Enregistrement impossible. Réessayez.';
                          });
                        }
                      }
                    },
                  ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleEnabled(bool value) async {
    if (value) {
      // Activation → ouvrir directement la popup des paramètres.
      // Le save du dialog fera enabled=true (via forceEnable).
      _showSettingsDialog(forceEnable: true);
    } else {
      // Désactivation → save direct.
      final newConfig = Map<String, dynamic>.from(widget.config);
      newConfig['enabled'] = false;
      await _db.updateGoogleReviewReward(widget.salonId, newConfig);
    }
  }

  Future<void> _validateReward(ReviewRewardModel reward) async {
    final percent = widget.config['discountPercent'] ?? 10;
    // Letters of the name only, bounded on the CLEANED string (the old
    // substring used the raw length and threw on names like "Al B"), plus
    // a random suffix so codes aren't guessable (AVISMARI10).
    final letters = reward.clientName.toUpperCase().replaceAll(
      RegExp(r'[^A-Z]'),
      '',
    );
    final prefix = letters.length > 4 ? letters.substring(0, 4) : letters;
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rnd = Random.secure();
    final suffix = List.generate(
      3,
      (_) => alphabet[rnd.nextInt(alphabet.length)],
    ).join();
    final code = 'AVIS$prefix$percent$suffix';
    await _db.validateReviewReward(reward.id, code);
    if (mounted) {
      showToast(
        context,
        (AppLocalizations.of(context)?.tr('promotions_review_code_sent') ??
                'Code « {code} » envoyé à {name}')
            .replaceAll('{code}', code)
            .replaceAll('{name}', reward.clientName),
      );
    }
  }

  Future<void> _rejectReward(ReviewRewardModel reward) async {
    final l = AppLocalizations.of(context);
    final confirmed = await showConfirm(
      context,
      icon: Icons.block_rounded,
      title: l?.tr('promotions_review_reject_title') ?? 'Refuser cet avis ?',
      text:
          (l?.tr('promotions_review_reject_body') ??
                  'La demande de {name} sera refusée, aucun code promo ne sera envoyé.')
              .replaceAll('{name}', reward.clientName),
      confirm: l?.tr('promotions_review_reject') ?? 'Refuser',
      cancel: l?.tr('common_cancel') ?? 'Annuler',
    );
    if (confirmed) {
      await _db.rejectReviewReward(reward.id);
    }
  }

  /// Large-screen table of the pending review rewards (same actions as
  /// [_ReviewRewardTile]).
  Widget _reviewsTable(
    AppLocalizations? l,
    List<ReviewRewardModel> rewards,
    String mapsUrl,
  ) {
    return DeskTable<ReviewRewardModel>(
      shrinkWrap: true,
      rows: rewards,
      columns: [
        DeskCol(l?.tr('promotions_col_date') ?? 'Date', flex: 10),
        DeskCol(l?.tr('appt_col_client') ?? 'Client', flex: 20),
        DeskCol(
          l?.tr('promotions_col_reward') ?? 'Réduction à offrir',
          flex: 14,
        ),
        const DeskCol('', flex: 16),
        const DeskCol('', flex: 20, alignEnd: true),
      ],
      cells: (r) => [
        Text(
          '${r.createdAt.day}/${r.createdAt.month}/${r.createdAt.year}',
          style: AppText.body(13, w: FontWeight.w600),
        ),
        Row(
          children: [
            Avatar(r.clientName, size: 34),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                r.clientName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.body(13.5, w: FontWeight.w700),
              ),
            ),
          ],
        ),
        Pill(
          '-${r.discountPercent}%',
          bg: AppColors.greenSoft,
          fg: AppColors.greenOk,
        ),
        if (mapsUrl.isNotEmpty)
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () async {
              final url = Uri.parse(mapsUrl);
              if (await canLaunchUrl(url)) {
                await launchUrl(url, mode: LaunchMode.externalApplication);
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.open_in_new_rounded,
                    size: 15,
                    color: AppColors.green,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      l?.tr('promotions_review_view_google') ??
                          'Voir les avis Google',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.body(
                        13,
                        w: FontWeight.w700,
                        c: AppColors.green,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          const SizedBox.shrink(),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          alignment: WrapAlignment.end,
          children: [
            DangerButton(
              l?.tr('promotions_review_reject') ?? 'Refuser',
              height: 36,
              expand: false,
              onTap: () => _rejectReward(r),
            ),
            PrimaryButton(
              l?.tr('promotions_review_validate') ?? 'Valider',
              icon: Icons.check_rounded,
              height: 36,
              expand: false,
              onTap: () => _validateReward(r),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final percent = widget.config['discountPercent'] ?? 10;
    final mapsUrl = (widget.config['googleMapsUrl'] ?? '') as String;

    final configCard = AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SettingHeader(
            icon: Icons.star_rounded,
            iconBg: AppColors.goldBg,
            iconFg: AppColors.goldFg,
            title:
                l?.tr('promo_google_title') ??
                'Offrir une réduction pour un avis Google',
            subtitle: widget.enabled
                ? '$percent% ${l?.tr('promo_google_active') ?? 'de réduction à la validation'}'
                : (l?.tr('promo_google_inactive') ??
                      'Activez pour récompenser vos clients'),
            trailing: AppToggle(
              value: widget.enabled,
              onChanged: (v) => _toggleEnabled(v),
            ),
          ),
          if (widget.enabled) ...[
            const SizedBox(height: 6),
            KvRow(
              l?.tr('promotions_google_review_discount') ??
                  'Réduction offerte (%)',
              '$percent %',
            ),
            if (mapsUrl.isNotEmpty) ...[
              Container(
                height: 46,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: AppColors.cream,
                  borderRadius: BorderRadius.circular(AppRadius.field),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.link_rounded,
                      size: 18,
                      color: AppColors.textMuted,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        mapsUrl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.body(13.5, w: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            SoftButton(
              l?.tr('promotions_settings') ?? 'Paramètres',
              icon: Icons.tune_rounded,
              height: 44,
              onTap: _showSettingsDialog,
            ),
          ],
        ],
      ),
    );

    final steps = [
      l?.tr('promotions_google_review_step1') ??
          'Après un RDV terminé, le client reçoit une invitation à laisser un avis Google.',
      l?.tr('promotions_google_review_step2') ??
          'Il tape "J\'ai laissé mon avis" dans l\'app — une demande de validation vous est envoyée.',
      l?.tr('promotions_google_review_step3') ??
          'Vous vérifiez l\'avis sur Google Maps, puis validez dans l\'app.',
      l?.tr('promotions_google_review_step4') ??
          'Le client reçoit automatiquement son code promo de réduction.',
    ];

    final howCard = AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(
            l?.tr('promotions_google_review_how') ?? 'Comment ça fonctionne ?',
          ),
          for (var i = 0; i < steps.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: AppColors.greenSoft,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '${i + 1}',
                      style: AppText.body(
                        13,
                        w: FontWeight.w800,
                        c: AppColors.greenOk,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(steps[i], style: AppText.body(13.5, h: 1.4)),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ResponsiveGrid(gap: 12, children: [configCard, howCard]),

        // Pending review rewards list
        if (widget.enabled)
          // Même flux que le compteur des tâches (pendingRewardsCountProvider).
          Consumer(
            builder: (context, ref, _) {
              final rewards =
                  ref.watch(pendingReviewRewardsProvider).valueOrNull ??
                      const <ReviewRewardModel>[];
              if (rewards.isEmpty) return const SizedBox.shrink();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 4),
                  SectionLabel(
                    l?.tr('promotions_review_pending_title') ??
                        'Avis en attente de validation',
                    count: rewards.length,
                  ),
                  const SizedBox(height: 6),
                  if (isWideLayout(context))
                    _reviewsTable(l, rewards, mapsUrl)
                  else
                  ResponsiveGrid(
                    gap: 10,
                    children: [
                      for (final r in rewards)
                        _ReviewRewardTile(
                          reward: r,
                          googleMapsUrl: mapsUrl,
                          onValidate: () => _validateReward(r),
                          onReject: () => _rejectReward(r),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
      ],
    );
  }
}

class _ReviewRewardTile extends StatelessWidget {
  const _ReviewRewardTile({
    required this.reward,
    required this.googleMapsUrl,
    required this.onValidate,
    required this.onReject,
  });
  final ReviewRewardModel reward;
  final String googleMapsUrl;
  final VoidCallback onValidate;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final date =
        '${reward.createdAt.day}/${reward.createdAt.month}/${reward.createdAt.year}';
    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Avatar(reward.clientName, size: 44),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      reward.clientName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.body(14.5, w: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$date · ${(l?.tr('promotions_review_discount_to_offer') ?? '{percent}% de réduction à offrir').replaceAll('{percent}', '${reward.discountPercent}')}',
                      style: AppText.muted(12),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (googleMapsUrl.isNotEmpty)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () async {
                  final url = Uri.parse(googleMapsUrl);
                  if (await canLaunchUrl(url)) {
                    await launchUrl(url, mode: LaunchMode.externalApplication);
                  }
                },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: AppSpace.minTouch,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.open_in_new_rounded,
                        size: 15,
                        color: AppColors.green,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        l?.tr('promotions_review_view_google') ??
                            'Voir les avis Google',
                        style: AppText.body(
                          13.5,
                          w: FontWeight.w700,
                          c: AppColors.green,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: DangerButton(
                  l?.tr('promotions_review_reject') ?? 'Refuser',
                  height: 42,
                  onTap: onReject,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: PrimaryButton(
                  l?.tr('promotions_review_validate') ?? 'Valider',
                  icon: Icons.check_rounded,
                  height: 42,
                  onTap: onValidate,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Reward Points Toggle ─────────────────────────────────────────────────────

class _RewardToggle extends StatefulWidget {
  const _RewardToggle({required this.salon});
  final SalonModel salon;

  @override
  State<_RewardToggle> createState() => _RewardToggleState();
}

class _RewardToggleState extends State<_RewardToggle> {
  late bool _enabled;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _enabled = widget.salon.rewardPointsEnabled;
  }

  Future<void> _toggle(bool value) async {
    setState(() {
      _enabled = value;
      _saving = true;
    });
    try {
      await DatabaseService().updateSalonField(
        widget.salon.id,
        'rewardPointsEnabled',
        value,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _enabled = !value);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${AppLocalizations.of(context)?.tr('common_error_short') ?? 'Erreur'} : $e',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openConfigDialog() async {
    final l = AppLocalizations.of(context);
    final saved = await showAdaptiveSheet<Map<String, dynamic>>(
      context,
      title: l?.tr('promo_loyalty_dialog_title') ?? 'Configurer la fidélité',
      heightFactor: .7,
      builder: (_) => _LoyaltyConfigDialog(initial: widget.salon.loyaltyConfig),
    );
    if (saved == null || !mounted) return;
    try {
      await DatabaseService().updateSalonField(
        widget.salon.id,
        'loyaltyConfig',
        saved,
      );
      if (!mounted) return;
      showToast(
        context,
        AppLocalizations.of(context)?.tr('promo_loyalty_config_saved') ??
            'Paramètres enregistrés',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${AppLocalizations.of(context)?.tr('common_error_short') ?? 'Erreur'} : $e',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    // Read-only summary of the current config — same defaults as the
    // config form (cashback 5 %, 30 days).
    final cfg = widget.salon.loyaltyConfig;
    final cashback = (cfg['cashbackPercent'] as num?)?.toInt() ?? 5;
    final expDays = (cfg['expirationDays'] as num?)?.toInt() ?? 30;
    final neverExpire = cfg['pointsNeverExpire'] == true;
    final expLabel = neverExpire
        ? (l?.tr('promo_loyalty_never_expire') ?? 'Aucune expiration')
        : (l?.tr('promo_loyalty_weeks_days') ?? '{weeks} sem · {days} j')
              .replaceAll('{weeks}', '${expDays ~/ 7}')
              .replaceAll('{days}', '$expDays');

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SettingHeader(
            icon: Icons.star_outline_rounded,
            iconBg: AppColors.goldBg,
            iconFg: AppColors.goldFg,
            title: l?.tr('promo_loyalty_title') ?? 'Points de fidélité',
            subtitle: _enabled
                ? (l?.tr('promo_loyalty_active') ??
                      'Les clients cumulent des points')
                : (l?.tr('promo_loyalty_inactive') ?? 'Système désactivé'),
            trailing: _saving
                ? _smallSpinner
                : AppToggle(value: _enabled, onChanged: _toggle),
          ),
          if (_enabled) ...[
            const SizedBox(height: 6),
            KvRow(
              l?.tr('promo_loyalty_cashback_label') ??
                  'Pourcentage de cashback',
              '$cashback %',
            ),
            KvRow(
              l?.tr('promo_loyalty_expiration_label') ?? 'Durée de validité',
              expLabel,
            ),
            const SizedBox(height: 8),
            SoftButton(
              l?.tr('promo_loyalty_configure') ?? 'Configurer les paramètres',
              icon: Icons.tune_rounded,
              height: 44,
              onTap: _openConfigDialog,
            ),
          ],
        ],
      ),
    );
  }
}

// ── Loyalty config form ─────────────────────────────────────────────
//
// Two settings, both non-retroactive (the `onAppointmentStatusChanged`
// CF freezes the cashback% + expiresAt at completion time, so existing
// points keep their original values when the owner edits these).
//
//   • Cashback % — slider 1..20, default 5
//   • Expiration — slider 7..182 days, step 7 (1..26 weeks). A toggle
//     "Aucune expiration" hides the slider; when on we persist
//     `pointsNeverExpire: true` and the CF stamps `expiresAt` at year
//     2999 so the existing `where(expiresAt > now)` queries keep working
//     without changes.
//
// Shown through showAdaptiveSheet; pops the new config map on save.

class _LoyaltyConfigDialog extends StatefulWidget {
  const _LoyaltyConfigDialog({required this.initial});
  final Map<String, dynamic> initial;

  @override
  State<_LoyaltyConfigDialog> createState() => _LoyaltyConfigDialogState();
}

class _LoyaltyConfigDialogState extends State<_LoyaltyConfigDialog> {
  static const _expMin = 7; // days
  static const _expMax = 182; // ≈ 6 months
  static const _expStep = 7;

  late int _cashbackPercent;
  late int _expirationDays;
  late bool _neverExpire;

  @override
  void initState() {
    super.initState();
    final v = widget.initial;
    final cb = (v['cashbackPercent'] as num?)?.toInt() ?? 5;
    _cashbackPercent = cb.clamp(1, 20);
    final exp = (v['expirationDays'] as num?)?.toInt() ?? 30;
    // Snap to nearest multiple of 7 inside [_expMin, _expMax].
    var snapped = ((exp / _expStep).round()) * _expStep;
    if (snapped < _expMin) snapped = _expMin;
    if (snapped > _expMax) snapped = _expMax;
    _expirationDays = snapped;
    _neverExpire = v['pointsNeverExpire'] == true;
  }

  String _weeksLabel(AppLocalizations? l, int days) {
    final weeks = days ~/ 7;
    final tmpl = l?.tr('promo_loyalty_weeks_days') ?? '{weeks} sem · {days} j';
    return tmpl.replaceAll('{weeks}', '$weeks').replaceAll('{days}', '$days');
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SliderRow(
          title:
              l?.tr('promo_loyalty_cashback_label') ??
              'Pourcentage de cashback',
          subtitle:
              l?.tr('promo_loyalty_cashback_hint') ?? 'Crédité au RDV terminé',
          valueLabel: '$_cashbackPercent%',
          value: _cashbackPercent.toDouble(),
          min: 1,
          max: 20,
          divisions: 19,
          onChanged: (v) => setState(() => _cashbackPercent = v.round()),
        ),
        const Divider(height: 24, color: AppColors.divider),
        _ToggleRow(
          title: l?.tr('promo_loyalty_never_expire') ?? 'Aucune expiration',
          subtitle:
              l?.tr('promo_loyalty_never_expire_hint') ??
              'Les points ne périment jamais',
          value: _neverExpire,
          onChanged: (v) => setState(() => _neverExpire = v),
        ),
        if (!_neverExpire) ...[
          const SizedBox(height: 14),
          _SliderRow(
            title:
                l?.tr('promo_loyalty_expiration_label') ?? 'Durée de validité',
            subtitle:
                l?.tr('promo_loyalty_expiration_hint') ??
                'Au-delà, les points sont annulés',
            valueLabel: _weeksLabel(l, _expirationDays),
            value: _expirationDays.toDouble(),
            min: _expMin.toDouble(),
            max: _expMax.toDouble(),
            divisions: (_expMax - _expMin) ~/ _expStep,
            onChanged: (v) {
              final snapped = ((v / _expStep).round()) * _expStep;
              setState(() => _expirationDays = snapped);
            },
          ),
        ],
        const SizedBox(height: 12),
        InfoBox(
          text:
              l?.tr('promo_loyalty_non_retroactive') ??
              'Les changements ne s\'appliquent qu\'aux nouveaux RDV. Les points déjà crédités gardent leur % et leur date d\'expiration.',
        ),
        const SizedBox(height: 20),
        PrimaryButton(
          l?.tr('common_save') ?? 'Enregistrer',
          onTap: () => Navigator.pop<Map<String, dynamic>>(context, {
            'cashbackPercent': _cashbackPercent,
            'expirationDays': _expirationDays,
            'pointsNeverExpire': _neverExpire,
          }),
        ),
      ],
    );
  }
}

// ── AI Auto-Promotions Toggle ────────────────────────────────────────────────

class _AiPromoToggle extends StatefulWidget {
  const _AiPromoToggle({required this.salon});
  final SalonModel salon;

  @override
  State<_AiPromoToggle> createState() => _AiPromoToggleState();
}

class _AiPromoToggleState extends State<_AiPromoToggle> {
  late bool _enabled;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _enabled = widget.salon.aiPromosEnabled;
  }

  Future<void> _toggle(bool value) async {
    final l = AppLocalizations.of(context);
    if (value) {
      final confirmed = await showConfirm(
        context,
        icon: Icons.auto_awesome,
        tone: AppColors.green,
        toneBg: AppColors.greenSoft,
        title: l?.tr('promo_ai_title') ?? 'Réductions intelligentes',
        text:
            l?.tr('promo_ai_dialog_body') ??
            'L\'IA analysera vos clients chaque jour et créera des promotions ciblées :\n\n'
                '• Meilleur client du mois\n'
                '• Client absent depuis longtemps\n'
                '• Client fidèle\n\n'
                'Les promotions sont envoyées par notification push. '
                'Vous pouvez personnaliser les pourcentages depuis les paramètres.',
        confirm: l?.tr('promotions_ai_activate') ?? 'Activer',
        cancel: l?.tr('common_cancel') ?? 'Annuler',
      );
      if (!confirmed) return;
    }

    setState(() {
      _enabled = value;
      _saving = true;
    });
    try {
      await DatabaseService().updateSalonField(
        widget.salon.id,
        'aiPromosEnabled',
        value,
      );
      // Cascade isActive on existing AI rule docs so the section above
      // (Promotions IA cards) reflects the master state immediately.
      // Without this, flipping the master OFF leaves the 4 rule cards
      // showing "Active" until the next sync cron pass.
      await DatabaseService().setAiPromotionsActive(widget.salon.id, value);
      // When flipping ON, also trigger the on-demand sync — covers the
      // first-time-enable case where no AI rule docs exist yet (cascade
      // alone wouldn't create them; we'd have to wait for the daily
      // 08:00 Paris cron).
      if (value) {
        try {
          await FirebaseFunctions.instance
              .httpsCallable('syncAiPromosNow')
              .call();
        } catch (_) {
          // Non-fatal — daily cron will catch up.
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _enabled = !value);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${AppLocalizations.of(context)?.tr('common_error_short') ?? 'Erreur'} : $e',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _showConfigDialog() async {
    final l = AppLocalizations.of(context);
    final config = Map<String, dynamic>.from(widget.salon.aiPromoConfig);
    int topPercent = config['topClientPercent'] ?? 30;
    int winBackPercent = config['winBackPercent'] ?? 20;
    int winBackWeeks = config['winBackWeeks'] ?? 3;
    int loyalPercent = config['loyalPercent'] ?? 15;
    int loyalMinVisits = config['loyalMinVisits'] ?? 10;
    bool birthdayEnabled = config['birthdayEnabled'] ?? true;
    int birthdayPercent = config['birthdayPercent'] ?? 20;

    Widget row(
      String title,
      String subtitle,
      String valueLabel,
      int value,
      int min,
      int max,
      ValueChanged<int> onChanged,
    ) => _SliderRow(
      title: title,
      subtitle: subtitle,
      valueLabel: valueLabel,
      value: value.toDouble(),
      min: min.toDouble(),
      max: max.toDouble(),
      divisions: max - min,
      onChanged: (v) => onChanged(v.round()),
    );

    final saved = await showAdaptiveSheet<bool>(
      context,
      title:
          l?.tr('promotions_ai_config_title') ??
          'Configurer les Réductions intelligentes',
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            row(
              l?.tr('promo_ai_best_client') ?? 'Meilleur client',
              l?.tr('promotions_ai_best_client_hint') ??
                  'Réduction pour le top client du mois',
              '$topPercent%',
              topPercent,
              5,
              50,
              (v) => setDialogState(() => topPercent = v),
            ),
            const Divider(height: 24, color: AppColors.divider),
            row(
              l?.tr('promo_ai_absent_client') ?? 'Client absent',
              l?.tr('promotions_ai_absent_hint') ??
                  'Réduction pour récupérer un client',
              '$winBackPercent%',
              winBackPercent,
              5,
              50,
              (v) => setDialogState(() => winBackPercent = v),
            ),
            const SizedBox(height: 8),
            row(
              l?.tr('promotions_ai_absent_weeks') ?? 'Semaines d\'absence',
              l?.tr('promotions_ai_absent_weeks_hint') ??
                  'Après combien de semaines ?',
              (l?.tr('promotions_ai_weeks_value') ?? '{n} sem.').replaceAll(
                '{n}',
                '$winBackWeeks',
              ),
              winBackWeeks,
              2,
              8,
              (v) => setDialogState(() => winBackWeeks = v),
            ),
            const Divider(height: 24, color: AppColors.divider),
            row(
              l?.tr('promo_ai_loyal_client') ?? 'Client fidèle',
              l?.tr('promotions_ai_loyal_hint') ?? 'Réduction de remerciement',
              '$loyalPercent%',
              loyalPercent,
              5,
              50,
              (v) => setDialogState(() => loyalPercent = v),
            ),
            const SizedBox(height: 8),
            row(
              l?.tr('promotions_ai_min_visits') ?? 'Visites minimum',
              l?.tr('promotions_ai_min_visits_hint') ??
                  'Nombre de visites pour être fidèle',
              '$loyalMinVisits',
              loyalMinVisits,
              5,
              30,
              (v) => setDialogState(() => loyalMinVisits = v),
            ),
            const Divider(height: 24, color: AppColors.divider),
            _ToggleRow(
              title:
                  l?.tr('promotions_ai_birthday_title') ?? 'Promo anniversaire',
              subtitle:
                  l?.tr('promotions_ai_birthday_hint') ??
                  'Envoyer un message + offrir une réduction le jour J',
              value: birthdayEnabled,
              onChanged: (v) => setDialogState(() => birthdayEnabled = v),
            ),
            if (birthdayEnabled) ...[
              const SizedBox(height: 14),
              row(
                l?.tr('promotions_ai_birthday_percent') ??
                    'Réduction anniversaire',
                l?.tr('promotions_ai_birthday_percent_hint') ??
                    'Offre envoyée le jour de l\'anniversaire',
                '$birthdayPercent%',
                birthdayPercent,
                5,
                50,
                (v) => setDialogState(() => birthdayPercent = v),
              ),
            ],
            const SizedBox(height: 20),
            PrimaryButton(
              l?.tr('common_save') ?? 'Enregistrer',
              onTap: () {
                config['topClientPercent'] = topPercent;
                config['winBackPercent'] = winBackPercent;
                config['winBackWeeks'] = winBackWeeks;
                config['loyalPercent'] = loyalPercent;
                config['loyalMinVisits'] = loyalMinVisits;
                config['birthdayEnabled'] = birthdayEnabled;
                config['birthdayPercent'] = birthdayPercent;
                Navigator.pop(ctx, true);
              },
            ),
          ],
        ),
      ),
    );

    if (saved == true) {
      try {
        await DatabaseService().updateSalonField(
          widget.salon.id,
          'aiPromoConfig',
          config,
        );
        // Trigger immediate sync of the AI rule promo docs so the new
        // percentages land before the next 08:00 Paris cron pass. CF is
        // a no-op when the master switch is OFF — safe to call always.
        try {
          await FirebaseFunctions.instance
              .httpsCallable('syncAiPromosNow')
              .call();
        } catch (_) {
          // Non-fatal — daily cron will catch up. Don't block the UX.
        }
        if (mounted) {
          showToast(
            context,
            AppLocalizations.of(context)?.tr('promotions_ai_config_saved') ??
                'Configuration IA enregistrée',
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '${AppLocalizations.of(context)?.tr('common_error_short') ?? 'Erreur'} : $e',
              ),
            ),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    // Read-only summary of the current rules — same defaults as the
    // config form.
    final cfg = widget.salon.aiPromoConfig;
    final topPercent = cfg['topClientPercent'] ?? 30;
    final winBackPercent = cfg['winBackPercent'] ?? 20;
    final winBackWeeks = cfg['winBackWeeks'] ?? 3;
    final loyalPercent = cfg['loyalPercent'] ?? 15;
    final loyalMinVisits = cfg['loyalMinVisits'] ?? 10;
    final birthdayEnabled = cfg['birthdayEnabled'] ?? true;
    final birthdayPercent = cfg['birthdayPercent'] ?? 20;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SettingHeader(
            icon: Icons.auto_awesome,
            iconBg: AppColors.greenDark,
            iconFg: AppColors.greenMint,
            title: l?.tr('promo_ai_title') ?? 'Réductions intelligentes',
            subtitle: _enabled
                ? (l?.tr('promo_ai_subtitle_on') ??
                      'Promotions ciblées automatiques')
                : (l?.tr('promo_ai_subtitle_off') ?? 'Désactivé'),
            trailing: _saving
                ? _smallSpinner
                : AppToggle(value: _enabled, onChanged: _toggle),
          ),
          if (_enabled) ...[
            const SizedBox(height: 6),
            KvRow(
              l?.tr('promo_ai_best_client') ?? 'Meilleur client',
              '$topPercent %',
            ),
            KvRow(
              l?.tr('promo_ai_absent_client') ?? 'Client absent',
              (l?.tr('promotions_ai_absent_summary') ??
                      '{percent} % · après {weeks} sem.')
                  .replaceAll('{percent}', '$winBackPercent')
                  .replaceAll('{weeks}', '$winBackWeeks'),
            ),
            KvRow(
              l?.tr('promo_ai_loyal_client') ?? 'Client fidèle',
              (l?.tr('promotions_ai_loyal_summary') ??
                      '{percent} % · dès {visits} visites')
                  .replaceAll('{percent}', '$loyalPercent')
                  .replaceAll('{visits}', '$loyalMinVisits'),
            ),
            KvRow(
              l?.tr('promotions_ai_birthday_title') ?? 'Promo anniversaire',
              birthdayEnabled == true
                  ? '$birthdayPercent %'
                  : (l?.tr('promotions_ai_birthday_off') ?? 'Désactivée'),
            ),
            const SizedBox(height: 8),
            SoftButton(
              l?.tr('promo_ai_configure_percentages') ??
                  'Configurer les pourcentages',
              icon: Icons.tune_rounded,
              height: 44,
              onTap: _showConfigDialog,
            ),
          ],
        ],
      ),
    );
  }
}

/// Multi-select for "Services spécifiques" on the promotion form.
/// Shows a dropdown-style button with the current count + a list expander.
/// Was previously a Wrap of chips that took the full screen width when
/// the salon had many services — moved to an explicit pop-out list per
/// owner request.
class _ServicesMultiSelect extends StatefulWidget {
  final AppLocalizations? l;
  final List<Map<String, dynamic>> services;
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;
  const _ServicesMultiSelect({
    required this.l,
    required this.services,
    required this.selected,
    required this.onChanged,
  });

  @override
  State<_ServicesMultiSelect> createState() => _ServicesMultiSelectState();
}

class _ServicesMultiSelectState extends State<_ServicesMultiSelect> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final count = widget.selected.length;
    final label = count == 0
        ? (widget.l?.tr('promotions_select_services') ??
              'Sélectionner les services')
        : (widget.l?.tr('promotions_selected_services_count') ??
                  '{count} service(s) sélectionné(s)')
              .replaceAll('{count}', '$count');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(AppRadius.field),
          onTap: () => setState(() => _open = !_open),
          child: Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: AppColors.cream,
              borderRadius: BorderRadius.circular(AppRadius.field),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.checklist_rounded,
                  size: 18,
                  color: AppColors.green,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body(
                      14.5,
                      w: FontWeight.w600,
                      c: count > 0
                          ? AppColors.greenDeep
                          : AppColors.textDisabled,
                    ),
                  ),
                ),
                Icon(
                  _open
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  color: AppColors.textMuted,
                ),
              ],
            ),
          ),
        ),
        if (_open) ...[
          const SizedBox(height: 8),
          Container(
            constraints: const BoxConstraints(maxHeight: 240),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(AppRadius.field),
              border: Border.all(color: AppColors.border),
            ),
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: widget.services.length,
              separatorBuilder: (_, _) =>
                  const Divider(height: 1, color: AppColors.divider),
              itemBuilder: (_, i) {
                final s = widget.services[i];
                final name = (s['name'] ?? s['title'] ?? '') as String;
                final isSelected = widget.selected.contains(name);
                return AppCheckbox(
                  value: isSelected,
                  onChanged: (_) {
                    final next = Set<String>.from(widget.selected);
                    if (isSelected) {
                      next.remove(name);
                    } else {
                      next.add(name);
                    }
                    widget.onChanged(next);
                  },
                  label: Text(
                    name,
                    style: AppText.body(14, w: FontWeight.w600),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}
