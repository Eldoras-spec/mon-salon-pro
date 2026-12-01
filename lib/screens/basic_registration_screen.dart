import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../providers/auth_providers.dart';
import '../services/app_localizations.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import 'login_screen.dart' show AuthLoadingButton, AuthTextField;
import 'owner_onboarding_step1_screen.dart';
import 'claim_onboarding_screen.dart';
import '../services/claim_intent.dart';
import 'terms_screen.dart';
import 'privacy_policy_screen.dart';

class BasicRegistrationScreen extends ConsumerStatefulWidget {
  final bool isClient;
  const BasicRegistrationScreen({super.key, required this.isClient});

  @override
  ConsumerState<BasicRegistrationScreen> createState() =>
      _BasicRegistrationScreenState();
}

class _BasicRegistrationScreenState
    extends ConsumerState<BasicRegistrationScreen> {
  final _formKey = GlobalKey<FormState>();

  final _firstNameController = TextEditingController();
  final _lastNameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  bool _acceptTerms = false;
  int _passwordStrength = 0;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _passwordController.addListener(_updatePasswordStrength);
  }

  @override
  void dispose() {
    _firstNameController.dispose();
    _lastNameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  void _updatePasswordStrength() {
    final pass = _passwordController.text;
    int strength = 0;
    if (pass.isNotEmpty) strength = 1;
    if (pass.length > 4) strength = 2;
    if (pass.length > 8) strength = 3;
    if (pass.length > 10 &&
        pass.contains(RegExp(r'[A-Z]')) &&
        pass.contains(RegExp(r'[0-9]'))) {
      strength = 4;
    }
    setState(() => _passwordStrength = strength);
  }

  // ── Device-level cooldown ──────────────────────────────────
  // The per-device max-accounts cap was removed: SMS OTP on signup
  // already enforces 1 phone = 1 account (via Firebase Auth account
  // linking), which is a stronger guarantee than a client-side counter.
  // Only the 60s cooldown remains to throttle rapid retries.
  static const _cooldownSeconds = 60;

  Future<String?> _checkDeviceLimit() async {
    final prefs = await SharedPreferences.getInstance();
    final l = AppLocalizations.of(context);
    final lastAttempt = prefs.getInt('reg_last_attempt') ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - lastAttempt < _cooldownSeconds * 1000) {
      final remaining = _cooldownSeconds - ((now - lastAttempt) ~/ 1000);
      return (l?.tr('register_cooldown') ?? 'Veuillez patienter {remaining}s avant de r\u00e9essayer.').replaceAll('{remaining}', '$remaining');
    }
    return null;
  }

  Future<void> _recordAttempt() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('reg_last_attempt', DateTime.now().millisecondsSinceEpoch);
  }

  Future<void> _handleRegistration() async {
    final l = AppLocalizations.of(context);
    if (!_formKey.currentState!.validate()) return;
    if (!_acceptTerms) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l?.tr('register_accept_terms') ?? 'Veuillez accepter les conditions')),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      // If the user already exists (came back from onboarding to edit),
      // skip re-registration and navigate forward directly.
      final existingUserId = ref.read(authServiceProvider).currentUserId;
      if (existingUserId != null) {
        if (mounted) {
          setState(() => _isLoading = false);
          final claimId = await ClaimIntent.get();
          if (!mounted) return;
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => claimId != null
                  ? ClaimOnboardingScreen(placeId: claimId)
                  : const OwnerOnboardingStep1Screen(),
            ),
          );
        }
        return;
      }

      // Device-level rate limit check
      final limitError = await _checkDeviceLimit();
      if (limitError != null) {
        if (mounted) {
          setState(() => _isLoading = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(limitError), backgroundColor: Colors.redAccent),
          );
        }
        return;
      }

      await ref.read(authServiceProvider).registerWithEmail(
            email: _emailController.text.trim(),
            password: _passwordController.text,
            fullName:
                '${_firstNameController.text.trim()} ${_lastNameController.text.trim()}',
            phone: '',
            city: '',
            isClient: false,
          );

      // Registration succeeded — record timestamp for the cooldown.
      await _recordAttempt();

      if (mounted) {
        setState(() => _isLoading = false);
        // The router already shows onboarding step 1 as the home route now
        // that the account exists: go back to it instead of pushing a
        // second Step 1 (system back then led to the old signup form).
        Navigator.of(context).popUntil((r) => r.isFirst);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        String message = l?.tr('register_error_generic') ?? 'Une erreur est survenue';
        final errorString = e.toString().toLowerCase();
        if (errorString.contains('email-already-in-use')) {
          message = l?.tr('register_error_email_in_use') ?? 'Cet email est d\u00e9j\u00e0 utilis\u00e9';
        } else if (errorString.contains('weak-password')) {
          message = l?.tr('register_error_weak_password') ?? 'Le mot de passe est trop faible';
        } else if (errorString.contains('invalid-email')) {
          message = l?.tr('register_error_invalid_email') ?? 'Email invalide';
        } else if (errorString.contains('network-request-failed')) {
          message = l?.tr('register_error_network') ?? 'Erreur r\u00e9seau, v\u00e9rifiez votre connexion';
        } else if (errorString.contains('blocking-function-error-response') ||
                   errorString.contains('resource-exhausted') ||
                   errorString.contains('permission-denied')) {
          message = l?.tr('register_error_rate_limit') ?? 'Trop de comptes cr\u00e9\u00e9s. R\u00e9essayez plus tard.';
        } else {
          message = e.toString();
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message), backgroundColor: Colors.redAccent),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 10, 24, 40),
          child: MaxWidth(
            width: 600,
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildStepHeader(l),
                  const SizedBox(height: 18),
                  _buildHeader(l),
                  const SizedBox(height: 18),

                  // ── Section : Informations personnelles
                  SectionLabel(l?.tr('register_section_personal') ?? 'Informations personnelles'),
                  const SizedBox(height: 8),

                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: AuthTextField(
                          label: l?.tr('register_first_name') ?? 'Prénom',
                          hint: l?.tr('register_first_name_hint') ?? 'Karim',
                          icon: Icons.person_outline,
                          controller: _firstNameController,
                          validator: (v) => v == null || v.isEmpty
                              ? (l?.tr('register_first_name_required') ?? 'Prénom requis')
                              : null,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: AuthTextField(
                          label: l?.tr('register_last_name') ?? 'Nom',
                          hint: l?.tr('register_last_name_hint') ?? 'Benali',
                          controller: _lastNameController,
                          validator: (v) => v == null || v.isEmpty
                              ? (l?.tr('register_last_name_required') ?? 'Nom requis')
                              : null,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  AuthTextField(
                    label: l?.tr('register_email_label') ?? 'Adresse email',
                    hint: l?.tr('register_email_hint') ?? 'karim@exemple.com',
                    icon: Icons.mail_outline,
                    controller: _emailController,
                    keyboardType: TextInputType.emailAddress,
                    validator: (v) {
                      if (v == null || v.isEmpty) return l?.tr('register_email_required') ?? 'Email requis';
                      if (!v.contains('@')) return l?.tr('register_email_invalid') ?? 'Email invalide';
                      return null;
                    },
                  ),
                  const SizedBox(height: 22),

                  // ── Section : Sécurité
                  SectionLabel(l?.tr('register_section_security') ?? 'Sécurité'),
                  const SizedBox(height: 8),

                  AuthTextField(
                    label: l?.tr('register_password_label') ?? 'Mot de passe',
                    hint: l?.tr('register_password_hint') ?? '••••••••••••',
                    icon: Icons.lock_outline,
                    isPassword: true,
                    controller: _passwordController,
                    validator: (v) {
                      if (v == null || v.isEmpty) {
                        return l?.tr('register_password_required') ?? 'Mot de passe requis';
                      }
                      if (v.length < 6) return l?.tr('register_password_min_length') ?? 'Min. 6 caractères';
                      return null;
                    },
                  ),
                  const SizedBox(height: 8),
                  _buildPasswordStrength(l),
                  const SizedBox(height: 16),

                  AuthTextField(
                    label: l?.tr('register_confirm_password_label') ?? 'Confirmer le mot de passe',
                    hint: l?.tr('register_password_hint') ?? '••••••••••••',
                    icon: Icons.lock_outline,
                    isPassword: true,
                    controller: _confirmPasswordController,
                    validator: (v) {
                      if (v != _passwordController.text) {
                        return l?.tr('register_confirm_password_mismatch') ?? 'Les mots de passe ne correspondent pas';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 16),

                  // Terms
                  _buildTermsRow(l),
                  const SizedBox(height: 16),

                  AuthLoadingButton(
                    label: l?.tr('register_continue') ?? 'Continuer',
                    loading: _isLoading,
                    onTap: _handleRegistration,
                  ),
                  const SizedBox(height: 8),

                  Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: LinkText(
                        l?.tr('register_login') ?? 'Se connecter',
                        prefix: l?.tr('register_already_account') ?? 'Déjà un compte ?',
                        onTap: () => Navigator.popUntil(
                          context,
                          (route) => route.isFirst,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Back button + "Étape x sur y" + segmented progress bar (mockup
  /// onboarding header).
  Widget _buildStepHeader(AppLocalizations? l) {
    final step = widget.isClient ? 2 : 1;
    final total = widget.isClient ? 3 : 6;
    return Row(
      children: [
        RoundIconButton(
          icon: Icons.chevron_left_rounded,
          onTap: () => Navigator.pop(context),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.isClient
                    ? (l?.tr('register_step_client') ?? 'Étape 2 sur 3')
                    : (l?.tr('register_step_owner') ?? 'Étape 1 sur 6'),
                style: AppText.body(12.5, w: FontWeight.w700, c: AppColors.green),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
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
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHeader(AppLocalizations? l) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.isClient
              ? (l?.tr('register_title_client') ?? 'Créez votre compte')
              : (l?.tr('register_title_owner') ?? 'Votre profil'),
          style: AppText.title(28),
        ),
        const SizedBox(height: 6),
        Text(
          widget.isClient
              ? (l?.tr('register_subtitle_client') ?? 'Quelques informations et c\'est parti !')
              : (l?.tr('register_subtitle_owner') ?? 'Ces informations serviront à configurer votre salon.'),
          style: AppText.muted(14.5),
        ),
      ],
    );
  }

  Widget _buildPasswordStrength(AppLocalizations? l) {
    final labels = [
      '',
      l?.tr('register_password_weak') ?? 'Faible',
      l?.tr('register_password_medium') ?? 'Moyen',
      l?.tr('register_password_strong') ?? 'Fort',
      l?.tr('register_password_excellent') ?? 'Excellent',
    ];
    const colors = [
      AppColors.border,
      Color(0xFFC4553F),
      Color(0xFFC98A2B),
      Color(0xFF7FA65F),
      AppColors.greenOk,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: List.generate(4, (i) {
            final filled = i < _passwordStrength;
            return Expanded(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                height: 5,
                margin: EdgeInsetsDirectional.only(end: i < 3 ? 4 : 0),
                decoration: BoxDecoration(
                  color: filled ? colors[_passwordStrength] : AppColors.border,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            );
          }),
        ),
        if (_passwordStrength > 0) ...[
          const SizedBox(height: 6),
          Text(
            labels[_passwordStrength],
            style: AppText.body(12.5, w: FontWeight.w700, c: colors[_passwordStrength]),
          ),
        ],
      ],
    );
  }

  Widget _buildTermsRow(AppLocalizations? l) {
    final linkStyle = AppText.body(13.5, w: FontWeight.w700, c: AppColors.green);
    return AppCheckbox(
      value: _acceptTerms,
      onChanged: (v) => setState(() => _acceptTerms = v),
      label: Text.rich(
        TextSpan(
          style: AppText.body(13.5, h: 1.45),
          children: [
            TextSpan(text: l?.tr('register_terms_prefix') ?? 'J\'accepte les '),
            TextSpan(
              text: l?.tr('register_terms_link') ?? 'Conditions d\'utilisation',
              style: linkStyle,
              recognizer: TapGestureRecognizer()
                ..onTap = () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const TermsScreen(),
                    ),
                  );
                },
            ),
            TextSpan(text: l?.tr('register_terms_separator') ?? ' et la '),
            TextSpan(
              text: l?.tr('register_privacy_link') ?? 'Politique de confidentialité',
              style: linkStyle,
              recognizer: TapGestureRecognizer()
                ..onTap = () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const PrivacyPolicyScreen(),
                    ),
                  );
                },
            ),
            const TextSpan(text: '.'),
          ],
        ),
      ),
    );
  }

}
