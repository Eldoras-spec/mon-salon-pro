import 'dart:typed_data';
import 'package:flutter/foundation.dart' show kIsWeb;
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
import 'ds/desktop.dart';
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
        // Web dashboard: wider 2-column dialog (form + sticky preview).
        final wide = isWideLayout(ctx);
        return Dialog(
          insetPadding: const EdgeInsets.all(24),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: wide ? 960 : 600),
            child: SizedBox(
              height: wide ? math.min(900.0, h * 0.92) : math.min(860.0, h * 0.9),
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
  // Options editor: highlight empty names once the owner tries to save.
  bool _showOptErrors = false;
  bool _previewOpen = true;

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
    // A category outside the fixed list (renamed / imported) is kept and
    // offered in the dropdown — never silently swapped on save.
    final stored = (e?['category'] as String?)?.trim();
    _category = (stored == null || stored.isEmpty) ? cats.first : stored;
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
    if (_isComplex && _optionErrorCount > 0) {
      setState(() => _showOptErrors = true);
      return;
    }
    if (_isComplex) _nameSubSteps();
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
    // Web dashboard (window ≥ 1100 px): 2 columns, form + sticky preview.
    final wide = inDialog && isWideLayout(context);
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
                child: _wideBody(wide, l, SingleChildScrollView(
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
                            items: [
                              ...AppConstants.categoryNamesFor(widget.salonType),
                              if (!AppConstants.categoryNamesFor(widget.salonType).contains(_category)) _category,
                            ]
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

                        // Complex service (options) — design « Service avec options »
                        _optionsToggleCard(l),
                        // Large screens: the preview sits in the sticky
                        // right column instead of below the editor.
                        if (_isComplex) ..._optionsEditor(l, withPreview: !wide),
                        const SizedBox(height: 16),

                        // Online card payment (Stripe Connect) — visible only
                        // when the salon has an active connected account.
                        _buildPaymentSection(l),
                      ],
                    ),
                  ),
                )),
              ),

              // Bottom action bar
              Container(
                padding: EdgeInsets.fromLTRB(20, 12, 20, 12 + (inDialog ? 4 : MediaQuery.of(context).padding.bottom)),
                decoration: const BoxDecoration(
                  color: AppColors.white,
                  border: Border(top: BorderSide(color: AppColors.divider)),
                ),
                child: wide
                    ? _wideActionBar(l, isEdit)
                    : MaxWidth(
                  width: 680,
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (_showOptErrors && _optionErrorCount > 0)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(children: [
                        const Icon(Icons.error_outline_rounded, size: 17, color: _OC.error),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _tr(l, _optionErrorCount > 1 ? 'svc_opt_errBannerN' : 'svc_opt_errBanner1',
                                _optionErrorCount > 1 ? '{n} champs à compléter avant d’enregistrer' : '1 champ à compléter avant d’enregistrer',
                                {'n': _optionErrorCount}),
                            style: AppText.body(13, w: FontWeight.w600, c: _OC.error),
                          ),
                        ),
                      ]),
                    ),
                  PrimaryButton(
                    isEdit ? (l?.tr('common_save') ?? 'Enregistrer') : (l?.tr('common_add') ?? 'Ajouter'),
                    height: 52,
                    onTap: _submit,
                  ),
                  ]),
                ),
              ),
            ],
          ),
        ),
    );
  }

  /// Large-screen body: the form ([form], its own scroll view) on the left,
  /// « Ce que verra la cliente » sticky on the right.
  Widget _wideBody(bool wide, AppLocalizations? l, Widget form) {
    if (!wide) return form;
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(child: form),
      Container(
        width: 360,
        decoration: const BoxDecoration(
          border: BorderDirectional(start: BorderSide(color: AppColors.divider)),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 10, 24, 16),
          child: _optionsPreview(l),
        ),
      ),
    ]);
  }

  /// Large-screen bottom bar: validation banner on the start side, save
  /// button on the end side.
  Widget _wideActionBar(AppLocalizations? l, bool isEdit) => Row(children: [
        Expanded(
          child: _showOptErrors && _optionErrorCount > 0
              ? Row(children: [
                  const Icon(Icons.error_outline_rounded, size: 17, color: _OC.error),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _tr(l, _optionErrorCount > 1 ? 'svc_opt_errBannerN' : 'svc_opt_errBanner1',
                          _optionErrorCount > 1 ? '{n} champs à compléter avant d’enregistrer' : '1 champ à compléter avant d’enregistrer',
                          {'n': _optionErrorCount}),
                      style: AppText.body(13, w: FontWeight.w600, c: _OC.error),
                    ),
                  ),
                ])
              : const SizedBox.shrink(),
        ),
        const SizedBox(width: 16),
        SizedBox(
          width: 260,
          child: PrimaryButton(
            isEdit ? (l?.tr('common_save') ?? 'Enregistrer') : (l?.tr('common_add') ?? 'Ajouter'),
            height: 52,
            onTap: _submit,
          ),
        ),
      ]);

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

  // ── Complex service option builder (design « Service avec options ») ──
  //
  // Data format unchanged: steps {id, label, choices[]}; a choice is
  // {id, label, priceModifier, durationModifier, nextOptionId?, isCustom?,
  // isGallery?, galleryItems?}. A choice's sub-options are the choices of
  // the step its nextOptionId points to (rendered inline, never as a root).

  void _addOptionStep({int choices = 2}) {
    setState(() {
      final ts = DateTime.now().millisecondsSinceEpoch;
      _optionSteps.add({
        'id': 'step$ts',
        'label': '',
        'choices': <Map<String, dynamic>>[
          for (var i = 1; i <= choices; i++) _newChoice('c${ts}_$i'),
        ],
      });
    });
  }

  Map<String, dynamic> _newChoice([String? id]) => {
        'id': id ?? 'c${DateTime.now().microsecondsSinceEpoch}',
        'label': '',
        'priceModifier': 0,
        'durationModifier': 0,
        'nextOptionId': null,
      };

  Map<String, dynamic>? _findStep(String id) {
    for (final s in _optionSteps) {
      if (s['id'] == id) return s;
    }
    return null;
  }

  /// Choices of a step as a mutable typed list (written back to the step).
  List<Map<String, dynamic>> _choicesOf(Map<String, dynamic> step) {
    final raw = step['choices'] as List? ?? const [];
    final list = raw is List<Map<String, dynamic>>
        ? raw
        : raw.map((c) => Map<String, dynamic>.from(c as Map)).toList();
    step['choices'] = list;
    return list;
  }

  List<Map<String, dynamic>> get _rootSteps {
    final linked = <String>{};
    for (final s in _optionSteps) {
      for (final c in (s['choices'] as List? ?? const [])) {
        if (c is Map && c['nextOptionId'] != null) linked.add(c['nextOptionId'] as String);
      }
    }
    return _optionSteps.where((s) => !linked.contains(s['id'])).toList();
  }

  bool _blank(Object? v) => (v as String? ?? '').trim().isEmpty;

  _ChoiceKind _kindOf(Map<String, dynamic> c) {
    if (c['isCustom'] == true) return _ChoiceKind.whatsapp;
    if (c['isGallery'] == true) return _ChoiceKind.gallery;
    if (c['nextOptionId'] != null) return _ChoiceKind.sub;
    return _ChoiceKind.simple;
  }

  /// Sub-option rows of a choice (choices of its linked step).
  List<Map<String, dynamic>> _subsOf(Map<String, dynamic> c) {
    final id = c['nextOptionId'] as String?;
    final step = id == null ? null : _findStep(id);
    return step == null ? <Map<String, dynamic>>[] : _choicesOf(step);
  }

  /// Number of empty required names (shown once the owner tries to save).
  int get _optionErrorCount {
    if (!_isComplex) return 0;
    var n = 0;
    for (final s in _rootSteps) {
      if (_blank(s['label'])) n++;
      for (final c in _choicesOf(s)) {
        if (_blank(c['label'])) n++;
        if (_kindOf(c) == _ChoiceKind.sub) n += _subsOf(c).where((u) => _blank(u['label'])).length;
      }
    }
    return n;
  }

  bool get _isFirstRun {
    final roots = _rootSteps;
    if (roots.length != 1 || !_blank(roots.first['label'])) return false;
    return _choicesOf(roots.first).every((c) =>
        _blank(c['label']) && (c['priceModifier'] ?? 0) == 0 && (c['durationModifier'] ?? 0) == 0);
  }

  /// Sub-steps have no name field in the editor: name them after their choice.
  void _nameSubSteps() {
    for (final s in _optionSteps) {
      for (final c in _choicesOf(s)) {
        final sub = c['nextOptionId'] == null ? null : _findStep(c['nextOptionId'] as String);
        if (sub != null && _blank(sub['label'])) sub['label'] = (c['label'] as String? ?? '').trim();
      }
    }
  }

  String _extraText(Object? price, Object? minutes) {
    final p = (price as num?) ?? 0;
    final m = (minutes as num?) ?? 0;
    final parts = <String>[];
    if (p != 0) parts.add('${p < 0 ? '−' : '+'}${CurrencyHelper.format(p.abs().toDouble(), widget.currency)}');
    if (m != 0) parts.add('${m < 0 ? '−' : '+'}${m.abs()} min');
    return parts.join(' · ');
  }

  String _tr(AppLocalizations? l, String key, String fb, [Map<String, Object>? args]) {
    var s = l?.tr(key) ?? fb;
    if (s == key) s = fb;
    args?.forEach((k, v) => s = s.replaceAll('{$k}', '$v'));
    return s;
  }

  // ── Option cards ──

  Widget _optionsToggleCard(AppLocalizations? l) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: _OC.card, borderRadius: BorderRadius.circular(18), border: Border.all(color: _OC.line)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l?.tr('salon_service_complex') ?? 'Service avec options', style: AppText.body(16, w: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(_tr(l, 'svc_opt_optDesc', 'La cliente choisira parmi les options. Chaque option peut modifier le prix et la durée.'),
                  style: AppText.body(13.5, c: _OC.text2, h: 1.45)),
            ]),
          ),
          const SizedBox(width: 12),
          AppToggle(
            value: _isComplex,
            onChanged: (v) {
              setState(() {
                _isComplex = v;
                _showOptErrors = false;
              });
              if (v && _optionSteps.isEmpty) _addOptionStep();
              if (v) ServiceOptionsTutorialDialog.showIfNeeded(context);
            },
          ),
        ]),
      );

  List<Widget> _optionsEditor(AppLocalizations? l, {bool withPreview = true}) {
    final roots = _rootSteps;
    return [
      const SizedBox(height: 14),
      if (_isFirstRun)
        Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(color: _OC.mintSoft, borderRadius: BorderRadius.circular(14)),
          child: Text(
            _tr(l, 'svc_opt_help', 'Donnez un nom à l’étape (ex. « Longueur »), puis écrivez les choix proposés à la cliente. Laissez 0 si un choix ne change ni le prix ni la durée.'),
            style: AppText.body(13.5, h: 1.5),
          ),
        ),
      for (var i = 0; i < roots.length; i++) ...[_stepCard(l, roots[i], i), const SizedBox(height: 14)],
      _DashedBox(
        height: 54,
        color: AppColors.green,
        radius: 16,
        onTap: () => _addOptionStep(choices: 1),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.add_rounded, color: AppColors.green, size: 20),
          const SizedBox(width: 8),
          Text(l?.tr('salon_service_add_step') ?? 'Ajouter une étape', style: AppText.body(15.5, w: FontWeight.w700)),
        ]),
      ),
      if (withPreview) ...[
        const SizedBox(height: 14),
        _optionsPreview(l),
      ],
    ];
  }

  Widget _stepCard(AppLocalizations? l, Map<String, dynamic> step, int index) {
    final choices = _choicesOf(step);
    final stepErr = _showOptErrors && _blank(step['label']);
    final anyErr = stepErr ||
        (_showOptErrors &&
            choices.any((c) => _blank(c['label']) ||
                (_kindOf(c) == _ChoiceKind.sub && _subsOf(c).any((u) => _blank(u['label'])))));
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      decoration: BoxDecoration(
        color: _OC.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: anyErr ? const Color(0xFFE3B4A8) : _OC.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: AppColors.greenDark, borderRadius: BorderRadius.circular(999)),
            child: Text('${_tr(l, 'svc_opt_step', 'Étape')} ${index + 1}', style: AppText.body(12, w: FontWeight.w700, c: AppColors.cream)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(_tr(l, 'svc_opt_count', '{n} choix', {'n': choices.length}), style: AppText.body(13, c: _OC.muted))),
          IconButton(
            tooltip: _tr(l, 'svc_opt_delete', 'Supprimer'),
            onPressed: () => _confirmDeleteStep(l, step, index),
            icon: const Icon(Icons.delete_outline_rounded, size: 20, color: Color(0xFF8A8D80)),
          ),
        ]),
        TextFormField(
          key: ValueKey('step-${step['id']}'),
          initialValue: step['label'] as String? ?? '',
          onChanged: (v) => setState(() => step['label'] = v),
          style: AppText.title(24),
          decoration: InputDecoration(
            hintText: _tr(l, 'svc_opt_stepPh', 'ex. Longueur'),
            hintStyle: AppText.title(24).copyWith(color: _OC.hint),
            isDense: true,
            filled: false,
            contentPadding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
            enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: stepErr ? _OC.error : _OC.line, width: 2)),
            focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: stepErr ? _OC.error : AppColors.green, width: 2)),
          ),
        ),
        if (stepErr)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_tr(l, 'svc_opt_errStep', 'Nom de l’étape requis'), style: AppText.body(12.5, w: FontWeight.w600, c: _OC.error)),
          ),
        const SizedBox(height: 6),
        for (var ci = 0; ci < choices.length; ci++) _choiceRow(l, step, ci),
        const Divider(height: 1, color: _OC.lineSoft),
        TextButton(
          style: TextButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            alignment: AlignmentDirectional.centerStart,
            padding: const EdgeInsets.symmetric(horizontal: 2),
          ),
          onPressed: () => setState(() => _choicesOf(step).add(_newChoice())),
          child: Row(children: [
            Container(
              width: 26,
              height: 26,
              decoration: const BoxDecoration(color: _OC.mintSoft, shape: BoxShape.circle),
              child: const Icon(Icons.add_rounded, size: 17, color: AppColors.green),
            ),
            const SizedBox(width: 8),
            Text(l?.tr('salon_service_add_choice') ?? 'Ajouter un choix', style: AppText.body(15, w: FontWeight.w700, c: AppColors.green)),
          ]),
        ),
      ]),
    );
  }

  Future<void> _confirmDeleteStep(AppLocalizations? l, Map<String, dynamic> step, int index) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _OC.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(_tr(l, 'svc_opt_delTitle', 'Supprimer l’étape {n} ?', {'n': index + 1}), style: AppText.title(20)),
        content: Text(
          _tr(l, 'svc_opt_delBody', 'L’étape et ses {n} choix seront supprimés.', {'n': _choicesOf(step).length}),
          style: AppText.body(14, c: _OC.text2, h: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l?.tr('common_cancel') ?? 'Annuler', style: AppText.body(15, w: FontWeight.w700)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _OC.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(_tr(l, 'svc_opt_delete', 'Supprimer'), style: AppText.body(15, w: FontWeight.w700, c: Colors.white)),
          ),
        ],
      ),
    );
    if (ok == true) setState(() => _removeStepAndChildren(step['id'] as String));
  }

  Widget _choiceRow(AppLocalizations? l, Map<String, dynamic> step, int ci) {
    final c = _choicesOf(step)[ci];
    final kind = _kindOf(c);
    final err = _showOptErrors && _blank(c['label']);
    final hasNums = kind == _ChoiceKind.simple || kind == _ChoiceKind.sub;
    final (bBg, bFg) = _badgeColors(kind);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: ci == 0 ? Colors.transparent : _OC.lineSoft))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // name | +price | +duration — one line when wide enough
        LayoutBuilder(builder: (ctx, box) {
          final nameField = _OptField(
            key: ValueKey('c-${c['id']}'),
            initial: c['label'] as String? ?? '',
            hint: kind == _ChoiceKind.whatsapp
                ? (l?.tr('salon_service_custom_hint') ?? 'Ex: Design personnalisé')
                : _tr(l, 'svc_opt_choicePh', 'Choix {n}', {'n': ci + 1}),
            error: err,
            height: 44,
            bold: true,
            onChanged: (v) => setState(() => c['label'] = v),
          );
          if (!hasNums) return nameField;
          final nums = Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(width: 84, child: _priceField(c)),
            const SizedBox(width: 8),
            SizedBox(width: 80, child: _minutesField(c)),
          ]);
          if (box.maxWidth >= 90 + 8 + 172) return Row(children: [Expanded(child: nameField), const SizedBox(width: 8), nums]);
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [nameField, const SizedBox(height: 8), nums]);
        }),
        if (err)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_tr(l, 'svc_opt_errChoice', 'Nom du choix requis'), style: AppText.body(12.5, w: FontWeight.w600, c: _OC.error)),
          ),
        const SizedBox(height: 10),
        Row(children: [
          Material(
            color: bBg,
            shape: const StadiumBorder(),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: () => _pickChoiceType(l, step, ci),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(10, 7, 8, 7),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(_kindIcon(kind), size: 15, color: bFg),
                  const SizedBox(width: 6),
                  Text(_badgeLabel(l, c, kind), style: AppText.body(12.5, w: FontWeight.w700, c: bFg)),
                  const SizedBox(width: 4),
                  Icon(Icons.expand_more_rounded, size: 16, color: bFg.withValues(alpha: .7)),
                ]),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: kind == _ChoiceKind.whatsapp
                ? Text(_tr(l, 'svc_opt_noteWa', 'Redirige vers WhatsApp avec un récapitulatif'), style: AppText.body(12.5, c: _OC.muted, h: 1.35))
                : const SizedBox(),
          ),
          IconButton(
            onPressed: () => setState(() {
              if (c['nextOptionId'] != null) _removeStepAndChildren(c['nextOptionId'] as String);
              if (c['isGallery'] == true) _deleteAllGalleryFilesFromChoice(c);
              _choicesOf(step).removeAt(ci);
            }),
            icon: const Icon(Icons.delete_outline_rounded, size: 19, color: Color(0xFF9A9C90)),
          ),
        ]),
        if (kind == _ChoiceKind.gallery) ...[
          const SizedBox(height: 10),
          _galleryStrip(l, step, ci),
        ],
        if (c['nextOptionId'] != null) ...[
          const SizedBox(height: 10),
          _subOptionsBlock(l, c),
        ],
      ]),
    );
  }

  Widget _galleryStrip(AppLocalizations? l, Map<String, dynamic> step, int ci) {
    final items = List<Map<String, dynamic>>.from(
        ((_choicesOf(step)[ci]['galleryItems'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)));
    return Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (items.isEmpty)
        SizedBox(
          width: 160,
          child: _DashedBox(height: 52, child: Text(_tr(l, 'svc_opt_noDesign', 'Aucun design ajouté'), style: AppText.body(13, c: _OC.muted))),
        ),
      for (final it in items.take(4)) SizedBox(width: 52, height: 52, child: _DesignThumb(item: it, radius: 12, playSize: 18)),
      if (items.length > 4)
        Container(
          width: 52,
          height: 52,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: _OC.lineSoft, borderRadius: BorderRadius.circular(12)),
          child: Text('+${items.length - 4}', style: AppText.body(13, w: FontWeight.w700, c: _OC.text2)),
        ),
      OutlinedButton(
        onPressed: () => _showGalleryManager(_optionSteps.indexOf(step), ci, l),
        style: OutlinedButton.styleFrom(
          side: const BorderSide(color: AppColors.green, width: 1.5),
          foregroundColor: AppColors.green,
          minimumSize: const Size(0, 40),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: Text(l?.tr('salon_service_manage_gallery') ?? 'Gérer la galerie', style: AppText.body(13.5, w: FontWeight.w700, c: AppColors.green)),
      ),
    ]);
  }

  Widget _subOptionsBlock(AppLocalizations? l, Map<String, dynamic> c) {
    final subs = _subsOf(c);
    return Container(
      margin: const EdgeInsetsDirectional.only(start: 10),
      padding: const EdgeInsetsDirectional.only(start: 14),
      decoration: const BoxDecoration(border: BorderDirectional(start: BorderSide(color: AppColors.greenMint, width: 2))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(_tr(l, 'svc_opt_subHint', 'Ajouter des choix supplémentaires liés à cette option'), style: AppText.body(12.5, c: _OC.muted)),
        const SizedBox(height: 8),
        for (var i = 0; i < subs.length; i++) _subRow(l, c, subs, i),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: () => setState(() => _subsOf(c).add(_newChoice())),
            icon: const Icon(Icons.add_rounded, size: 17, color: AppColors.green),
            label: Text(_tr(l, 'svc_opt_addSub', 'Ajouter une sous-option'), style: AppText.body(13.5, w: FontWeight.w700, c: AppColors.green)),
          ),
        ),
      ]),
    );
  }

  Widget _subRow(AppLocalizations? l, Map<String, dynamic> parent, List<Map<String, dynamic>> subs, int i) {
    final u = subs[i];
    final err = _showOptErrors && _blank(u['label']);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: _OptField(
              key: ValueKey('u-${u['id']}'),
              initial: u['label'] as String? ?? '',
              hint: _tr(l, 'svc_opt_subPh', 'Nom de la sous-option'),
              error: err,
              height: 40,
              fontSize: 14,
              onChanged: (v) => setState(() => u['label'] = v),
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(width: 76, child: _priceField(u, height: 40, small: true)),
          const SizedBox(width: 6),
          SizedBox(width: 72, child: _minutesField(u, height: 40, small: true)),
          SizedBox(
            width: 30,
            child: IconButton(
              padding: EdgeInsets.zero,
              onPressed: () => setState(() {
                if (u['nextOptionId'] != null) _removeStepAndChildren(u['nextOptionId'] as String);
                if (u['isGallery'] == true) _deleteAllGalleryFilesFromChoice(u);
                _subsOf(parent).removeAt(i);
              }),
              icon: const Icon(Icons.close_rounded, size: 17, color: Color(0xFF9A9C90)),
            ),
          ),
        ]),
        if (err)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(_tr(l, 'svc_opt_errChoice', 'Nom du choix requis'), style: AppText.body(12, w: FontWeight.w600, c: _OC.error)),
          ),
      ]),
    );
  }

  Widget _priceField(Map<String, dynamic> c, {double height = 44, bool small = false}) => _SignedField(
        key: ValueKey('p-${c['id']}'),
        initial: (c['priceModifier'] as num?) ?? 0,
        unit: CurrencyHelper.symbol(widget.currency),
        decimal: true,
        height: height,
        small: small,
        onChanged: (v) => setState(() => c['priceModifier'] = v),
      );

  Widget _minutesField(Map<String, dynamic> c, {double height = 44, bool small = false}) => _SignedField(
        key: ValueKey('m-${c['id']}'),
        initial: (c['durationModifier'] as num?) ?? 0,
        unit: 'min',
        height: height,
        small: small,
        onChanged: (v) => setState(() => c['durationModifier'] = v.toInt()),
      );

  IconData _kindIcon(_ChoiceKind k) => switch (k) {
        _ChoiceKind.simple => Icons.radio_button_checked_rounded,
        _ChoiceKind.whatsapp => Icons.chat_bubble_outline_rounded,
        _ChoiceKind.gallery => Icons.photo_library_outlined,
        _ChoiceKind.sub => Icons.subdirectory_arrow_right_rounded,
      };

  (Color, Color) _badgeColors(_ChoiceKind k) => switch (k) {
        _ChoiceKind.simple => (const Color(0xFFEFEAE1), const Color(0xFF4D5446)),
        _ChoiceKind.whatsapp => (_OC.waSoft, AppColors.greenDark),
        _ChoiceKind.gallery => (AppColors.greenMint, AppColors.greenDark),
        _ChoiceKind.sub => (AppColors.greenDark, AppColors.cream),
      };

  String _badgeLabel(AppLocalizations? l, Map<String, dynamic> c, _ChoiceKind k) => switch (k) {
        _ChoiceKind.simple => _tr(l, 'svc_opt_bSimple', 'Simple'),
        _ChoiceKind.whatsapp => _tr(l, 'svc_opt_bWa', 'WhatsApp'),
        _ChoiceKind.gallery => ((c['galleryItems'] as List?)?.length ?? 0) == 1
            ? _tr(l, 'svc_opt_bGal_one', 'Galerie · 1 design', const {})
            : _tr(l, 'svc_opt_bGal', 'Galerie · {n} designs', {'n': (c['galleryItems'] as List?)?.length ?? 0}),
        _ChoiceKind.sub => _tr(l, 'svc_opt_bSub', 'Sous-options · {n}', {'n': _subsOf(c).length}),
      };

  String _kindTitle(AppLocalizations? l, _ChoiceKind k) => switch (k) {
        _ChoiceKind.simple => _tr(l, 'svc_opt_tSimple', 'Choix simple'),
        _ChoiceKind.whatsapp => _tr(l, 'svc_opt_tWa', 'Choix personnalisé → WhatsApp'),
        _ChoiceKind.gallery => _tr(l, 'svc_opt_tGal', 'Galerie de designs'),
        _ChoiceKind.sub => _tr(l, 'svc_opt_tSub', 'Sous-options'),
      };

  String _kindDesc(AppLocalizations? l, _ChoiceKind k) => switch (k) {
        _ChoiceKind.simple => _tr(l, 'svc_opt_dSimple', 'Un nom, un supplément de prix et un supplément de durée.'),
        _ChoiceKind.whatsapp => _tr(l, 'svc_opt_dWa', 'La cliente est redirigée vers WhatsApp avec un récapitulatif. Pas de prix ni de durée.'),
        _ChoiceKind.gallery => _tr(l, 'svc_opt_dGal', 'La cliente choisit un design parmi les photos et vidéos du salon. Chaque design a son prix et sa durée.'),
        _ChoiceKind.sub => _tr(l, 'svc_opt_dSub', 'Ce choix ouvre des choix supplémentaires liés à lui.'),
      };

  /// Explicit type picker (replaces the old hidden « ⋮ » menu).
  Future<void> _pickChoiceType(AppLocalizations? l, Map<String, dynamic> step, int ci) async {
    final c = _choicesOf(step)[ci];
    final current = _kindOf(c);
    // Large screens: centered dialog instead of a bottom sheet.
    final wide = isWideLayout(context);
    Widget picker(BuildContext ctx) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, wide ? 16 : 10, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (!wide) const _Grabber(),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
              child: Text(_tr(l, 'svc_opt_typeTitle', 'Type de choix'), style: AppText.title(21)),
            ),
            for (final k in _ChoiceKind.values)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => Navigator.pop(ctx, k),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: current == k ? const Color(0xFFF1F7EC) : _OC.card,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: current == k ? AppColors.green : _OC.lineSoft, width: 1.5),
                    ),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(color: _OC.mintSoft, borderRadius: BorderRadius.circular(12)),
                        child: Icon(_kindIcon(k), size: 20, color: AppColors.greenDark),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(_kindTitle(l, k), style: AppText.body(15, w: FontWeight.w700)),
                          const SizedBox(height: 3),
                          Text(_kindDesc(l, k), style: AppText.body(13, c: _OC.text2, h: 1.4)),
                        ]),
                      ),
                      if (current == k)
                        const Padding(padding: EdgeInsets.only(top: 10), child: Icon(Icons.check_rounded, color: AppColors.green)),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
      );
    final picked = wide
        ? await showDialog<_ChoiceKind>(
            context: context,
            builder: (ctx) => Dialog(
              backgroundColor: _OC.card,
              insetPadding: const EdgeInsets.all(24),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: SingleChildScrollView(child: picker(ctx)),
              ),
            ),
          )
        : await showModalBottomSheet<_ChoiceKind>(
            context: context,
            backgroundColor: _OC.card,
            isScrollControlled: true,
            shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
            builder: picker,
          );
    if (picked == null || picked == current) return;
    setState(() {
      // Leave the current type (same clean-up as before: sub-step removed,
      // gallery files deleted from Storage).
      if (picked != _ChoiceKind.sub && c['nextOptionId'] != null) {
        _removeStepAndChildren(c['nextOptionId'] as String);
        c['nextOptionId'] = null;
      }
      if (picked != _ChoiceKind.gallery && c['isGallery'] == true) {
        _deleteAllGalleryFilesFromChoice(c);
        c['isGallery'] = false;
        c.remove('galleryItems');
      }
      c['isCustom'] = picked == _ChoiceKind.whatsapp;
      switch (picked) {
        case _ChoiceKind.simple:
          break;
        case _ChoiceKind.whatsapp:
        case _ChoiceKind.gallery:
          c['priceModifier'] = 0;
          c['durationModifier'] = 0;
          if (picked == _ChoiceKind.gallery) {
            c['isGallery'] = true;
            c['galleryItems'] = c['galleryItems'] ?? <Map<String, dynamic>>[];
          }
        case _ChoiceKind.sub:
          final id = 'step_${DateTime.now().millisecondsSinceEpoch}';
          _optionSteps.add({'id': id, 'label': '', 'choices': <Map<String, dynamic>>[_newChoice()]});
          c['nextOptionId'] = id;
      }
    });
  }

  // ── « Ce que verra la cliente » ──

  Widget _optionsPreview(AppLocalizations? l) {
    const muted = Color(0xFF9C9D91);
    // Also shown in the large-screen right column when the service has no
    // options: there are then no steps to preview.
    final roots = _isComplex ? _rootSteps : const <Map<String, dynamic>>[];
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(color: AppColors.greenDark, borderRadius: BorderRadius.circular(20)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          onTap: () => setState(() => _previewOpen = !_previewOpen),
          child: SizedBox(
            height: 48,
            child: Row(children: [
              const SizedBox(width: 12),
              const Icon(Icons.visibility_outlined, color: AppColors.greenMint, size: 19),
              const SizedBox(width: 10),
              Expanded(child: Text(_tr(l, 'svc_opt_previewTitle', 'Ce que verra la cliente'), style: AppText.title(17).copyWith(color: AppColors.cream))),
              AnimatedRotation(
                turns: _previewOpen ? .5 : 0,
                duration: const Duration(milliseconds: 200),
                child: const Icon(Icons.expand_more_rounded, color: AppColors.greenMint),
              ),
              const SizedBox(width: 8),
            ]),
          ),
        ),
        if (_previewOpen)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: AppColors.cream, borderRadius: BorderRadius.circular(15)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(_tr(l, 'svc_opt_previewSub', 'Aperçu au moment de la réservation, mis à jour pendant la saisie.'), style: AppText.body(12, c: _OC.muted)),
              for (var si = 0; si < roots.length; si++) ...[
                const SizedBox(height: 16),
                Row(children: [
                  Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(color: AppColors.green, shape: BoxShape.circle),
                    child: Text('${si + 1}', style: AppText.body(12, w: FontWeight.w700, c: Colors.white)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _blank(roots[si]['label']) ? _tr(l, 'svc_opt_untitledStep', 'Étape sans nom') : roots[si]['label'] as String,
                      style: AppText.title(17).copyWith(color: _blank(roots[si]['label']) ? muted : AppColors.greenDark),
                    ),
                  ),
                ]),
                for (var ci = 0; ci < _choicesOf(roots[si]).length; ci++) _previewChoice(l, _choicesOf(roots[si])[ci], ci == 0),
              ],
            ]),
          ),
      ]),
    );
  }

  Widget _previewChoice(AppLocalizations? l, Map<String, dynamic> c, bool selected) {
    const muted = Color(0xFF9C9D91);
    final kind = _kindOf(c);
    final items = (c['galleryItems'] as List?) ?? const [];
    final extra = switch (kind) {
      _ChoiceKind.gallery => items.length == 1
          ? _tr(l, 'svc_opt_designs_one', '1 design', const {})
          : _tr(l, 'svc_opt_designs', '{n} designs', {'n': items.length}),
      _ChoiceKind.whatsapp => '',
      _ => _extraText(c['priceModifier'], c['durationModifier']),
    };
    final subs = c['nextOptionId'] != null ? _subsOf(c) : const <Map<String, dynamic>>[];
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _OC.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: selected ? AppColors.green : Colors.transparent, width: 1.5),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 16,
            height: 16,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: selected ? AppColors.green : const Color(0xFFB9B8AA), width: 2),
            ),
            child: selected ? Container(width: 8, height: 8, decoration: const BoxDecoration(color: AppColors.green, shape: BoxShape.circle)) : null,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _blank(c['label']) ? _tr(l, 'svc_opt_untitledChoice', 'Choix sans nom') : c['label'] as String,
              style: AppText.body(14, w: FontWeight.w600, c: _blank(c['label']) ? muted : AppColors.greenDark),
            ),
          ),
          if (kind == _ChoiceKind.whatsapp)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: _OC.waSoft, borderRadius: BorderRadius.circular(999)),
              child: Text('WhatsApp', style: AppText.body(11.5, w: FontWeight.w700)),
            ),
          if (extra.isNotEmpty)
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(extra, style: AppText.body(12.5, w: FontWeight.w600, c: AppColors.green)),
            ),
        ]),
        if (kind == _ChoiceKind.gallery && items.isNotEmpty)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 26, top: 6),
            child: Wrap(spacing: 6, children: [
              for (final it in items.take(5))
                SizedBox(width: 38, height: 38, child: _DesignThumb(item: Map<String, dynamic>.from(it as Map), radius: 9, playSize: 13)),
            ]),
          ),
        if (subs.isNotEmpty)
          Container(
            margin: const EdgeInsetsDirectional.only(start: 7, top: 6),
            padding: const EdgeInsetsDirectional.only(start: 14),
            decoration: const BoxDecoration(border: BorderDirectional(start: BorderSide(color: AppColors.greenMint, width: 2))),
            child: Column(children: [
              for (final u in subs)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    Container(
                      width: 13,
                      height: 13,
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(4), border: Border.all(color: const Color(0xFFB9B8AA), width: 1.8)),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _blank(u['label']) ? _tr(l, 'svc_opt_untitledChoice', 'Choix sans nom') : u['label'] as String,
                        style: AppText.body(13, c: _blank(u['label']) ? muted : AppColors.greenDark),
                      ),
                    ),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(_extraText(u['priceModifier'], u['durationModifier']), style: AppText.body(12, w: FontWeight.w600, c: AppColors.green)),
                    ),
                  ]),
                ),
            ]),
          ),
      ]),
    );
  }

  // ── Gallery ──

  void _showGalleryManager(int stepIdx, int choiceIdx, AppLocalizations? l) {
    final ch = _choicesOf(_optionSteps[stepIdx]);
    final items = List<Map<String, dynamic>>.from(
        ((ch[choiceIdx]['galleryItems'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)));
    final choiceName = ch[choiceIdx]['label'] as String? ?? '';

    // Large screens: centered dialog instead of a bottom sheet.
    final wide = isWideLayout(context);
    Widget manager(BuildContext _) => StatefulBuilder(
        builder: (ctx, setModalState) => ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * (wide ? .8 : .86)),
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, wide ? 16 : 10, 16, 16),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (!wide) const _Grabber(),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(l?.tr('salon_service_gallery_title') ?? 'Galerie de designs', style: AppText.title(21)),
                      Text(choiceName.trim().isEmpty ? _tr(l, 'svc_opt_untitledChoice', 'Choix sans nom') : choiceName,
                          style: AppText.body(13, c: _OC.muted)),
                    ]),
                  ),
                  IconButton.filledTonal(
                    onPressed: () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close_rounded),
                    style: IconButton.styleFrom(backgroundColor: AppColors.cream),
                  ),
                ]),
                const SizedBox(height: 12),
                Flexible(
                  child: items.isEmpty
                      ? _DashedBox(
                          height: 150,
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.image_outlined, color: _OC.muted, size: 26),
                            const SizedBox(height: 8),
                            Text(_tr(l, 'svc_opt_noDesign', 'Aucun design ajouté'), style: AppText.body(14, w: FontWeight.w600, c: _OC.muted)),
                          ]),
                        )
                      : GridView.builder(
                          shrinkWrap: true,
                          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 130,
                            mainAxisSpacing: 10,
                            crossAxisSpacing: 10,
                            childAspectRatio: .72,
                          ),
                          itemCount: items.length,
                          itemBuilder: (_, i) {
                            final it = items[i];
                            return InkWell(
                              onTap: () => _editGalleryItem(ctx, setModalState, items, i, ch, choiceIdx, stepIdx, l),
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                AspectRatio(
                                  aspectRatio: 1,
                                  child: Stack(fit: StackFit.expand, children: [
                                    _DesignThumb(item: it, radius: 12, playSize: 22),
                                    // Delete (kept from the previous editor).
                                    PositionedDirectional(
                                      top: 4,
                                      end: 4,
                                      child: GestureDetector(
                                        onTap: () => setModalState(() {
                                          _deleteGalleryFileFromStorage(Map<String, dynamic>.from(items[i]));
                                          items.removeAt(i);
                                          ch[choiceIdx]['galleryItems'] = items;
                                          setState(() {});
                                        }),
                                        child: Container(
                                          width: 26,
                                          height: 26,
                                          decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                                          child: const Icon(Icons.close_rounded, size: 15, color: Colors.white),
                                        ),
                                      ),
                                    ),
                                  ]),
                                ),
                                const SizedBox(height: 5),
                                Text(_blank(it['label']) ? '—' : it['label'] as String,
                                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body(13, w: FontWeight.w600)),
                                Directionality(
                                  textDirection: TextDirection.ltr,
                                  child: Text(_extraText(it['priceModifier'], it['durationModifier']),
                                      style: AppText.body(12, w: FontWeight.w600, c: AppColors.green)),
                                ),
                              ]),
                            );
                          },
                        ),
                ),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                    child: _BigButton(
                      label: l?.tr('gallery_add_photo') ?? 'Photo',
                      icon: Icons.add_rounded,
                      bg: AppColors.greenDark,
                      fg: AppColors.cream,
                      onTap: () => _pickGalleryItem(ctx, setModalState, stepIdx, choiceIdx, ch, items, l, false),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: widget.isPremium
                        ? _BigButton(
                            label: l?.tr('gallery_add_video') ?? 'Vidéo',
                            icon: Icons.add_rounded,
                            bg: Colors.transparent,
                            fg: AppColors.greenDark,
                            border: AppColors.greenDark,
                            onTap: () => _pickGalleryItem(ctx, setModalState, stepIdx, choiceIdx, ch, items, l, true),
                          )
                        : _BigButton(
                            label: l?.tr('gallery_add_video') ?? 'Vidéo',
                            icon: Icons.lock_outline_rounded,
                            bg: _OC.lineSoft,
                            fg: const Color(0xFF7C7F73),
                            trailing: const _BusinessPill(),
                          ),
                  ),
                ]),
                if (!widget.isPremium)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(_tr(l, 'svc_opt_videoLocked', 'Les vidéos sont réservées au plan Business.'),
                        textAlign: TextAlign.center, style: AppText.body(12.5, c: _OC.muted)),
                  ),
              ]),
            ),
          ),
        ),
      );

    if (wide) {
      showDialog(
        context: context,
        builder: (dc) => Dialog(
          backgroundColor: _OC.card,
          insetPadding: const EdgeInsets.all(24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: manager(dc),
          ),
        ),
      );
      return;
    }
    showModalBottomSheet(
      context: context,
      backgroundColor: _OC.card,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: manager,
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
    final labelCtrl = TextEditingController(text: item['label']?.toString() ?? '');
    final priceCtrl = TextEditingController(text: '${item['priceModifier'] ?? 0}');
    final durationCtrl = TextEditingController(text: '${item['durationModifier'] ?? 0}');
    final confirmed = await _designDetailsDialog(
      ctx,
      l,
      previewUrl: (item['thumbnailUrl'] ?? item['url'] ?? '') as String,
      isVideo: item['isVideo'] == true,
      labelCtrl: labelCtrl,
      priceCtrl: priceCtrl,
      durationCtrl: durationCtrl,
      confirmLabel: l?.tr('common_save') ?? 'Enregistrer',
    );
    if (confirmed == true) {
      setModalState(() {
        items[index] = {
          ...item,
          'label': labelCtrl.text.trim().isEmpty ? (item['label'] ?? 'Design ${index + 1}') : labelCtrl.text.trim(),
          'priceModifier': _numOf(priceCtrl.text),
          'durationModifier': _numOf(durationCtrl.text).toInt(),
        };
        ch[choiceIdx]['galleryItems'] = items;
      });
      setState(() {});
    }
  }

  /// Signed number from a field: int when whole, double otherwise.
  num _numOf(String text) {
    final v = parseDecimal(text.replaceAll('−', '-')) ?? 0.0;
    return v == v.roundToDouble() ? v.toInt() : v;
  }

  /// « Détails du design » : large preview (whole image), name, ± price, ± min.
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
      barrierColor: const Color(0x8C1E241B),
      builder: (dc) => Dialog(
        backgroundColor: _OC.card,
        insetPadding: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(l?.tr('salon_service_gallery_item_title') ?? 'Détails du design', style: AppText.title(20)),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  height: 260,
                  color: const Color(0xFF1E241B),
                  child: Stack(fit: StackFit.expand, children: [
                    Image.network(
                      previewUrl,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const Icon(Icons.image_outlined, color: _OC.muted, size: 36),
                    ),
                    if (isVideo) const Center(child: Icon(Icons.play_arrow_rounded, color: _OC.card, size: 40)),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(_tr(l, 'svc_opt_designName', 'Nom du design'), style: AppText.body(13, w: FontWeight.w600, c: _OC.text2)),
              ),
              _OptField(
                initial: labelCtrl.text,
                hint: _tr(l, 'svc_opt_designPh', 'ex. Fleurs'),
                height: 46,
                onChanged: (v) => labelCtrl.text = v,
              ),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: _SignedField(
                    initial: _numOf(priceCtrl.text),
                    unit: CurrencyHelper.symbol(widget.currency),
                    decimal: true,
                    height: 46,
                    onChanged: (v) => priceCtrl.text = '$v',
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _SignedField(
                    initial: _numOf(durationCtrl.text),
                    unit: 'min',
                    height: 46,
                    onChanged: (v) => durationCtrl.text = '${v.toInt()}',
                  ),
                ),
              ]),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(
                  child: _BigButton(
                    label: l?.tr('common_cancel') ?? 'Annuler',
                    bg: Colors.transparent,
                    fg: AppColors.greenDark,
                    border: const Color(0xFFD8D0C1),
                    onTap: () => Navigator.pop(dc, false),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _BigButton(label: confirmLabel, bg: AppColors.green, fg: Colors.white, onTap: () => Navigator.pop(dc, true)),
                ),
              ]),
            ]),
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
    XFile fileToUpload = picked;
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
      final ext = MediaCompressor.extOf(fileToUpload, isVideo ? 'mp4' : 'jpg');

      // Upload main file with progress.
      // Cache-Control: 7 days — clients re-viewing the same gallery media
      // cache it locally instead of re-downloading from Storage (saves egress).
      final storageRef = FirebaseStorage.instance.ref()
          .child('salons/$uid/designs/$ts.$ext');
      final uploadTask = await MediaCompressor.startUpload(
        storageRef,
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
      if (isVideo && !kIsWeb) {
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
            'priceModifier': _numOf(priceCtrl.text),
            'durationModifier': _numOf(durationCtrl.text).toInt(),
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

// ── Options editor components (design « Service avec options ») ──

enum _ChoiceKind { simple, whatsapp, gallery, sub }

/// Extra tones of the options design (on top of [AppColors]).
class _OC {
  static const card = Color(0xFFFFFDF9);
  static const mintSoft = Color(0xFFE3F0DB);
  static const waSoft = Color(0xFFDCEFD2);
  static const line = Color(0xFFE4DCCD);
  static const lineSoft = Color(0xFFEFE9DE);
  static const muted = Color(0xFF6E7366);
  static const text2 = Color(0xFF5C6356);
  static const hint = Color(0xFFA9AA9D);
  static const error = Color(0xFFB3402A);
  static const errorBg = Color(0xFFFBEDE9);
}

class _Grabber extends StatelessWidget {
  const _Grabber();
  @override
  Widget build(BuildContext context) => Center(
        child: Container(width: 40, height: 5, decoration: BoxDecoration(color: const Color(0xFFD8D0C1), borderRadius: BorderRadius.circular(3))),
      );
}

class _OptField extends StatelessWidget {
  final String initial, hint;
  final bool error, bold;
  final double height, fontSize;
  final ValueChanged<String> onChanged;
  const _OptField({
    super.key,
    required this.initial,
    required this.hint,
    required this.onChanged,
    this.error = false,
    this.bold = false,
    this.height = 46,
    this.fontSize = 15,
  });

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(11);
    return SizedBox(
      height: height,
      child: TextFormField(
        initialValue: initial,
        onChanged: onChanged,
        style: AppText.body(fontSize, w: bold ? FontWeight.w600 : FontWeight.w500),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: AppText.body(fontSize, c: _OC.hint),
          filled: true,
          fillColor: error ? _OC.errorBg : AppColors.cream,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          enabledBorder: OutlineInputBorder(borderRadius: r, borderSide: BorderSide(color: error ? _OC.error : Colors.transparent, width: 1.5)),
          focusedBorder: OutlineInputBorder(borderRadius: r, borderSide: BorderSide(color: error ? _OC.error : AppColors.green, width: 1.5)),
        ),
      ),
    );
  }
}

