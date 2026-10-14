import 'dart:io';
import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:video_thumbnail/video_thumbnail.dart' as vt;

import '../services/database_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_constants.dart';
import '../theme/app_theme.dart';
import '../models/team_member_model.dart';
import '../services/app_localizations.dart';
import 'ds/responsive.dart';
import 'ds/ui.dart';
import 'member_avatar.dart';
import 'service_options_tutorial_dialog.dart';
import '../utils/currency_helper.dart';
import '../utils/number_format.dart';
import '../utils/media_compressor.dart';

/// Shared service creation/editing dialog.
///
/// Takes and returns a `Map<String, dynamic>` with keys:
///   name, category, description, price, duration, assignedMembers,
///   isComplex, options
///
/// Used by both owner_salon_screen and owner_onboarding_step4_screen.
class ServiceFormDialog extends StatefulWidget {
  const ServiceFormDialog({
    super.key,
    this.existing,
    this.assignedMembers = const {},
    required this.teamMembers,
    required this.onSave,
    required this.salonId,
    this.salonType = 'femme',
    this.isPremium = false,
    this.galleryStorageUsed = 0,
    this.currency = 'MAD',
  });

  final Map<String, dynamic>? existing;
  final Set<String> assignedMembers;
  final List<TeamMemberModel> teamMembers;
  final void Function(Map<String, dynamic> entry) onSave;
  final String salonId;
  final String salonType; // 'femme' | 'homme' | 'mixte' — filters category list
  final bool isPremium;
  final int galleryStorageUsed;
  final String currency;

  /// Opens [form] full screen on phone, or as a centered dialog
  /// (max 600 px) on tablet. Callers build the form with the same params
  /// as before; only the presentation changes.
  static Future<void> open(BuildContext context, ServiceFormDialog form) {
    if (!isTablet(context)) {
      return Navigator.push(context, MaterialPageRoute(builder: (_) => form));
    }
    return showDialog<void>(
      context: context,
      builder: (ctx) {
        final h = MediaQuery.sizeOf(ctx).height;
        return Dialog(
          insetPadding: const EdgeInsets.all(24),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: SizedBox(
              height: math.min(860.0, h * 0.9),
              // Own messenger so validation snackbars show inside the dialog.
              child: ScaffoldMessenger(child: form),
            ),
          ),
        );
      },
    );
  }

  @override
  State<ServiceFormDialog> createState() => _ServiceFormDialogState();
}

