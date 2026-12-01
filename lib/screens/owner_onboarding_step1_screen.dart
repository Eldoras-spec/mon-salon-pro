import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../services/auth_service.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import '../widgets/country_phone_field.dart';
import '../widgets/whatsapp_otp_dialog.dart';
import '../services/app_localizations.dart';
import '../services/plan_config.dart';
import '../utils/currency_helper.dart';
import '../utils/timezone_helper.dart';
import '../services/onboarding_progress.dart';
import 'owner_onboarding_step2_screen.dart';
import 'claim_onboarding_screen.dart';
import '../services/claim_intent.dart';
import '../widgets/listing_match_sheet.dart';

class OwnerOnboardingStep1Screen extends StatefulWidget {
  const OwnerOnboardingStep1Screen({super.key, this.initialData});

  /// Saved step-1 raw fields to re-fill the form when resuming onboarding.
  final Map<String, dynamic>? initialData;

  @override
  State<OwnerOnboardingStep1Screen> createState() =>
      _OwnerOnboardingStep1ScreenState();
}

class _OwnerOnboardingStep1ScreenState
    extends State<OwnerOnboardingStep1Screen> {
  final _salonNameController = TextEditingController();
  final _instagramController = TextEditingController();
  final _facebookController = TextEditingController();
  final _tiktokController = TextEditingController();
  String? _whatsappE164;
  String? _verifiedWhatsappE164; // last WA number successfully verified this session
  bool _isProcessingNext = false; // guards _handleNext against re-entry
  // « C'est votre salon ? » already answered « non » for this name + number.
  String? _listingCheckDoneFor;
  Timer? _autosaveTimer; // debounces draft autosave on field edits

  String _selectedCurrency = 'MAD';
  String _selectedSalonType = 'femme';
  String _selectedTimezone = TimezoneHelper.defaultTimezone;

  // UI only: show the "Automatique" pill while the value still comes from
  // auto-detection (cleared as soon as the owner picks manually).
  bool _currencyAuto = false;
  bool _timezoneAuto = false;
  bool _showSocials = false; // social-links block collapsed by default

  @override
  void initState() {
    super.initState();
    // Restore a saved draft (resume) FIRST — before wiring listeners — so
    // setting controller text doesn't fire the charCount setState during
    // initState, and so auto-detect doesn't override the saved currency/TZ.
    final saved = widget.initialData;
    if (saved != null) _restoreFromDraft(saved);

    // Auto-detect currency via GeoJS (IP geolocation) only when not restored.
    if (saved == null || saved['currency'] == null) {
      _autoDetectCurrency();
    }
    // Prime with device TZ then refine via GeoJS — unless restored.
    if (saved == null || saved['timezone'] == null) {
      _selectedTimezone = TimezoneHelper.detectDeviceTimezone();
      _timezoneAuto = true;
      _autoDetectTimezone();
    }
    // Autosave the form (debounced) so a reboot mid-step doesn't lose data.
    for (final c in [
      _salonNameController,
      _instagramController,
      _facebookController,
      _tiktokController,
    ]) {
      c.addListener(_scheduleAutosave);
    }

    // If this WhatsApp number was already verified in a previous session
    // (saved on the user doc), don't ask for the OTP again on resume.
    _restorePreviousWhatsappVerification();
  }

  /// Marks the restored WhatsApp number as already verified when the user doc
  /// confirms it — so resuming onboarding doesn't re-trigger the OTP for a
  /// number the owner already validated the first time.
  Future<void> _restorePreviousWhatsappVerification() async {
    final wa = _whatsappE164;
    if (wa == null || wa.isEmpty) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      final snap = await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .get();
      final data = snap.data();
      if (data != null &&
          data['whatsappVerified'] == true &&
          data['whatsapp'] == wa) {
        // No setState — this only feeds the _handleNext OTP guard.
        _verifiedWhatsappE164 = wa;
      }
    } catch (_) {/* best effort — fall back to asking the OTP */}
  }

  void _restoreFromDraft(Map<String, dynamic> d) {
    String s(String k) => (d[k] as String?) ?? '';
    _salonNameController.text = s('name');
    _instagramController.text = s('instagram');
    _facebookController.text = s('facebook');
    _tiktokController.text = s('tiktok');
    if (d['currency'] is String) _selectedCurrency = d['currency'] as String;
    if (d['salonType'] is String) _selectedSalonType = d['salonType'] as String;
    if (d['timezone'] is String) _selectedTimezone = d['timezone'] as String;
    if (d['whatsapp'] is String && (d['whatsapp'] as String).isNotEmpty) {
      _whatsappE164 = d['whatsapp'] as String;
    }
    // Re-open the social block when the draft already has handles in it.
    _showSocials = [
      _instagramController,
      _facebookController,
      _tiktokController,
    ].any((c) => c.text.trim().isNotEmpty);
  }

  Map<String, dynamic> _buildStep1Raw() => {
        'name': _salonNameController.text.trim(),
        'instagram': _instagramController.text.trim(),
        'facebook': _facebookController.text.trim(),
        'tiktok': _tiktokController.text.trim(),
        'currency': _selectedCurrency,
        'salonType': _selectedSalonType,
        'timezone': _selectedTimezone,
        if (_whatsappE164 != null) 'whatsapp': _whatsappE164,
      };

  void _scheduleAutosave() {
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(const Duration(milliseconds: 1500), () {
      OnboardingProgress.save(
        step: 1,
        stepName: 'details',
        step1Raw: _buildStep1Raw(),
      );
    });
  }

  Future<void> _autoDetectCurrency() async {
    try {
      final detected = await PlanConfig.detectCurrencyByIp();
      if (!mounted) return;
      // Only overwrite if the user hasn't already interacted with the picker.
      // Guard: a detected code missing from the dropdown items would make
      // DropdownButtonFormField assert and crash the step.
      final supported =
          CurrencyHelper.allCurrencies.any((c) => c.code == detected);
      if (_selectedCurrency == 'MAD' && supported) {
        setState(() {
          _selectedCurrency = detected;
          _currencyAuto = true;
        });
      }
    } catch (_) { /* best effort, fallback to MAD */ }
  }

  Future<void> _autoDetectTimezone() async {
    try {
      final deviceTz = TimezoneHelper.detectDeviceTimezone();
      final ipTz = await TimezoneHelper.detectTimezoneByIp();
      if (!mounted) return;
      // Only overwrite if the user hasn't picked manually since init —
      // we compare against the device-detection value (the priming default).
      if (_selectedTimezone == deviceTz && ipTz != deviceTz) {
        setState(() => _selectedTimezone = ipTz);
      }
    } catch (_) { /* best effort, keep device fallback */ }
  }

  @override
  void dispose() {
    _autosaveTimer?.cancel();
    _salonNameController.dispose();
    _instagramController.dispose();
    _facebookController.dispose();
    _tiktokController.dispose();
    super.dispose();
  }

  /// Pre-checks WA availability for an owner account, then shows the
  /// WhatsApp OTP dialog. On success, persists the WhatsApp number on
  /// the user doc with `whatsappVerified: true`. Returns true on success,
  /// false on cancel / availability conflict / OTP failure.
  Future<bool> _verifyWhatsapp() async {
    final whatsapp = _whatsappE164;
    if (whatsapp == null) return false;

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return false;

    // Pre-check: same WhatsApp + same userType already exists?
    bool needsClaim = false;
    try {
      final res = await FirebaseFunctions.instance
          .httpsCallable('checkWhatsappAvailable')
          .call({'whatsapp': whatsapp, 'userType': 'owner'});
      final available = (res.data is Map) && res.data['available'] == true;
      if (!available) {
        if (!mounted) return false;
        // Number is already linked to another pro account — offer the
        // claim flow: send an OTP, on success the CF transfers the WA
        // from the old user doc to the current one atomically.
        final l = AppLocalizations.of(context);
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(l?.tr('onboarding_whatsapp_claim_title') ??
                'Numéro déjà utilisé'),
            content: Text(l?.tr('onboarding_whatsapp_claim_message') ??
                'Ce numéro WhatsApp est associé à un autre compte pro. Si vous en êtes le propriétaire, nous vous enverrons un code pour le rattacher à votre compte. L\'autre compte perdra l\'accès à ce numéro.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(l?.tr('common_cancel') ?? 'Annuler'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(l?.tr('onboarding_whatsapp_claim_cta') ??
                    'Recevoir le code'),
              ),
            ],
          ),
        );
        if (confirmed != true) return false;
        if (!mounted) return false;
        needsClaim = true;
      }
    } catch (_) { /* non-fatal — proceed to OTP */ }

    if (needsClaim) {
      // Claim flow: CF claimWhatsappOwnership atomically verifies the
      // OTP, releases the WA from the previous user doc, and writes it
      // on the current auth user's doc — no separate write needed.
      final result = await WhatsappOtpDialog.showForClaim(context, whatsapp);
      if (result == null) return false;
      _verifiedWhatsappE164 = whatsapp;
      return true;
    }

    final result = await WhatsappOtpDialog.show(context, whatsapp);
    if (result == null) return false; // user cancelled or OTP failed

    // Mark verified IMMEDIATELY before any further awaits to prevent a
    // concurrent _handleNext from re-entering the OTP flow.
    _verifiedWhatsappE164 = whatsapp;

    // Persist the WhatsApp number on the user doc.
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .update({'whatsapp': whatsapp, 'whatsappVerified': true});
    } catch (_) { /* non-fatal */ }

    return true;
  }

  Future<void> _handleNext() async {
    if (_isProcessingNext) return;
    _isProcessingNext = true;
    try {
      await _handleNextInner();
    } finally {
      _isProcessingNext = false;
    }
  }

  Future<void> _handleNextInner() async {
    final name = _salonNameController.text.trim();

    final l = AppLocalizations.of(context);
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l?.tr('onboarding_step1_name_required') ?? 'Veuillez indiquer le nom du salon'),
        ),
      );
      return;
    }

    if (_whatsappE164 == null || _whatsappE164!.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l?.tr('onboarding_whatsapp_required') ?? 'Le numéro WhatsApp est obligatoire'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    // « C'est votre salon ? » — the name or number may already have a
    // listing (imported salons). Asked BEFORE the WhatsApp code, so an owner
    // who recognises their listing only verifies once, in the claim flow.
    final checkKey = '$name|$_whatsappE164';
    if (_listingCheckDoneFor != checkKey) {
      List<Map<String, dynamic>> matches = const [];
      try {
        final res = await FirebaseFunctions.instance
            .httpsCallable('findListingMatch')
            .call({'name': name, 'whatsapp': _whatsappE164});
        final raw = (res.data is Map) ? res.data['matches'] : null;
        if (raw is List) {
          matches = raw
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList();
        }
      } catch (_) { /* non-blocking: continue the normal signup */ }
      if (!mounted) return;
      if (matches.isNotEmpty) {
        final placeId = await showListingMatchSheet(context, matches);
        if (!mounted) return;
        if (placeId != null) {
          await ClaimIntent.set(placeId);
          if (!mounted) return;
          // push (not replace): « Ce n'est pas mon salon » in the claim flow
          // comes back here and the signup continues normally.
          _listingCheckDoneFor = checkKey;
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => ClaimOnboardingScreen(placeId: placeId, fromSignupCheck: true)),
          );
          return;
        }
      }
      _listingCheckDoneFor = checkKey;
    }

    // Verify the WhatsApp number via WA OTP if not already verified this session.
    if (_verifiedWhatsappE164 != _whatsappE164) {
      final verified = await _verifyWhatsapp();
      if (!verified) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l?.tr('onboarding_whatsapp_verify_required') ??
                'La vérification WhatsApp est obligatoire. Complétez-la pour continuer.'),
            backgroundColor: Colors.redAccent,
            duration: const Duration(seconds: 4),
          ),
        );
        return;
      }
    }

    final String ownerId = AuthService().currentUserId ?? '';

    // Location (address + coordinates) is collected AFTER onboarding via the
    // "Set location" home card (owner_set_location_screen). The salon is
    // created without it so a hard-to-geocode address never blocks signup.
    final salonData = {
      'ownerId': ownerId,
      'name': name,
      'address': '',
      'description': '',
      'city': '',
      'country': '',
      'category': 'Beauté',
      'currency': _selectedCurrency,
      'salonType': _selectedSalonType,
      'timezone': _selectedTimezone,
      'socialLinks': {
        'instagram': _instagramController.text.trim().replaceAll('@', ''),
        'facebook': _facebookController.text.trim().replaceAll('@', ''),
        'tiktok': _tiktokController.text.trim().replaceAll('@', ''),
        'whatsapp': _whatsappE164 ?? '',
      },
    };

    // Checkpoint: step-1 done → resume point is the Photos step. There is
    // no plan step anymore: every salon starts on Free, and a paid plan is
    // only offered when adding a 6th team member (Essentiel) or turning on
    // Zayna (Business).
    salonData['plan'] = PlanConfig.planFree;
    await OnboardingProgress.save(
      step: 3,
      stepName: 'photos',
      data: salonData,
      step1Raw: _buildStep1Raw(),
    );

    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => OwnerOnboardingStep2Screen(salonData: salonData),
      ),
    );
  }

  static const _salonTypes = ['femme', 'homme', 'mixte'];

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final autoPill = Pill(
      l?.tr('onb_auto_detected') ?? 'Automatique',
      bg: AppColors.greenSoft,
      fg: AppColors.greenOk,
      height: 22,
    );
    final typeIndex = _salonTypes.indexOf(_selectedSalonType);

    return OnboardingStepScaffold(
      step: 2,
      stepLabel: l?.tr('onboarding_step1_step') ?? 'Étape 2 sur 6',
      // "Retour" at this stage means cancelling the signup: the user only
      // has a Firebase Auth account, no salon yet, and the previous screens
      // were pushed with pushReplacement so a plain Navigator.pop lands on a
      // black screen. Trigger the same flow as the explicit "Annuler mon
      // inscription" link (delete user + go home).
      onBack: _handleCancelSignup,
      title: l?.tr('onboarding_step1_title') ?? 'Détails du salon',
      subtitle: l?.tr('onb_step1_desc') ??
          'Commencez par le nom de votre salon. Vous ajouterez sa localisation juste après, depuis votre tableau de bord.',
      children: [
        // ── Salon name ──
        AppField(
          controller: _salonNameController,
          label: l?.tr('onboarding_step1_name') ?? 'Nom du salon',
          required: true,
          hint: l?.tr('onb_step1_name_hint') ?? 'ex. Luxe Beauty Lounge',
          icon: Icons.storefront_outlined,
        ),

        // ── Salon type ──
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FieldLabel(l?.tr('onboarding_salon_type') ?? 'Type de salon'),
            Segmented(
              items: [
                l?.tr('salon_type_femme') ?? 'Femme',
                l?.tr('salon_type_homme') ?? 'Homme',
                l?.tr('salon_type_mixte') ?? 'Mixte',
              ],
              selected: typeIndex < 0 ? 0 : typeIndex,
              onSelect: (i) {
                setState(() => _selectedSalonType = _salonTypes[i]);
                _scheduleAutosave();
              },
            ),
          ],
        ),

        // ── Currency ──
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FieldLabel(
              l?.tr('onboarding_currency') ?? 'Devise',
              trailing: _currencyAuto ? autoPill : null,
            ),
            DropdownButtonFormField<String>(
              value: _selectedCurrency,
              isExpanded: true,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.payments_outlined,
                    size: 18, color: AppColors.textMuted),
              ),
              style: AppText.body(14.5, w: FontWeight.w600),
              dropdownColor: Colors.white,
              borderRadius: BorderRadius.circular(AppRadius.field),
              icon: const Icon(Icons.keyboard_arrow_down_rounded,
                  color: AppColors.textMuted),
              items: CurrencyHelper.allCurrencies
                  .map((c) => DropdownMenuItem<String>(
                        value: c.code,
                        child: Text(
                          c.label,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.body(
                            14,
                            w: c.code == _selectedCurrency
                                ? FontWeight.w700
                                : FontWeight.w500,
                            c: c.code == _selectedCurrency
                                ? AppColors.green
                                : AppColors.greenDeep,
                          ),
                        ),
                      ))
                  .toList(),
              onChanged: (val) {
                if (val != null) {
                  setState(() {
                    _selectedCurrency = val;
                    _currencyAuto = false;
                  });
                  _scheduleAutosave();
                }
              },
            ),
          ],
        ),

        // ── Timezone — auto-detected from device, owner can override ──
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FieldLabel(
              l?.tr('onboarding_timezone') ?? 'Fuseau horaire',
              trailing: _timezoneAuto ? autoPill : null,
            ),
            DropdownButtonFormField<String>(
              value: _selectedTimezone,
              isExpanded: true,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.public_rounded,
                    size: 18, color: AppColors.textMuted),
              ),
              style: AppText.body(14.5, w: FontWeight.w600),
              dropdownColor: Colors.white,
              borderRadius: BorderRadius.circular(AppRadius.field),
              icon: const Icon(Icons.keyboard_arrow_down_rounded,
                  color: AppColors.textMuted),
              items: TimezoneHelper.optionsIncluding(_selectedTimezone)
                  .map((t) => DropdownMenuItem<String>(
                        value: t.iana,
                        child: Text(
                          t.label,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.body(
                            14,
                            w: t.iana == _selectedTimezone
                                ? FontWeight.w700
                                : FontWeight.w500,
                            c: t.iana == _selectedTimezone
                                ? AppColors.green
                                : AppColors.greenDeep,
                          ),
                        ),
                      ))
                  .toList(),
              onChanged: (val) {
                if (val != null) {
                  setState(() {
                    _selectedTimezone = val;
                    _timezoneAuto = false;
                  });
                  _scheduleAutosave();
                }
              },
            ),
            const SizedBox(height: 8),
            Text(
              l?.tr('onboarding_timezone_hint') ??
                  'Utilisé pour vos horaires d\'ouverture et les rappels.',
              style: AppText.muted(12.5),
            ),
          ],
        ),

        // ── WhatsApp (required, WA OTP-verified) ──
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FieldLabel(
              l?.tr('onboarding_step1_whatsapp') ?? 'Numéro WhatsApp',
              required: true,
              trailing: Pill(
                l?.tr('onboarding_step1_required') ?? 'Obligatoire',
                bg: AppColors.redBg,
                fg: AppColors.redFg,
                height: 22,
              ),
            ),
            CountryPhoneField(
              initialE164: _whatsappE164,
              onChanged: (e164) {
                _whatsappE164 = e164;
                // Changing the WA number invalidates the previous verification.
                if (_verifiedWhatsappE164 != e164) _verifiedWhatsappE164 = null;
                _scheduleAutosave();
              },
            ),
            const SizedBox(height: 8),
            Text(
              l?.tr('onboarding_step1_whatsapp_hint') ??
                  'Vérifié par WhatsApp. Utilisé pour recevoir les notifications de réservation et sécuriser votre compte.',
              style: AppText.muted(12.5),
            ),
          ],
        ),

        // ── Social media (optional, collapsible) ──
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              ListRow(
                leading: const IconTile(Icons.share_outlined,
                    bg: AppColors.greenSoft, fg: AppColors.greenOk, size: 36),
                title: l?.tr('onboarding_step1_social') ?? 'Réseaux sociaux',
                subtitle: l?.tr('onboarding_step1_social_hint') ??
                    'Permet aux clients de vous retrouver facilement.',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Pill(l?.tr('onboarding_step1_optional') ?? 'Optionnel',
                        height: 22),
                    const SizedBox(width: 6),
                    Icon(
                      _showSocials
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      color: AppColors.textMuted,
                    ),
                  ],
                ),
                onTap: () => setState(() => _showSocials = !_showSocials),
              ),
              if (_showSocials)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                  child: Column(
                    children: [
                      _buildSocialField(
                        controller: _instagramController,
                        hint: l?.tr('onb_social_handle_hint') ?? 'votre_salon',
                        prefix: 'instagram.com/',
                        icon: FontAwesomeIcons.instagram,
                        color: const Color(0xFFE1306C),
                      ),
                      const SizedBox(height: 10),
                      _buildSocialField(
                        controller: _facebookController,
                        hint: l?.tr('onb_social_handle_hint') ?? 'votre_salon',
                        prefix: 'facebook.com/',
                        icon: FontAwesomeIcons.facebookF,
                        color: const Color(0xFF1877F2),
                      ),
                      const SizedBox(height: 10),
                      _buildSocialField(
                        controller: _tiktokController,
                        hint: l?.tr('onb_social_handle_hint') ?? 'votre_salon',
                        prefix: 'tiktok.com/@',
                        icon: FontAwesomeIcons.tiktok,
                        color: AppColors.greenDark,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),

        // ── Actions ──
        PrimaryButton(
          l?.tr('onboarding_step1_next') ?? 'Étape suivante',
          icon: Icons.arrow_forward_rounded,
          onTap: _handleNext,
        ),
        Center(
          child: LinkText(
            l?.tr('onboarding_cancel_signup') ?? 'Annuler mon inscription',
            color: AppColors.redFg,
            onTap: _handleCancelSignup,
          ),
        ),
      ],
    );
  }

  Widget _buildSocialField({
    required TextEditingController controller,
    required String hint,
    required String prefix,
    required FaIconData icon,
    required Color color,
  }) {
    return TextField(
 inputFormatters: [LengthLimitingTextInputFormatter(2000)],
      controller: controller,
      style: AppText.body(14, w: FontWeight.w600),
      decoration: InputDecoration(
        hintText: hint,
        fillColor: AppColors.cream,
        prefixIcon: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FaIcon(icon, size: 16, color: color),
              const SizedBox(width: 8),
              Text(prefix,
                  style: AppText.body(12.5,
                      w: FontWeight.w600, c: AppColors.textMuted)),
            ],
          ),
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
      ),
    );
  }


  /// Deletes the in-progress Firebase Auth user and returns to the login
  /// screen. Used when the owner abandons the onboarding before OTP
  /// validation so their orphan account doesn't persist.
  Future<void> _handleCancelSignup() async {
    final l = AppLocalizations.of(context);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l?.tr('onboarding_cancel_title') ?? 'Annuler l\'inscription ?'),
        content: Text(l?.tr('onboarding_cancel_message')
            ?? 'Votre compte en cours sera supprimé définitivement. Cette action ne peut pas être annulée.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l?.tr('common_cancel') ?? 'Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              l?.tr('onboarding_cancel_confirm') ?? 'Oui, supprimer',
              style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    final user = FirebaseAuth.instance.currentUser;
    // Clean the Firestore traces first (while still signed in): the users
    // doc keeps the WhatsApp number marked verified, which made the same
    // number hit "already in use" on the next signup; team members added
    // during onboarding would be orphaned.
    if (user != null) {
      try {
        final team = await FirebaseFirestore.instance
            .collection('salons')
            .doc(user.uid)
            .collection('teamMembers')
            .get();
        for (final d in team.docs) {
          await d.reference.delete();
        }
      } catch (_) {}
      try {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .delete();
      } catch (_) {}
    }
    bool deleted = false;
    try {
      await user?.delete();
      deleted = true;
    } catch (_) {
      try {
        await FirebaseFunctions.instance.httpsCallable('forceDeleteSelf').call();
        deleted = true;
      } catch (_) { /* swallowed — fall through to signOut so the auth
                        state still clears and the user lands on the login
                        screen instead of being stuck on the orphan
                        onboarding step. */ }
    }

    // Force-clear the local auth session even when the server-side delete
    // failed. Without this, currentUser stays alive, the auth listener
    // re-routes to OwnerOnboardingStep1Screen (labelled "Étape 2 sur 6")
    // and the owner is stuck. signOut() triggers authStateChanges() so
    // main.dart's StreamProvider rebuilds → LoginScreen.
    try {
      await FirebaseAuth.instance.signOut();
    } catch (_) { /* non-fatal */ }

    if (!mounted) return;
    if (!deleted) {
      final l = AppLocalizations.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l?.tr('profile_delete_error') ??
              'La suppression a partiellement échoué — veuillez vous reconnecter pour réessayer.'),
          backgroundColor: Colors.redAccent,
          duration: const Duration(seconds: 5),
        ),
      );
    }
    Navigator.of(context, rootNavigator: true).popUntil((route) => route.isFirst);
  }
}