/// Supplement field: [+] value unit. The « + » button adds 1; never negative.
class _SignedField extends StatefulWidget {
  final num initial;
  final String unit;
  final bool decimal, small;
  final double height;
  final ValueChanged<num> onChanged;
  const _SignedField({
    super.key,
    required this.initial,
    required this.unit,
    required this.onChanged,
    this.decimal = false,
    this.small = false,
    this.height = 44,
  });

  @override
  State<_SignedField> createState() => _SignedFieldState();
}

class _SignedFieldState extends State<_SignedField> {
  late final _ctrl = TextEditingController(text: widget.initial <= 0 ? '' : formatDecimal(widget.initial));

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _emit() {
    final v = parseDecimal(_ctrl.text) ?? 0.0;
    widget.onChanged(v == v.roundToDouble() ? v.toInt() : v);
  }

  @override
  Widget build(BuildContext context) {
    final fs = widget.small ? 14.0 : 15.0;
    return Container(
      height: widget.height,
      padding: const EdgeInsetsDirectional.only(start: 4, end: 8),
      decoration: BoxDecoration(color: AppColors.cream, borderRadius: BorderRadius.circular(11)),
      child: Row(children: [
        InkWell(
          onTap: () {
            final v = (parseDecimal(_ctrl.text) ?? 0.0) + 1;
            final t = formatDecimal(v);
            _ctrl.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
            _emit();
          },
          borderRadius: BorderRadius.circular(7),
          child: Container(
            width: widget.small ? 22 : 24,
            height: widget.small ? 28 : 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: _OC.card, borderRadius: BorderRadius.circular(7)),
            child: Text('+', style: AppText.body(fs, w: FontWeight.w700, c: AppColors.green)),
          ),
        ),
        Expanded(
          child: TextField(
            controller: _ctrl,
            onChanged: (v) {
              final clean = v.replaceAll(',', '.').replaceAll(RegExp(widget.decimal ? r'[^0-9.]' : r'[^0-9]'), '');
              if (clean != v) {
                _ctrl.value = TextEditingValue(text: clean, selection: TextSelection.collapsed(offset: clean.length));
              }
              _emit();
            },
            keyboardType: TextInputType.numberWithOptions(decimal: widget.decimal),
            textAlign: TextAlign.center,
            textDirection: TextDirection.ltr,
            style: AppText.body(fs, w: FontWeight.w600),
            decoration: InputDecoration(
              hintText: '0',
              hintStyle: AppText.body(fs, c: _OC.hint),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              filled: false,
              isDense: true,
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ),
        Text(widget.unit, style: AppText.body(widget.small ? 11.5 : 12, c: _OC.muted)),
      ]),
    );
  }
}

/// Gallery item thumbnail (network image, play icon for videos).
class _DesignThumb extends StatelessWidget {
  final Map<String, dynamic> item;
  final double radius, playSize;
  const _DesignThumb({required this.item, required this.radius, required this.playSize});