class _ServiceFormDialogState extends State<ServiceFormDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _priceCtrl;
  late final TextEditingController _descCtrl;
  late String _category;
  late int _duration;
  late Set<String> _selectedMembers;
  String? _memberError;
  bool _isComplex = false;
  List<Map<String, dynamic>> _optionSteps = [];

  // Scroll + section key so a validation error (e.g. no employee assigned)
  // can be brought into view after the keyboard is dismissed — otherwise on
  // mobile the keyboard hides the inline error and the owner is confused.
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _memberSectionKey = GlobalKey();

  // ── Online card payment (Stripe Connect) ──
  /// 'none' | 'full' | 'percentage'
  /// (Legacy 'fixed_above' is silently migrated to 'none' on load — the
  /// cart-wide deposit policy lives on the salon doc instead, configured
  /// from the Stripe Connect screen.)
  String _paymentMode = 'none';
  late final TextEditingController _paymentValueCtrl;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?['name'] as String? ?? '');
    _priceCtrl = TextEditingController(
      text: e != null && (e['price'] as num?) != null && (e['price'] as num) > 0
          ? formatDecimal(e['price'] as num)
          : '',
    );
    _descCtrl = TextEditingController(text: e?['description'] as String? ?? '');
    final cats = AppConstants.categoryNamesFor(widget.salonType);
    _category = e?['category'] as String? ?? cats.first;
    if (!cats.contains(_category)) {
      _category = cats.first;
    }
    _duration = e?['duration'] as int? ?? 30;
    _selectedMembers = Set<String>.from(widget.assignedMembers);
    _isComplex = e?['isComplex'] == true;
    if (e?['options'] != null) {
      _optionSteps = List<Map<String, dynamic>>.from(
        (e!['options'] as List).map((o) => Map<String, dynamic>.from(o as Map)),
      );
    }
    final rawMode = (e?['paymentMode'] as String?) ?? 'none';
    _paymentMode = rawMode == 'fixed_above' ? 'none' : rawMode;
    final pv = e?['paymentValue'];
    _paymentValueCtrl = TextEditingController(
      text: pv is num && pv > 0 ? formatDecimal(pv) : '',
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _priceCtrl.dispose();
    _descCtrl.dispose();
    _paymentValueCtrl.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _submit() {
    final l = AppLocalizations.of(context);
    // Dismiss the keyboard first so any validation error below isn't hidden
    // behind it on mobile.
    FocusScope.of(context).unfocus();
    if (_nameCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l?.tr('salon_service_form_name_required') ?? 'Le nom du service est requis')),
      );
      return;
    }
    if (_selectedMembers.isEmpty && widget.teamMembers.isNotEmpty) {
      setState(() => _memberError = l?.tr('salon_service_form_assigned_error') ?? 'Assignez au moins un employé');
      _scrollToMemberError();
      return;
    }
    // Start from the existing service so fields this form doesn't own
    // (visibleTo for private chat services, memberPriority, groupId…) are
    // preserved — rebuilding from scratch made private services public and
    // wiped employee priorities.
    final entry = <String, dynamic>{
      ...?widget.existing,
      'name': _nameCtrl.text.trim(),
      'category': _category,
      'description': _descCtrl.text.trim(),
      'price': parseDecimal(_priceCtrl.text) ?? 0.0,
      'duration': _duration,
      'assignedMembers': _selectedMembers.toList(),
      'isComplex': _isComplex,
      'paymentMode': _paymentMode,
    };
    entry.remove('paymentValue');
    entry.remove('options');
    if (_paymentMode == 'percentage') {
      entry['paymentValue'] =
          (parseDecimal(_paymentValueCtrl.text) ?? 0.0).clamp(0.0, 100.0);
    }
    if (_isComplex && _optionSteps.isNotEmpty) {
      entry['options'] = _optionSteps.map((step) {
        final choices = (step['choices'] as List? ?? []).map((c) {
          return Map<String, dynamic>.from(c as Map);
        }).toList();
        return {
          'id': step['id'],
          'label': step['label'],
          'choices': choices,
        };
      }).toList();
    }
    Navigator.pop(context);
    widget.onSave(entry);
  }

  void _scrollToMemberError() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _memberSectionKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
          alignment: 0.1,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final isEdit = widget.existing != null;
    // Rendered inside a centered dialog (tablet) vs. pushed full screen.
    final inDialog = ModalRoute.of(context) is DialogRoute;
    final title = isEdit
        ? (l?.tr('salon_service_form_edit') ?? 'Modifier le service')
        : (l?.tr('salon_service_form_new') ?? 'Nouveau service');

    return Scaffold(
        backgroundColor: AppColors.cream,
        body: SafeArea(
          top: !inDialog,
          bottom: false,
          child: Column(
            children: [
              // Header
              Padding(
                padding: EdgeInsets.fromLTRB(inDialog ? 24 : 20, inDialog ? 20 : 10, inDialog ? 20 : 20, 6),
                child: inDialog
                    ? Row(children: [
                        Expanded(child: Text(title, style: AppText.title(23))),
                        RoundIconButton(
                          icon: Icons.close_rounded,
                          bg: AppColors.beige,
                          size: 40,
                          onTap: () => Navigator.pop(context),
                        ),
                      ])
                    : MaxWidth(
                        width: 680,
                        child: ScreenTitle(title, onBack: () => Navigator.pop(context)),
                      ),
              ),
              // Content
              Expanded(
                child: SingleChildScrollView(
                  controller: _scrollController,
                  padding: EdgeInsets.fromLTRB(inDialog ? 24 : 20, 10, inDialog ? 24 : 20, 16),
                  child: MaxWidth(
                    width: 680,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Name
                        AppField(
                          label: _stripStar(l?.tr('salon_service_form_name') ?? 'Nom du service *'),
                          required: true,
                          controller: _nameCtrl,
                          hint: l?.tr('salon_service_form_name_hint') ?? 'ex. Coupe & Brushing',
                        ),
                        const SizedBox(height: 16),

                        // Category
                        FieldLabel(_stripStar(l?.tr('salon_service_form_category') ?? 'Catégorie *'), required: true),
                        _dropdownBox(
                          DropdownButton<String>(
                            isExpanded: true,
                            value: _category,
                            icon: const Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.textMuted),
                            style: AppText.body(14.5, w: FontWeight.w600),
                            borderRadius: BorderRadius.circular(AppRadius.field),
                            items: AppConstants.categoryNamesFor(widget.salonType)
                                .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                                .toList(),
                            onChanged: (val) {
                              if (val != null) setState(() => _category = val);
                            },
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Duration + Price row
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  FieldLabel(_stripStar(l?.tr('salon_service_form_duration') ?? 'Durée *'), required: true),
                                  _dropdownBox(
                                    DropdownButton<int>(
                                      isExpanded: true,
                                      value: _duration,
                                      icon: const Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.textMuted),
                                      style: AppText.body(14.5, w: FontWeight.w600),
                                      borderRadius: BorderRadius.circular(AppRadius.field),
                                      // Always include the current `_duration` in
                                      // the item set. A complex/gallery service can
                                      // legitimately have a base duration of 0 (the
                                      // duration comes from its options), and other
                                      // surfaces (desktop, web) can store arbitrary
                                      // values. Without this guard, a value absent
                                      // from the fixed list (e.g. 0) makes the
                                      // DropdownButton assert "exactly one item with
                                      // value: X" and crash the form (red screen).
                                      items: (<int>{15, 30, 45, 60, 90, 120, 150, 180, 240, _duration}
                                              .toList()
                                            ..sort())
                                          .map((d) => DropdownMenuItem(value: d, child: Text('$d min')))
                                          .toList(),
                                      onChanged: (val) {
                                        if (val != null) setState(() => _duration = val);
                                      },
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: AppField(
                                label: l?.tr('salon_service_form_price') ?? 'Prix (${CurrencyHelper.symbol(widget.currency)})',
                                controller: _priceCtrl,
                                hint: '0',
                                keyboard: const TextInputType.numberWithOptions(decimal: true),
                                suffix: Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Text(
                                    CurrencyHelper.symbol(widget.currency),
                                    style: AppText.body(14, w: FontWeight.w700, c: AppColors.textMuted),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),

                        // Description
                        AppField(
                          label: l?.tr('salon_service_form_description') ?? 'Description',
                          controller: _descCtrl,
                          hint: l?.tr('salon_service_form_description_hint') ?? 'Description optionnelle…',
                          maxLines: 3,
                        ),
                        const SizedBox(height: 16),

                        // Member assignment
                        if (widget.teamMembers.isNotEmpty) ...[
                          SizedBox(key: _memberSectionKey, height: 0),
                          FieldLabel(_stripStar(l?.tr('salon_service_form_assigned') ?? 'Réalisé par *'), required: true),
                          Transform.translate(
                            offset: const Offset(0, -4),
                            child: Text(
                              l?.tr('salon_service_form_assigned_hint') ?? 'Sélectionnez tous les employés capables de réaliser ce service',
                              style: AppText.muted(12),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: widget.teamMembers.map((m) {
                              final isSelected = _selectedMembers.contains(m.name);
                              return AppChip(
                                m.name,
                                active: isSelected,
                                leading: isSelected
                                    ? Container(
                                        width: 28,
                                        height: 28,
                                        decoration: const BoxDecoration(color: AppColors.green, shape: BoxShape.circle),
                                        child: const Icon(Icons.check_rounded, size: 16, color: Colors.white),
                                      )
                                    : MemberAvatar(
                                        name: m.name,
                                        photoUrl: m.photoUrl,
                                        radius: 14,
                                        fontSize: 10.5,
                                      ),
                                onTap: () {
                                  setState(() {
                                    if (isSelected) {
                                      _selectedMembers.remove(m.name);
                                    } else {
                                      _selectedMembers.add(m.name);
                                    }
                                    _memberError = null;
                                  });
                                },
                              );
                            }).toList(),
                          ),
                          if (_memberError != null) ...[
                            const SizedBox(height: 6),
                            Text(
                              _memberError!,
                              style: AppText.body(12.5, w: FontWeight.w600, c: AppColors.redFg),
                            ),
                          ],
                          const SizedBox(height: 16),
                        ],

                        // Complex service (options) card
                        AppCard(
                          padding: const EdgeInsets.all(14),
                          border: _isComplex ? AppColors.greenLight : null,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  const IconTile(Icons.account_tree_outlined, bg: AppColors.greenSoft, fg: AppColors.green, size: 36, radius: 11),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      l?.tr('salon_service_complex') ?? 'Service avec options',
                                      style: AppText.body(14.5, w: FontWeight.w700),
                                    ),
                                  ),
                                  AppToggle(
                                    value: _isComplex,
                                    onChanged: (v) {
                                      setState(() {
                                        _isComplex = v;
                                        if (v && _optionSteps.isEmpty) _addOptionStep();
                                      });
                                      if (v) {
                                        ServiceOptionsTutorialDialog.showIfNeeded(context);
                                      }
                                    },
                                  ),
                                ],
                              ),
                              // Option builder
                              if (_isComplex) ...[
                                const SizedBox(height: 10),
                                Text(
                                  l?.tr('salon_service_complex_hint') ?? 'Le client choisira parmi les options. Chaque option peut modifier le prix et la durée.',
                                  style: AppText.muted(12.5),
                                ),
                                const SizedBox(height: 12),
                                ..._buildOptionSteps(l),
                                const SizedBox(height: 2),
                                SoftButton(
                                  l?.tr('salon_service_add_step') ?? 'Ajouter une étape',
                                  icon: Icons.add_rounded,
                                  height: 44,
                                  onTap: () => setState(() {
                                    final newId = 'step_${DateTime.now().millisecondsSinceEpoch}';
                                    _optionSteps.add({'id': newId, 'label': '', 'choices': []});
                                  }),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Online card payment (Stripe Connect) — visible only
                        // when the salon has an active connected account.
                        _buildPaymentSection(l),
                      ],
                    ),
                  ),
                ),
              ),

              // Bottom action bar
              Container(
                padding: EdgeInsets.fromLTRB(20, 12, 20, 12 + (inDialog ? 4 : MediaQuery.of(context).padding.bottom)),
                decoration: const BoxDecoration(
                  color: AppColors.white,
                  border: Border(top: BorderSide(color: AppColors.divider)),
                ),
                child: MaxWidth(
                  width: 680,
                  child: PrimaryButton(
                    isEdit ? (l?.tr('common_save') ?? 'Enregistrer') : (l?.tr('common_add') ?? 'Ajouter'),
                    height: 52,
                    onTap: _submit,
                  ),
                ),
              ),
            ],
          ),
        ),
    );
  }

  /// Field-styled container around a [DropdownButton] (same look as AppField).
  Widget _dropdownBox(Widget dropdown) => Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(AppRadius.field),
          border: Border.all(color: AppColors.border),
        ),
        child: DropdownButtonHideUnderline(child: dropdown),
      );

  // ── Online card payment section (Stripe Connect) ───────────────

  Widget _buildPaymentSection(AppLocalizations? l) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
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
        if (!chargesEnabled) {
          // No connect account → don't expose the payment options at all.
          return const SizedBox.shrink();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FieldLabel(l?.tr('payment.section_label') ?? 'Paiement en ligne'),
            AppCard(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  _paymentRadio(
                    value: 'none',
                    title: l?.tr('payment.mode_none') ?? 'Aucun',
                    subtitle: l?.tr('payment.mode_none_desc') ??
                        'Le client paie en salon',
                  ),
                  _paymentRadio(
                    value: 'full',
                    title: l?.tr('payment.mode_full') ?? 'Paiement intégral',
                    subtitle: l?.tr('payment.mode_full_desc') ??
                        'Le client paie 100% à la réservation',
                  ),
                  _paymentRadio(
                    value: 'percentage',
                    title: l?.tr('payment.mode_percentage') ??
                        'Acompte en pourcentage',
                    subtitle: l?.tr('payment.mode_percentage_desc') ??
                        'Le client paie un % du prix à la réservation',
                  ),
                ],
              ),
            ),
            if (_paymentMode == 'percentage') ...[
              const SizedBox(height: 12),
              AppField(
                label: l?.tr('payment.percentage_label') ?? 'Pourcentage (%)',
                controller: _paymentValueCtrl,
                hint: '20',
                keyboard: TextInputType.number,
                suffix: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text('%', style: AppText.body(14, w: FontWeight.w700, c: AppColors.textMuted)),
                ),
              ),
            ],
            const SizedBox(height: 16),
          ],
        );
      },
    );
  }

  Widget _paymentRadio({
    required String value,
    required String title,
    required String subtitle,
  }) {
    final selected = _paymentMode == value;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: selected ? AppColors.greenSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: () => setState(() => _paymentMode = value),
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                    border: Border.all(
                      color: selected ? AppColors.green : const Color(0xFFCFC8BB),
                      width: selected ? 6.5 : 1.5,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: AppText.body(14, w: selected ? FontWeight.w700 : FontWeight.w600)),
                      const SizedBox(height: 1),
                      Text(subtitle, style: AppText.muted(12)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Complex service option builder ─────────────────────────────

  void _addOptionStep() {
    setState(() {
      final stepTs = DateTime.now().millisecondsSinceEpoch;
      _optionSteps.add({
        'id': 'step$stepTs',
        'label': '',
        'choices': <Map<String, dynamic>>[
          {
            'id': 'c${stepTs}_1',
            'label': '',
            'priceModifier': 0,
            'durationModifier': 0,
            'nextOptionId': null,
          },
          {
            'id': 'c${stepTs}_2',
            'label': '',
            'priceModifier': 0,
            'durationModifier': 0,
            'nextOptionId': null,
          },
        ],
      });
    });
  }

  /// Find the root step (first step, or the one not referenced as nextOptionId by any choice)
  String? get _rootStepId {
    if (_optionSteps.isEmpty) return null;
    final referenced = <String>{};
    for (final s in _optionSteps) {
      for (final c in (s['choices'] as List? ?? [])) {
        final next = c['nextOptionId'];
        if (next != null) referenced.add(next as String);
      }
    }
    // First step not referenced by anyone
    for (final s in _optionSteps) {
      if (!referenced.contains(s['id'])) return s['id'] as String;
    }
    return _optionSteps.first['id'] as String;
  }

  Map<String, dynamic>? _findStep(String id) {
    for (final s in _optionSteps) {
      if (s['id'] == id) return s;
    }
    return null;
  }

  List<Widget> _buildOptionSteps(AppLocalizations? l) {
    // Only render root steps (not sub-steps referenced by choices)
    final linkedIds = <String>{};
    for (final step in _optionSteps) {
      for (final c in (step['choices'] as List? ?? [])) {
        if (c is Map && c['nextOptionId'] != null) linkedIds.add(c['nextOptionId'] as String);
      }
    }
    final rootSteps = _optionSteps.where((s) => !linkedIds.contains(s['id'])).toList();
    return rootSteps.asMap().entries.map((e) => _buildStepWidget(l, e.value['id'] as String, 0, rootIndex: e.key)).toList();
  }

  Widget _buildStepWidget(AppLocalizations? l, String stepId, int depth, {int rootIndex = 0}) {
    final stepIdx = _optionSteps.indexWhere((s) => s['id'] == stepId);
    if (stepIdx < 0) return const SizedBox.shrink();
    final step = _optionSteps[stepIdx];
    final choices = List<Map<String, dynamic>>.from(step['choices'] ?? []);

    return Container(
      margin: EdgeInsets.only(bottom: 10, left: depth > 0 ? 14.0 : 0),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
      decoration: BoxDecoration(
        color: depth == 0 ? AppColors.cream : AppColors.white,
        borderRadius: BorderRadius.circular(16),
        border: depth == 0 ? null : Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Step header
          Row(
            children: [
              Container(
                width: 26, height: 26,
                decoration: BoxDecoration(
                  color: depth == 0 ? AppColors.green : AppColors.greenLight,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: depth == 0
                      ? Text('${rootIndex + 1}', style: AppText.body(12.5, w: FontWeight.w800, c: Colors.white))
                      : const Icon(Icons.subdirectory_arrow_right_rounded, size: 15, color: AppColors.greenOk),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: TextEditingController(text: step['label'] ?? ''),
                  onChanged: (v) => _optionSteps[stepIdx]['label'] = v,
                  style: AppText.body(14, w: FontWeight.w700),
                  decoration: InputDecoration(
                    hintText: l?.tr('salon_service_step_label') ?? 'Nom de l\'étape (ex. Type)',
                    hintStyle: AppText.body(13, w: FontWeight.w600, c: AppColors.textDisabled),
                    isDense: true,
                    filled: false,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                ),
              ),
              _iconAction(
                Icons.delete_outline,
                AppColors.redFg,
                () => setState(() {
                  _removeStepAndChildren(stepId);
                }),
              ),
            ],
          ),
          const SizedBox(height: 6),

          // Choices
          ...choices.asMap().entries.map((cEntry) {
            final cIdx = cEntry.key;
            final choice = cEntry.value;
            final isCustom = choice['isCustom'] == true;
            final isGallery = choice['isGallery'] == true;
            final accent = isCustom
                ? AppColors.greenOk
                : isGallery
                    ? AppColors.plumFg
                    : AppColors.border;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Choice row
                Container(
                  margin: const EdgeInsets.only(bottom: 6, right: 4),
                  padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
                  decoration: BoxDecoration(
                    color: depth == 0 ? AppColors.white : AppColors.cream,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Custom badge
                      if (isCustom)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Pill(
                            l?.tr('salon_service_custom_choice') ?? 'Choix personnalisé → WhatsApp',
                            icon: Icons.chat_bubble_outline_rounded,
                            bg: AppColors.greenLight,
                            fg: AppColors.greenOk,
                          ),
                        ),
                      // Gallery badge
                      if (isGallery)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Pill(
                            '${l?.tr('salon_service_gallery_badge') ?? 'Galerie de designs'} (${(choice['galleryItems'] as List?)?.length ?? 0})',
                            icon: Icons.photo_library_outlined,
                            bg: AppColors.plumBg,
                            fg: AppColors.plumFg,
                          ),
                        ),
                      // Label + options + delete
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: TextEditingController(text: choice['label'] ?? ''),
                              onChanged: (v) {
                                final ch = List<Map<String, dynamic>>.from(_optionSteps[stepIdx]['choices']);
                                ch[cIdx]['label'] = v;
                                _optionSteps[stepIdx]['choices'] = ch;
                              },
                              style: AppText.body(13.5, w: FontWeight.w600, c: isCustom ? AppColors.greenOk : isGallery ? AppColors.plumFg : AppColors.greenDeep),
                              decoration: _compactDecoration(
                                hint: isCustom
                                    ? (l?.tr('salon_service_custom_hint') ?? 'Ex: Design personnalisé')
                                    : (l?.tr('salon_service_choice_label') ?? 'Nom du choix'),
                                borderColor: accent,
                              ),
                            ),
                          ),
                          const SizedBox(width: 2),
                          // Options menu button
                          _iconAction(Icons.more_vert_rounded, AppColors.textMuted, () => _showChoiceOptions(stepIdx, cIdx, l)),
                          _iconAction(
                            Icons.close_rounded,
                            AppColors.textMuted,
                            () => setState(() {
                              if (choice['nextOptionId'] != null) {
                                _removeStepAndChildren(choice['nextOptionId'] as String);
                              }
                              if (choice['isGallery'] == true) {
                                _deleteAllGalleryFilesFromChoice(choice);
                              }
                              final ch = List<Map<String, dynamic>>.from(_optionSteps[stepIdx]['choices']);
                              ch.removeAt(cIdx);
                              _optionSteps[stepIdx]['choices'] = ch;
                            }),
                          ),
                        ],
                      ),
                      // Price + Duration (hidden for custom/gallery choices)
                      if (!isCustom && !isGallery) ...[
                        const SizedBox(height: 8),
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Row(
                            children: [
                              Expanded(child: _modifierField(stepIdx, cIdx, 'priceModifier', '+/- ${CurrencyHelper.symbol(widget.currency)}', Icons.payments_outlined)),
                              const SizedBox(width: 8),
                              Expanded(child: _modifierField(stepIdx, cIdx, 'durationModifier', '+/- min', Icons.schedule_rounded)),
                            ],
                          ),
                        ),
                      ],
                      // Gallery manage button
                      if (isGallery)
                        Padding(
                          padding: const EdgeInsets.only(top: 8, right: 6),
                          child: SoftButton(
                            l?.tr('salon_service_manage_gallery') ?? 'Gérer la galerie',
                            icon: Icons.photo_library_outlined,
                            bg: AppColors.plumBg,
                            fg: AppColors.plumFg,
                            height: 42,
                            onTap: () => _showGalleryManager(stepIdx, cIdx, l),
                          ),
                        ),
                      // Sub-options indicator
                      if (choice['nextOptionId'] != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Row(children: [
                            const Icon(Icons.subdirectory_arrow_right_rounded, size: 15, color: AppColors.green),
                            const SizedBox(width: 4),
                            Text(l?.tr('salon_service_has_suboptions') ?? 'A des sous-options ↓',
                              style: AppText.body(12, w: FontWeight.w700, c: AppColors.green)),
                          ]),
                        ),
                    ],
                  ),
                ),
                // Render linked sub-step inline
                if (choice['nextOptionId'] != null)
                  _buildStepWidget(l, choice['nextOptionId'] as String, depth + 1),
              ],
            );
          }),

          // Add choice button
          TextButton.icon(
            onPressed: () => setState(() {
              final ch = List<Map<String, dynamic>>.from(_optionSteps[stepIdx]['choices'] ?? []);
              ch.add({
                'id': 'c${DateTime.now().millisecondsSinceEpoch}',
                'label': '',
                'priceModifier': 0,
                'durationModifier': 0,
                'nextOptionId': null,
              });
              _optionSteps[stepIdx]['choices'] = ch;
            }),
            icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
            label: Text(
              l?.tr('salon_service_add_choice') ?? 'Ajouter un choix',
              style: AppText.body(13, w: FontWeight.w700, c: AppColors.green),
            ),
          ),
        ],
      ),
    );
  }

  /// Small square icon button (≥ 40 px touch target) used in step/choice rows.
  Widget _iconAction(IconData icon, Color color, VoidCallback onTap) => SizedBox(
        width: 40,
        height: 40,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Icon(icon, size: 19, color: color),
        ),
      );

  InputDecoration _compactDecoration({required String hint, Color borderColor = AppColors.border, Widget? prefixIcon}) {
    OutlineInputBorder b(Color c, [double w = 1]) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: c, width: w),
        );
    return InputDecoration(
      hintText: hint,
      hintStyle: AppText.body(12.5, w: FontWeight.w600, c: AppColors.textDisabled),
      isDense: true,
      filled: true,
      fillColor: AppColors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
      prefixIcon: prefixIcon,
      prefixIconConstraints: const BoxConstraints(minWidth: 30),
      border: b(borderColor),
      enabledBorder: b(borderColor),
      focusedBorder: b(AppColors.green, 1.5),
    );
  }

  Widget _modifierField(int stepIdx, int choiceIdx, String field, String hint, IconData icon) {
    final choices = List<Map<String, dynamic>>.from(_optionSteps[stepIdx]['choices']);
    final value = choices[choiceIdx][field] ?? 0;

    return TextField(
      controller: TextEditingController(text: value == 0 ? '' : '$value'),
      onChanged: (v) {
        final ch = List<Map<String, dynamic>>.from(_optionSteps[stepIdx]['choices']);
        ch[choiceIdx][field] = int.tryParse(v) ?? 0;
        _optionSteps[stepIdx]['choices'] = ch;
      },
      keyboardType: TextInputType.number,
      style: AppText.body(13, w: FontWeight.w600),
      decoration: _compactDecoration(
        hint: hint,
        prefixIcon: Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Icon(icon, size: 15, color: AppColors.textMuted),
        ),
      ),
    );
  }

  /// One selectable line in the choice-options sheet.
  Widget _choiceOptionRow({
    required bool active,
    required IconData icon,
    required Color bg,
    required Color fg,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return ListRow(
      leading: IconTile(icon, bg: bg, fg: fg, size: 40, radius: 12),
      title: title,
      subtitle: subtitle,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
      trailing: Icon(
        active ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
        color: active ? fg : AppColors.textDisabled,
        size: 22,
      ),
      onTap: onTap,
    );
  }

  void _showChoiceOptions(int stepIdx, int choiceIdx, AppLocalizations? l) {
    final ch = List<Map<String, dynamic>>.from(_optionSteps[stepIdx]['choices']);
    final choice = ch[choiceIdx];
    final isCustom = choice['isCustom'] == true;
    final isGallery = choice['isGallery'] == true;
    final hasSubOptions = choice['nextOptionId'] != null;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l?.tr('salon_service_choice_options') ?? 'Options du choix',
                style: AppText.title(21)),
              const SizedBox(height: 10),
              // Option 1: Custom WhatsApp
              _choiceOptionRow(
                active: isCustom,
                icon: Icons.chat_bubble_outline_rounded,
                bg: AppColors.greenLight,
                fg: AppColors.greenOk,
                title: l?.tr('salon_service_make_custom') ?? 'Choix personnalisé (→ WhatsApp)',
                subtitle: l?.tr('salon_service_make_custom_desc') ?? 'Le client sera redirigé vers WhatsApp avec un récapitulatif',
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() {
                    ch[choiceIdx]['isCustom'] = !isCustom;
                    if (!isCustom) {
                      ch[choiceIdx]['priceModifier'] = 0;
                      ch[choiceIdx]['durationModifier'] = 0;
                      // Remove sub-options if making custom
                      if (ch[choiceIdx]['nextOptionId'] != null) {
                        _removeStepAndChildren(ch[choiceIdx]['nextOptionId'] as String);
                        ch[choiceIdx]['nextOptionId'] = null;
                      }
                    }
                    _optionSteps[stepIdx]['choices'] = ch;
                  });
                },
              ),
              // Option 2: Sub-options
              if (!isCustom)
                _choiceOptionRow(
                  active: hasSubOptions,
                  icon: Icons.account_tree_outlined,
                  bg: AppColors.greenSoft,
                  fg: AppColors.green,
                  title: l?.tr('salon_service_add_suboptions') ?? 'Sous-options',
                  subtitle: hasSubOptions
                      ? (l?.tr('salon_service_remove_suboptions') ?? 'Appuyez pour retirer les sous-options')
                      : (l?.tr('salon_service_suboptions_desc') ?? 'Ajouter des choix supplémentaires liés à cette option'),
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() {
                      if (hasSubOptions) {
                        // Remove sub-options
                        _removeStepAndChildren(choice['nextOptionId'] as String);
                        ch[choiceIdx]['nextOptionId'] = null;
                      } else {
                        // Add sub-options
                        final newId = 'step_${DateTime.now().millisecondsSinceEpoch}';
                        _optionSteps.add({'id': newId, 'label': '', 'choices': []});
                        ch[choiceIdx]['nextOptionId'] = newId;
                      }
                      _optionSteps[stepIdx]['choices'] = ch;
                    });
                  },
                ),
              // Option 3: Gallery of designs
              if (!isCustom)
                _choiceOptionRow(
                  active: isGallery,
                  icon: Icons.photo_library_outlined,
                  bg: AppColors.plumBg,
                  fg: AppColors.plumFg,
                  title: l?.tr('salon_service_make_gallery') ?? 'Galerie de designs',
                  subtitle: l?.tr('salon_service_gallery_desc') ?? 'Le client choisira un design depuis vos images/vidéos',
                  onTap: () {
                    Navigator.pop(ctx);
                    if (isGallery) {
                      _deleteAllGalleryFilesFromChoice(ch[choiceIdx]);
                      setState(() {
                        ch[choiceIdx]['isGallery'] = false;
                        ch[choiceIdx].remove('galleryItems');
                        _optionSteps[stepIdx]['choices'] = ch;
                      });
                    } else {
                      setState(() {
                        ch[choiceIdx]['isGallery'] = true;
                        ch[choiceIdx]['galleryItems'] = ch[choiceIdx]['galleryItems'] ?? [];
                        ch[choiceIdx]['priceModifier'] = 0;
                        ch[choiceIdx]['durationModifier'] = 0;
                        _optionSteps[stepIdx]['choices'] = ch;
                      });
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _showGalleryManager(int stepIdx, int choiceIdx, AppLocalizations? l) {
    final ch = List<Map<String, dynamic>>.from(_optionSteps[stepIdx]['choices']);
    final items = List<Map<String, dynamic>>.from(ch[choiceIdx]['galleryItems'] ?? []);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setModalState) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(18, 0, 18, MediaQuery.of(ctx).viewInsets.bottom + 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(children: [
                  const IconTile(Icons.photo_library_outlined, bg: AppColors.plumBg, fg: AppColors.plumFg, size: 38, radius: 12),
                  const SizedBox(width: 10),
                  Expanded(child: Text(l?.tr('salon_service_gallery_title') ?? 'Galerie de designs',
                    style: AppText.title(21))),
                  CountBadge(items.length, bg: AppColors.plumBg, fg: AppColors.plumFg),
                ]),
                const SizedBox(height: 14),
                // Gallery grid
                if (items.isNotEmpty)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.45),
                    child: GridView.builder(
                      shrinkWrap: true,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: isTablet(ctx) ? 3 : 2, crossAxisSpacing: 10, mainAxisSpacing: 10, childAspectRatio: 0.75,
                      ),
                      itemCount: items.length,
                      itemBuilder: (_, i) {
                        final item = items[i];
                        return GestureDetector(
                          onTap: () => _editGalleryItem(
                              ctx, setModalState, items, i, ch, choiceIdx, stepIdx, l),
                          child: Container(
                          decoration: BoxDecoration(
                            color: AppColors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: AppColors.border),
                          ),
                          clipBehavior: Clip.hardEdge,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Image.network(item['thumbnailUrl'] ?? item['url'] ?? '', fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) => Container(color: AppColors.beige,
                                        child: const Icon(Icons.broken_image_outlined, color: AppColors.textDisabled))),
                                    if (item['isVideo'] == true)
                                      Center(child: Container(
                                        width: 36, height: 36,
                                        decoration: const BoxDecoration(color: Color(0x731F241C), shape: BoxShape.circle),
                                        child: const Icon(Icons.play_arrow_rounded, color: Colors.white),
                                      )),
                                    Positioned(top: 4, right: 4,
                                      child: GestureDetector(
                                        onTap: () => setModalState(() {
                                          _deleteGalleryFileFromStorage(Map<String, dynamic>.from(items[i]));
                                          items.removeAt(i);
                                          ch[choiceIdx]['galleryItems'] = items;
                                          _optionSteps[stepIdx]['choices'] = ch;
                                        }),
                                        child: Container(
                                          width: 30, height: 30,
                                          decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                                          child: const Icon(Icons.close_rounded, size: 16, color: Colors.white),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(item['label'] ?? '', style: AppText.body(12, w: FontWeight.w700),
                                      maxLines: 1, overflow: TextOverflow.ellipsis),
                                    Text('+${item['priceModifier'] ?? 0} ${CurrencyHelper.symbol(widget.currency)} · +${item['durationModifier'] ?? 0} min',
                                      style: AppText.muted(11)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        );
                      },
                    ),
                  ),
                if (items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: Column(children: [
                      Container(
                        width: 56, height: 56,
                        decoration: const BoxDecoration(color: AppColors.plumBg, shape: BoxShape.circle),
                        child: const Icon(Icons.photo_library_outlined, size: 26, color: AppColors.plumFg),
                      ),
                      const SizedBox(height: 10),
                      Text(l?.tr('salon_service_gallery_empty') ?? 'Aucun design ajouté',
                        style: AppText.muted(13.5)),
                    ]),
                  ),
                const SizedBox(height: 14),
                // Add buttons
                Row(
                  children: [
                    Expanded(
                      child: PrimaryButton(
                        l?.tr('gallery_add_photo') ?? 'Photo',
                        icon: Icons.add_photo_alternate_outlined,
                        color: AppColors.plumFg,
                        height: 48,
                        onTap: () => _pickGalleryItem(ctx, setModalState, stepIdx, choiceIdx, ch, items, l, false),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SoftButton(
                        l?.tr('gallery_add_video') ?? 'Vidéo',
                        icon: widget.isPremium ? Icons.videocam_outlined : Icons.lock_outline_rounded,
                        bg: widget.isPremium ? AppColors.plumBg : AppColors.beige,
                        fg: widget.isPremium ? AppColors.plumFg : AppColors.textMuted,
                        height: 48,
                        onTap: widget.isPremium
                            ? () => _pickGalleryItem(ctx, setModalState, stepIdx, choiceIdx, ch, items, l, true)
                            : () => _showVideoPremiumDialog(ctx, l),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Re-open the details dialog for an EXISTING gallery item so the owner can
  /// edit its name, price modifier and duration modifier. The underlying media
  /// (url / thumbnailUrl / isVideo) is preserved.
  Future<void> _editGalleryItem(
    BuildContext ctx,
    void Function(VoidCallback) setModalState,
    List<Map<String, dynamic>> items,
    int index,
    List<Map<String, dynamic>> ch,
    int choiceIdx,
    int stepIdx,
    AppLocalizations? l,
  ) async {
    final item = items[index];
    final labelCtrl =
        TextEditingController(text: item['label']?.toString() ?? '');
    final priceCtrl =
        TextEditingController(text: '${item['priceModifier'] ?? 0}');
    final durationCtrl =
        TextEditingController(text: '${item['durationModifier'] ?? 0}');
    final previewUrl = (item['thumbnailUrl'] ?? item['url'] ?? '') as String;
    final isVideo = item['isVideo'] == true;

    final confirmed = await _designDetailsDialog(
      ctx,
      l,
      previewUrl: previewUrl,
      isVideo: isVideo,
      labelCtrl: labelCtrl,
      priceCtrl: priceCtrl,
      durationCtrl: durationCtrl,
      confirmLabel: l?.tr('common_save') ?? 'Enregistrer',
    );

    if (confirmed == true) {
      setModalState(() {
        items[index] = {
          ...item,
          'label': labelCtrl.text.trim().isEmpty
              ? (item['label'] ?? 'Design ${index + 1}')
              : labelCtrl.text.trim(),
          'priceModifier': int.tryParse(priceCtrl.text) ?? 0,
          'durationModifier': int.tryParse(durationCtrl.text) ?? 0,
        };
        ch[choiceIdx]['galleryItems'] = items;
        _optionSteps[stepIdx]['choices'] = ch;
      });
      setState(() {});
    }
  }

  void _showVideoPremiumDialog(BuildContext ctx, AppLocalizations? l) {
    showDialog(
      context: ctx,
      builder: (dCtx) => AlertDialog(
        icon: Container(
          width: 56, height: 56,
          decoration: const BoxDecoration(
            color: AppColors.plumBg,
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.workspace_premium_rounded, color: AppColors.plumFg, size: 28),
        ),
        title: Text(
          l?.tr('video_premium_dialog_title') ?? 'Fonctionnalité Business',
          textAlign: TextAlign.center,
          style: AppText.title(21),
        ),
        content: Text(
          l?.tr('gallery_premium_required') ?? 'Les vidéos sont disponibles avec le plan Business',
          textAlign: TextAlign.center,
          style: AppText.body(14, c: AppColors.textMuted, h: 1.5),
        ),
        actions: [
          Center(
            child: TextButton(
              onPressed: () => Navigator.pop(dCtx),
              child: Text(l?.tr('common_ok') ?? 'OK'),
            ),
          ),
        ],
      ),
    );
  }

  /// Name / price / duration dialog for a gallery design (new or existing).
  Future<bool?> _designDetailsDialog(
    BuildContext ctx,
    AppLocalizations? l, {
    required String previewUrl,
    required bool isVideo,
    required TextEditingController labelCtrl,
    required TextEditingController priceCtrl,
    required TextEditingController durationCtrl,
    required String confirmLabel,
  }) {
    return showDialog<bool>(
      context: ctx,
      builder: (dc) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l?.tr('salon_service_gallery_item_title') ?? 'Détails du design', style: AppText.title(21)),
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  // Tall preview, whole image visible (portrait designs
                  // were cropped to a thin strip at 140 px).
                  child: Container(
                    height: (MediaQuery.sizeOf(dc).height * 0.4).clamp(220.0, 360.0),
                    color: AppColors.beige,
                    child: Stack(fit: StackFit.expand, children: [
                      Image.network(previewUrl, fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => Container(color: AppColors.beige,
                          child: const Icon(Icons.image_outlined, color: AppColors.textDisabled, size: 36))),
                      if (isVideo)
                        Center(child: Container(
                          width: 40, height: 40,
                          decoration: const BoxDecoration(color: Color(0x731F241C), shape: BoxShape.circle),
                          child: const Icon(Icons.play_arrow_rounded, color: Colors.white),
                        )),
                    ]),
                  ),
                ),
                const SizedBox(height: 14),
                AppField(
                  label: l?.tr('salon_service_gallery_item_label') ?? 'Nom du design',
                  controller: labelCtrl,
                ),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(child: AppField(
                    label: '+${CurrencyHelper.symbol(widget.currency)}',
                    controller: priceCtrl,
                    keyboard: TextInputType.number,
                  )),
                  const SizedBox(width: 10),
                  Expanded(child: AppField(
                    label: '+min',
                    controller: durationCtrl,
                    keyboard: TextInputType.number,
                  )),
                ]),
                const SizedBox(height: 18),
                Row(children: [
                  Expanded(child: SoftButton(l?.tr('common_cancel') ?? 'Annuler', height: 48, onTap: () => Navigator.pop(dc, false))),
                  const SizedBox(width: 10),
                  Expanded(child: PrimaryButton(confirmLabel, height: 48, onTap: () => Navigator.pop(dc, true))),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pickGalleryItem(
    BuildContext ctx,
    void Function(VoidCallback) setModalState,
    int stepIdx, int choiceIdx,
    List<Map<String, dynamic>> ch,
    List<Map<String, dynamic>> items,
    AppLocalizations? l,
    bool isVideo,
  ) async {
    final picker = ImagePicker();
    XFile? picked;

    if (isVideo) {
      picked = await picker.pickVideo(source: ImageSource.gallery);
    } else {
      picked = await picker.pickImage(source: ImageSource.gallery);
    }
    if (picked == null) return;

    // Compress media before upload
    File fileToUpload = File(picked.path);
    OverlayEntry? compressOverlay;
    if (ctx.mounted) {
      compressOverlay = MediaCompressor.showCompressionOverlay(ctx, isVideo: isVideo);
    }
    try {
      final result = isVideo
          ? await MediaCompressor.compressVideo(fileToUpload)
          : await MediaCompressor.compressImage(fileToUpload);
      compressOverlay?.remove();
      compressOverlay = null;

      if (result == null) {
        if (ctx.mounted) {
          await MediaCompressor.showSizeErrorDialog(ctx, isVideo: isVideo, afterCompression: false);
        }
        return;
      }

      final finalSize = result.compressedSize;
      final maxSize = isVideo ? MediaCompressor.maxVideoSizeBytes : MediaCompressor.maxImageSizeBytes;
      if (finalSize > maxSize) {
        if (ctx.mounted) {
          await MediaCompressor.showSizeErrorDialog(ctx, isVideo: isVideo, afterCompression: true);
        }
        return;
      }

      fileToUpload = result.file;
      debugPrint('📦 Compressed ${isVideo ? "video" : "image"}: ${(result.originalSize / 1024 / 1024).toStringAsFixed(1)} MB → ${(finalSize / 1024 / 1024).toStringAsFixed(1)} MB (${result.savedPercent.toStringAsFixed(0)}% saved)');
    } catch (e) {
      compressOverlay?.remove();
      debugPrint('Compression error: $e');
      if (ctx.mounted) {
        await MediaCompressor.showSizeErrorDialog(ctx, isVideo: isVideo, afterCompression: false);
      }
      return;
    }

    // Check storage limit
    final fileSize = await fileToUpload.length();
    final maxStorage = widget.isPremium ? 5 * 1024 * 1024 * 1024 : 3 * 1024 * 1024 * 1024;
    if (widget.galleryStorageUsed + fileSize > maxStorage) {
      if (ctx.mounted) {
        showDialog(
          context: ctx,
          builder: (dialogCtx) => AlertDialog(
            icon: const IconTile(Icons.cloud_off_rounded, bg: AppColors.orangeBg, fg: AppColors.orangeFg, size: 56, radius: 28),
            title: Text(
              l?.tr('services_storage_full_title') ?? 'Stockage plein',
              textAlign: TextAlign.center,
              style: AppText.title(21),
            ),
            content: Text(
              (l?.tr('services_storage_full_body') ??
                      'Vous avez atteint la limite de {gb} GB. Supprimez des fichiers pour en ajouter.')
                  .replaceAll('{gb}', widget.isPremium ? '5' : '3'),
              textAlign: TextAlign.center,
              style: AppText.body(14, c: AppColors.textMuted, h: 1.5),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogCtx), child: Text(l?.tr('common_ok') ?? 'OK')),
            ],
          ),
        );
      }
      return;
    }

    // Show progress overlay
    final progressNotifier = ValueNotifier<double>(0);
    OverlayEntry? progressOverlay;
    if (ctx.mounted) {
      progressOverlay = OverlayEntry(
        builder: (_) => ValueListenableBuilder<double>(
          valueListenable: progressNotifier,
          builder: (_, progress, _) => Container(
            color: Colors.black54,
            child: Center(
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(AppRadius.card)),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  CircularProgressIndicator(value: progress > 0 ? progress : null, color: AppColors.green),
                  const SizedBox(height: 12),
                  Material(
                    type: MaterialType.transparency,
                    child: Text(
                      (l?.tr('services_upload_progress') ?? 'Envoi {p} %')
                          .replaceAll('{p}', '${(progress * 100).toInt()}'),
                      style: AppText.body(14, w: FontWeight.w700),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      );
      Overlay.of(ctx).insert(progressOverlay);
    }

    try {
      // Salon folder, not the signed-in uid: for a gérant session the uid
      // isn't the salon id (wrong folder / rejected by storage rules).
      final uid = widget.salonId;
      final ts = DateTime.now().millisecondsSinceEpoch;
      final ext = fileToUpload.path.split('.').last;

      // Upload main file with progress.
      // Cache-Control: 7 days — clients re-viewing the same gallery media
      // cache it locally instead of re-downloading from Storage (saves egress).
      final storageRef = FirebaseStorage.instance.ref()
          .child('salons/$uid/designs/$ts.$ext');
      final uploadTask = storageRef.putFile(
        fileToUpload,
        SettableMetadata(cacheControl: 'public, max-age=604800'),
      );
      uploadTask.snapshotEvents.listen((snap) {
        if (snap.totalBytes > 0) {
          progressNotifier.value = snap.bytesTransferred / snap.totalBytes;
        }
      });
      await uploadTask;
      final url = await storageRef.getDownloadURL();

      // Update storage counter
      await DatabaseService().updateSalonField(
        widget.salonId, 'galleryStorageUsed', FieldValue.increment(fileSize),
      );

      // Generate and upload thumbnail for videos
      String? thumbnailUrl;
      if (isVideo) {
        try {
          final Uint8List? thumbData = await vt.VideoThumbnail.thumbnailData(
            video: fileToUpload.path,
            imageFormat: vt.ImageFormat.JPEG,
            maxWidth: 400,
            quality: 75,
          );
          if (thumbData != null) {
            final thumbRef = FirebaseStorage.instance.ref()
                .child('salons/$uid/designs/${ts}_thumb.jpg');
            await thumbRef.putData(thumbData, SettableMetadata(
              contentType: 'image/jpeg',
              cacheControl: 'public, max-age=604800',
            ));
            thumbnailUrl = await thumbRef.getDownloadURL();
          }
        } catch (e) {
          debugPrint('Thumbnail generation error: $e');
        }
      }

      progressOverlay?.remove();
      if (!ctx.mounted) return;

      // Show label/price dialog
      final labelCtrl = TextEditingController();
      final priceCtrl = TextEditingController(text: '0');
      final durationCtrl = TextEditingController(text: '0');
      final previewUrl = thumbnailUrl ?? url;
      final confirmed = await _designDetailsDialog(
        ctx,
        l,
        previewUrl: previewUrl,
        isVideo: isVideo,
        labelCtrl: labelCtrl,
        priceCtrl: priceCtrl,
        durationCtrl: durationCtrl,
        confirmLabel: l?.tr('common_add') ?? 'Ajouter',
      );

      if (confirmed == true) {
        setModalState(() {
          items.add({
            'url': url,
            if (thumbnailUrl != null) 'thumbnailUrl': thumbnailUrl,
            'isVideo': isVideo,
            'label': labelCtrl.text.trim().isEmpty ? 'Design ${items.length + 1}' : labelCtrl.text.trim(),
            'priceModifier': int.tryParse(priceCtrl.text) ?? 0,
            'durationModifier': int.tryParse(durationCtrl.text) ?? 0,
          });
          ch[choiceIdx]['galleryItems'] = items;
          _optionSteps[stepIdx]['choices'] = ch;
        });
        setState(() {});
      }
    } catch (e) {
      progressOverlay?.remove();
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(AppLocalizations.of(ctx)?.tr('common_error_retry') ?? 'Une erreur est survenue. Réessayez.'), backgroundColor: AppColors.redFg));
      }
    }
  }

  void _removeStepAndChildren(String stepId) {
    final step = _findStep(stepId);
    if (step == null) return;
    // Recursively delete sub-steps first (depth-first), and clean every
    // gallery choice's Storage files in this step. Without the cleanup,
    // deleting a step would orphan the .mp4/.jpg uploaded for its
    // gallery items in Firebase Storage — they'd stay forever and keep
    // counting against the salon's gallery quota even though Firestore
    // no longer references them.
    for (final c in (step['choices'] as List? ?? [])) {
      if (c['nextOptionId'] != null) {
        _removeStepAndChildren(c['nextOptionId'] as String);
      }
      if (c['isGallery'] == true) {
        _deleteAllGalleryFilesFromChoice(Map<String, dynamic>.from(c));
      }
    }
    // Remove references to this step
    for (final s in _optionSteps) {
      for (final c in (s['choices'] as List? ?? [])) {
        if (c['nextOptionId'] == stepId) c['nextOptionId'] = null;
      }
    }
    _optionSteps.removeWhere((s) => s['id'] == stepId);
  }

  /// Delete a gallery item's files (main + thumbnail) from Firebase Storage.
  void _deleteGalleryFileFromStorage(Map<String, dynamic> item) {
    final url = item['url'] as String?;
    final thumbUrl = item['thumbnailUrl'] as String?;
    if (url != null && url.isNotEmpty) {
      try {
        FirebaseStorage.instance.refFromURL(url).delete();
      } catch (e) {
        debugPrint('Error deleting gallery file: $e');
      }
    }
    if (thumbUrl != null && thumbUrl.isNotEmpty) {
      try {
        FirebaseStorage.instance.refFromURL(thumbUrl).delete();
      } catch (e) {
        debugPrint('Error deleting gallery thumbnail: $e');
      }
    }
  }

  /// Delete all gallery items' files from a choice.
  void _deleteAllGalleryFilesFromChoice(Map<String, dynamic> choice) {
    final items = choice['galleryItems'] as List?;
    if (items == null) return;
    for (final item in items) {
      _deleteGalleryFileFromStorage(Map<String, dynamic>.from(item));
    }
  }
}

/// Strips the trailing " *" some legacy labels carry, so the required
/// marker can be drawn by [FieldLabel] instead.
String _stripStar(String s) => s.replaceAll(RegExp(r'\s*\*\s*$'), '');