// ─── Shared onboarding chrome (redesign 2026-10) ────────────────────────────
// Used by every owner onboarding step (step1 → step5 screens).

/// Cream page, step progress, serif title and a single column of blocks
/// spaced 16 px apart, centered with a 600 px max width (tablet).
class OnboardingStepScaffold extends StatelessWidget {
  const OnboardingStepScaffold({
    super.key,
    required this.step,
    required this.stepLabel,
    required this.title,
    required this.children,
    this.subtitle,
    this.onBack,
    this.total = 6,
  });

  final int step;
  final int total;

  /// Localized "Étape X sur Y" label.
  final String stepLabel;
  final String title;
  final String? subtitle;
  final List<Widget> children;

  /// Defaults to [Navigator.maybePop].
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 10, 24, 40),
          child: MaxWidth(
            width: 600,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                OnboardingStepProgress(
                  step: step,
                  total: total,
                  label: stepLabel,
                  onBack: onBack,
                ),
                const SizedBox(height: 18),
                Text(title, style: AppText.title(28)),
                if (subtitle != null) ...[
                  const SizedBox(height: 6),
                  Text(subtitle!, style: AppText.body(14.5, c: AppColors.textMuted, h: 1.45)),
                ],
                const SizedBox(height: 18),
                for (final c in children)
                  Padding(padding: const EdgeInsets.only(bottom: 16), child: c),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Same visual as the design-system `StepProgress`, but with a localized
/// step label (the shared widget hardcodes "Étape X sur Y" in French).
class OnboardingStepProgress extends StatelessWidget {
  const OnboardingStepProgress({
    super.key,
    required this.step,
    required this.label,
    this.total = 6,
    this.onBack,
  });

  final int step, total;
  final String label;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => Row(children: [
        RoundIconButton(
          icon: Icons.chevron_left_rounded,
          onTap: onBack ?? () => Navigator.maybePop(context),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: AppText.body(12.5,
                      w: FontWeight.w700, c: AppColors.green)),
              const SizedBox(height: 6),
              Row(children: [
                for (var i = 1; i <= total; i++)
                  Expanded(
                    child: Container(
                      height: 5,
                      margin: EdgeInsetsDirectional.only(end: i < total ? 4 : 0),
                      decoration: BoxDecoration(
                        color: i <= step ? AppColors.green : AppColors.border,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
              ]),
            ],
          ),
        ),
      ]);
}

/// Primary CTA with a loading state (the design-system button has none).
class OnboardingPrimaryButton extends StatelessWidget {
  const OnboardingPrimaryButton(
    this.label, {
    super.key,
    this.onTap,
    this.icon,
    this.loading = false,
    this.color = AppColors.green,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool loading;
  final Color color;

  @override
  Widget build(BuildContext context) {
    if (!loading) {
      return PrimaryButton(label, icon: icon, color: color, onTap: onTap);
    }
    return Container(
      height: 54,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(27),
      ),
      alignment: Alignment.center,
      child: const SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.2),
      ),
    );
  }
}