  @override
  Widget build(BuildContext context) {
    final url = (item['thumbnailUrl'] ?? item['url'] ?? '') as String;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(fit: StackFit.expand, children: [
        if (url.isNotEmpty)
          Image.network(url, fit: BoxFit.cover, errorBuilder: (_, _, _) => const ColoredBox(color: Color(0xFFD9CBB4)))
        else
          const ColoredBox(color: Color(0xFFD9CBB4)),
        if (item['isVideo'] == true) Center(child: Icon(Icons.play_arrow_rounded, color: _OC.card, size: playSize)),
      ]),
    );
  }
}

class _BigButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Color bg, fg;
  final Color? border;
  final Widget? trailing;
  final VoidCallback? onTap;
  const _BigButton({required this.label, required this.bg, required this.fg, this.icon, this.border, this.trailing, this.onTap});

  @override
  Widget build(BuildContext context) => Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: border == null ? BorderSide.none : BorderSide(color: border!, width: 1.5),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: SizedBox(
            height: 50,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (icon != null) ...[Icon(icon, size: 18, color: fg), const SizedBox(width: 8)],
              Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: AppText.body(15, w: FontWeight.w700, c: fg))),
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
            ]),
          ),
        ),
      );
}

class _BusinessPill extends StatelessWidget {
  const _BusinessPill();
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: AppColors.greenDark, borderRadius: BorderRadius.circular(999)),
        child: Text('Business', style: AppText.body(11, w: FontWeight.w700, c: AppColors.greenMint)),
      );
}

/// Dashed border box (add a step, empty gallery).
class _DashedBox extends StatelessWidget {
  final double height, radius;
  final Color color;
  final Widget child;
  final VoidCallback? onTap;
  const _DashedBox({required this.height, required this.child, this.color = const Color(0xFFCFC5B3), this.radius = 12, this.onTap});

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        child: CustomPaint(
          painter: _DashPainter(color, radius),
          child: SizedBox(height: height, child: Center(child: child)),
        ),
      );
}

class _DashPainter extends CustomPainter {
  final Color color;
  final double radius;
  _DashPainter(this.color, this.radius);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)));
    for (final m in path.computeMetrics()) {
      for (double d = 0; d < m.length; d += 9) {
        canvas.drawPath(m.extractPath(d, d + 5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashPainter o) => o.color != color || o.radius != radius;
}
