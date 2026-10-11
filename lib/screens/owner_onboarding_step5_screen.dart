import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/team_member_model.dart';
import '../providers/team_providers.dart';
import '../services/database_service.dart';
import '../services/onboarding_progress.dart';
import '../services/plan_config.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../services/app_localizations.dart';
import '../widgets/country_phone_field.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import '../widgets/employee_code_widget.dart';
import '../widgets/member_avatar.dart';
import 'owner_onboarding_step1_screen.dart'
    show OnboardingStepScaffold, OnboardingPrimaryButton;
import 'owner_onboarding_step4_screen.dart';

class OwnerOnboardingStep5Screen extends StatefulWidget {
  const OwnerOnboardingStep5Screen({super.key, required this.salonData});
  final Map<String, dynamic> salonData;

  @override
  State<OwnerOnboardingStep5Screen> createState() =>
      _OwnerOnboardingStep5ScreenState();
}

class _OwnerOnboardingStep5ScreenState
    extends State<OwnerOnboardingStep5Screen> {
  final List<TeamMemberModel> _members = [];
  bool _loading = true;

  String get _salonId =>
      (widget.salonData['ownerId'] as String?) ?? '';

  String get _plan =>
      (widget.salonData['plan'] as String?) ?? PlanConfig.planFree;

  bool get _isFreePlan => _plan == PlanConfig.planFree;

  bool get _atFreeCap =>
      _isFreePlan && _members.length >= PlanConfig.freeTeamMemberCap;

  @override
  void initState() {
    super.initState();
    _loadExistingMembers();
  }

  Future<void> _loadExistingMembers() async {
    try {
      if (_salonId.isEmpty) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      final existing = await DatabaseService().getTeamMembers(_salonId).first;
      if (mounted) {
        setState(() {
          _members.clear();
          _members.addAll(existing);
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _goToServices() {
    if (_members.isEmpty) {
      final l = AppLocalizations.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l?.tr('onboarding_step5_error_empty') ?? 'Veuillez ajouter au moins un employé'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    OnboardingProgress.save(
        step: 6, stepName: 'services', data: widget.salonData);
    // push (not pushReplacement): when this step is the router's home
    // route (resumed onboarding), replacing it removed the root and left
    // the owner stuck on the success screen.
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => OwnerOnboardingStep4Screen(
          salonData: widget.salonData,
          teamMembers: _members,
        ),
      ),
    );
  }

  void _showAddMemberSheet() {
    if (_atFreeCap) {
      _showFreeCapDialog();
      return;
    }
    Widget sheet() => _OnboardingMemberSheet(
          salonId: _salonId,
          onAdded: (member) {
            setState(() => _members.add(member));
          },
        );
    // Tablet: centered dialog (max 600 px). Phone: bottom sheet as before.
    if (isTablet(context)) {
      showDialog(
        context: context,
        builder: (_) => Dialog(
          insetPadding: const EdgeInsets.all(24),
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.sheet)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: sheet(),
          ),
        ),
      );
      return;
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => sheet(),
    );
  }

  void _showFreeCapDialog() {
    final l = AppLocalizations.of(context);
    showDialog(
      context: context,
      builder: (dCtx) => AlertDialog(
        icon: Container(
          width: 56,
          height: 56,
          decoration: const BoxDecoration(
            color: AppColors.amberBg,
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.group_add_outlined,
              color: AppColors.amberFg, size: 28),
        ),
        title: Text(
          l?.tr('team_cap_title') ?? 'Limite du plan Free',
          textAlign: TextAlign.center,
          style: AppText.title(21),
        ),
        content: Text(
          l?.tr('team_cap_body') ??
              'Le plan Free autorise jusqu\'à 5 employés. Passez au plan Essentiel pour une équipe illimitée (1 mois offert).',
          textAlign: TextAlign.center,
          style: AppText.body(14, c: AppColors.textMuted, h: 1.5),
        ),
        actions: [
          PrimaryButton(
            l?.tr('common_ok') ?? 'OK',
            height: 48,
            onTap: () => Navigator.pop(dCtx),
          ),
        ],
      ),
    );
  }

  void _deleteMember(int index) async {
    final member = _members[index];
    try {
      if (member.id.isNotEmpty) {
        await DatabaseService()
            .deleteTeamMember(_salonId, member.id);
      }
      setState(() => _members.removeAt(index));
    } catch (e) {
      if (mounted) {
        final l = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text((l?.tr('common_error') ?? 'Erreur : {error}').replaceAll('{error}', '$e'))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return OnboardingStepScaffold(
      step: 5,
      stepLabel: l?.tr('onboarding_step5_step') ?? 'Étape 5 sur 6',
      title: l?.tr('onboarding_step5_title') ?? 'Votre Équipe',
      subtitle: l?.tr('onboarding_step5_subtitle') ??
          'Ajoutez au moins un membre de votre équipe.',
      children: [
        // Members list
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Center(
              child: CircularProgressIndicator(color: AppColors.green),
            ),
          )
        else if (_members.isEmpty)
          EmptyState(
            icon: Icons.groups_outlined,
            title: l?.tr('onboarding_step5_empty_title') ??
                'Aucun membre ajouté',
            text: l?.tr('onboarding_step5_empty_subtitle') ??
                'Au moins un employé est requis pour continuer',
          )
        else
          DividedList(
            children: [
              for (var i = 0; i < _members.length; i++)
                ListRow(
                  leading: MemberAvatar(
                    name: _members[i].name,
                    photoUrl: _members[i].photoUrl,
                    radius: 21,
                  ),
                  title: _members[i].name,
                  subtitle: _members[i].role == 'gerant'
                      ? (l?.tr('team_role_manager') ?? 'Gérant(e)')
                      : (l?.tr('team_role_member') ?? 'Employé(e)'),
                  trailing: RoundIconButton(
                    icon: Icons.close_rounded,
                    bg: AppColors.redBg,
                    fg: AppColors.redFg,
                    size: 40,
                    onTap: () => _deleteMember(i),
                  ),
                ),
            ],
          ),

        // Add member button
        OutlineButton(
          l?.tr('onboarding_step5_add') ?? 'Ajouter un membre',
          icon: Icons.person_add_alt_1_outlined,
          onTap: _showAddMemberSheet,
        ),
        if (_isFreePlan)
          Row(
            children: [
              const Icon(Icons.info_outline_rounded,
                  size: 15, color: AppColors.textMuted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  (l?.tr('onb_team_free_cap_hint') ??
                          'Jusqu\'à {count} membres sur Free')
                      .replaceAll(
                          '{count}', '${PlanConfig.freeTeamMemberCap}'),
                  style: AppText.body(13,
                      w: FontWeight.w600, c: AppColors.textMuted),
                ),
              ),
            ],
          ),

        // Continue — greyed while the team is empty (tap still explains why).
        PrimaryButton(
          l?.tr('onboarding_step5_continue') ?? 'Continuer vers les services',
          icon: Icons.arrow_forward_rounded,
          color: _members.isEmpty ? AppColors.textDisabled : AppColors.green,
          onTap: _goToServices,
        ),
      ],
    );
  }
}

// ─── Inline Form Sheet for Onboarding ────────────────────────────────────────

class _OnboardingMemberSheet extends StatefulWidget {
  const _OnboardingMemberSheet(
      {required this.salonId, required this.onAdded});
  final String salonId;
  final void Function(TeamMemberModel) onAdded;

  @override
  State<_OnboardingMemberSheet> createState() =>
      _OnboardingMemberSheetState();
}

class _OnboardingMemberSheetState extends State<_OnboardingMemberSheet> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  final _pinConfirmCtrl = TextEditingController();
  String? _phoneE164;
  String? _phoneError;
  String _role = 'member';
  bool _saving = false;
  bool _showPin = false;

  // Gérants log in with their own WhatsApp code since 2026-05-30: no
  // profile PIN to collect at onboarding anymore (same as the team screen).
  bool get _needsPin => false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _pinCtrl.dispose();
    _pinConfirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    // WhatsApp number is mandatory at creation — we use it to wa.me the
    // login code immediately after the member is saved.
    if (_phoneE164 == null || _phoneE164!.length < 6) {
      // Show the error INSIDE the sheet — a SnackBar from the parent
      // ScaffoldMessenger renders BEHIND the modal bottom sheet and is
      // invisible, so the owner saw nothing happen on tap.
      final l = AppLocalizations.of(context);
      setState(() => _phoneError = l?.tr('team_phone_required') ??
          'Le numéro WhatsApp est obligatoire pour envoyer le code de connexion à l\'employé.');
      return;
    }
    setState(() => _saving = true);
    try {
      final draft = TeamMemberModel(
        id: '',
        salonId: widget.salonId,
        name: _nameCtrl.text.trim(),
        role: _role,
        pinHash: _needsPin ? hashPin(_pinCtrl.text.trim()) : '',
        phone: _phoneE164,
        isActive: true,
        createdAt: DateTime.now(),
      );
      final saved = await DatabaseService().addTeamMember(draft);
      widget.onAdded(saved);
      // Auto-launch WhatsApp with the login code pre-filled. Owner
      // just hits Send. Best-effort: if the platform refuses to launch
      // wa.me (e.g. WhatsApp not installed on a tablet), the owner can
      // still copy/share the code via the existing UI from the team
      // screen. We don't block onboarding flow.
      if (mounted) {
        await showEmployeeCodeSheet(
          context: context,
          salonId: widget.salonId,
          memberId: saved.id,
          memberName: saved.name,
          employeeWhatsapp: _phoneE164,
        );
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        final l = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text((l?.tr('common_error') ?? 'Erreur : {error}').replaceAll('{error}', '$e')),
              backgroundColor: Colors.red,
              behavior: SnackBarBehavior.floating),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius:
              BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 28),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l?.tr('onboarding_step5_sheet_title') ??
                            'Ajouter un membre',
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
                const SizedBox(height: 18),
                FieldLabel(l?.tr('team_name_label') ?? 'Nom complet *'),
                TextFormField(
                  controller: _nameCtrl,
                  style: AppText.body(14.5, w: FontWeight.w600),
                  decoration: _inputDeco(
                      l?.tr('onb_member_name_hint') ?? 'Ex: Sophie Martin'),
                  validator: (v) =>
                      v == null || v.trim().isEmpty ? (l?.tr('common_required') ?? 'Requis') : null,
                ),
                const SizedBox(height: 14),
                FieldLabel(l?.tr('team_role_label') ?? 'Rôle *'),
                Segmented(
                  items: [
                    l?.tr('team_role_member') ?? 'Employé(e)',
                    l?.tr('team_role_manager') ?? 'Gérant(e)',
                  ],
                  selected: _role == 'gerant' ? 1 : 0,
                  onSelect: (i) => setState(() {
                    _role = i == 1 ? 'gerant' : 'member';
                    if (!_needsPin) {
                      _pinCtrl.clear();
                      _pinConfirmCtrl.clear();
                    }
                  }),
                ),
                const SizedBox(height: 14),
                FieldLabel(
                    l?.tr('team_phone_label_create') ?? 'Téléphone WhatsApp *'),
                CountryPhoneField(
                  initialE164: _phoneE164,
                  hintText: '612345678',
                  onChanged: (e164) => setState(() {
                    _phoneE164 = e164;
                    _phoneError = null; // clear the error as soon as they type
                  }),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _phoneError ??
                        (l?.tr('team_phone_helper_create') ??
                            'On enverra automatiquement le code de connexion par WhatsApp.'),
                    style: AppText.body(
                      12,
                      w: FontWeight.w600,
                      c: _phoneError != null
                          ? AppColors.redFg
                          : AppColors.textMuted,
                    ),
                  ),
                ),
                // PIN fields only for gérant
                if (_needsPin) ...[
                  const SizedBox(height: 14),
                  FieldLabel(l?.tr('team_pin_label_new') ?? 'PIN 6 chiffres *'),
                  TextFormField(
                    controller: _pinCtrl,
                    obscureText: !_showPin,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                    decoration: _inputDeco('••••••').copyWith(
                      suffixIcon: IconButton(
                        icon: Icon(_showPin
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined),
                        onPressed: () =>
                            setState(() => _showPin = !_showPin),
                      ),
                    ),
                    validator: (v) {
                      if (!_needsPin) return null;
                      if (v == null || v.length != 6) {
                        return l?.tr('team_pin_error_length') ?? 'Le PIN doit contenir exactement 6 chiffres';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 14),
                  FieldLabel(l?.tr('team_pin_confirm_new') ?? 'Confirmer le PIN *'),
                  TextFormField(
                    controller: _pinConfirmCtrl,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                    decoration: _inputDeco('••••••'),
                    validator: (v) {
                      if (!_needsPin) return null;
                      if (v != _pinCtrl.text) {
                        return l?.tr('team_pin_error_mismatch') ?? 'Les PINs ne correspondent pas';
                      }
                      return null;
                    },
                  ),
                ],
                const SizedBox(height: 22),
                OnboardingPrimaryButton(
                  l?.tr('onboarding_step5_add_button') ?? 'Ajouter le membre',
                  icon: Icons.person_add_alt_1_outlined,
                  loading: _saving,
                  onTap: _saving ? null : _save,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _inputDeco(String? hint) => InputDecoration(
        hintText: hint,
        fillColor: AppColors.cream,
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.field),
          borderSide: const BorderSide(color: AppColors.redFg),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.field),
          borderSide: const BorderSide(color: AppColors.redFg, width: 2),
        ),
      );
}
