import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../models/user_model.dart';
import '../providers/auth_providers.dart';
import '../services/app_localizations.dart';
import '../services/auth_service.dart' show SocialSignInOutcome;
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import '../widgets/auth_web.dart';
import 'basic_registration_screen.dart';
import 'employee_login_screen.dart';
import 'forgot_password_screen.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen>
    with SingleTickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _isLoading = false;
  bool _rememberMe = false;

  late AnimationController _animController;
  late Animation<double> _fadeAnim;
  late Animation<Offset> _slideAnim;

  @override
  void initState() {
    super.initState();
    _loadSavedEmail();

    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
    _fadeAnim = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeOut,
    );
    _slideAnim = Tween<Offset>(
      begin: const Offset(0, 0.08),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _animController,
      curve: Curves.easeOut,
    ));
    _animController.forward();
  }

  @override
  void dispose() {
    _animController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedEmail() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('pending_role_switch');

      final savedEmail = prefs.getString('remembered_email');
      if (savedEmail != null && mounted) {
        setState(() {
          _emailController.text = savedEmail;
          _rememberMe = true;
        });
      }
    } catch (e) {
      debugPrint('Error loading saved email: $e');
    }
  }

  Future<void> _handleLogin() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isLoading = true);

    try {
      final authService = ref.read(authServiceProvider);

      final prefs = await SharedPreferences.getInstance();
      if (_rememberMe) {
        await prefs.setString('remembered_email', _emailController.text.trim());
      } else {
        await prefs.remove('remembered_email');
      }

      final credential = await authService.signInWithEmail(
        _emailController.text.trim(),
        _passwordController.text,
      );

      if (credential != null && credential.user != null) {
        // Force-refresh the ID token so any cached token from a previous
        // session (e.g. employee custom-token that was just signed out)
        // doesn't leak into the next Firestore requests. Without this,
        // owner-only queries (orders/inventory/conversations/reviewRewards)
        // keep failing with PERMISSION_DENIED until the app is hot-reloaded.
        await credential.user!.getIdToken(true);
        // Re-evaluate auth-derived providers against the new user before
        // any UI screen reads them.
        //
        // Do NOT invalidate `authStateProvider` itself — FlutterFire's
        // `authStateChanges()` already emits the new user on sign-in; a
        // forced re-subscription transitions through isLoading → null and
        // briefly fools downstream providers into thinking the user is
        // logged out, which can trip main.dart's orphan-auth branch.
        ref.invalidate(userModelProvider);
        ref.invalidate(userStreamProvider);
        ref.invalidate(employeeSessionProvider);

        UserModel? userModel;
        try {
          userModel = await authService.getUserModel(credential.user!.uid);
        } catch (_) {
          // Network hiccup: the router re-reads the profile and shows its
          // own retry screen; don't block the login here.
        }

        // Block client accounts from logging into the Pro app
        if (userModel != null && userModel.userType == UserType.client) {
          await signOutAll(ref);
          if (mounted) {
            final l = AppLocalizations.of(context);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(l?.tr('login_client_account_error') ?? 'Ce compte est un compte client. Veuillez utiliser l\'application Mon Salon pour vous connecter.'),
                backgroundColor: Colors.redAccent,
              ),
            );
          }
          return;
        }

        // Auth state changed → main.dart will rebuild via authStateProvider.
        // Pop this screen if it was pushed (e.g. from WelcomeScreen).
        if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      }
    } catch (e) {
      if (mounted) {
        final l = AppLocalizations.of(context);
        String message = l?.tr('login_error_generic') ?? 'Une erreur est survenue';
        final errorString = e.toString().toLowerCase();

        if (errorString.contains('user-not-found') ||
            errorString.contains('wrong-password') ||
            errorString.contains('invalid-credential')) {
          message = l?.tr('login_error_wrong_credentials') ?? 'Email ou mot de passe incorrect';
        } else if (errorString.contains('network-request-failed')) {
          message = l?.tr('login_error_network') ?? 'Erreur réseau, vérifiez votre connexion';
        } else if (errorString.contains('too-many-requests')) {
          message = l?.tr('login_error_too_many_attempts') ?? 'Trop de tentatives, réessayez plus tard';
        } else {
          message = e.toString();
        }

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message), backgroundColor: Colors.redAccent),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Connexion en cours par Apple ('apple') ou Google ('google').
  String? _socialBusy;

  /// Apple / Google : téléphone (iOS, Android) et web. Pas sur l'app Windows.
  bool get _socialAvailable =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.android;

  Future<void> _handleSocial({required bool apple}) async {
    if (_socialBusy != null || _isLoading) return;
    setState(() => _socialBusy = apple ? 'apple' : 'google');
    final l = AppLocalizations.of(context);
    try {
      final authService = ref.read(authServiceProvider);
      final outcome = await authService.signInWithSocial(apple: apple);
      if (outcome == SocialSignInOutcome.canceled) return;
      if (outcome == SocialSignInOutcome.clientAccount) {
        await signOutAll(ref);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(l?.tr('login_client_account_error') ??
                "Ce compte est un compte client. Veuillez utiliser l'application Mon Salon pour vous connecter."),
            backgroundColor: Colors.redAccent,
          ));
        }
        return;
      }
      // Même remise à zéro que la connexion par e-mail (jeton + profil).
      await FirebaseAuth.instance.currentUser?.getIdToken(true);
      ref.invalidate(userModelProvider);
      ref.invalidate(userStreamProvider);
      ref.invalidate(employeeSessionProvider);
      // Nouveau compte : le routeur affiche l'onboarding du salon.
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).popUntil((r) => r.isFirst);
      }
    } catch (e) {
      if (!mounted) return;
      final s = e.toString().toLowerCase();
      String message = l?.tr('login_error_generic') ?? 'Une erreur est survenue';
      if (s.contains('account-exists-with-different-credential')) {
        message = l?.tr('login_social_conflict') ??
            'Un compte existe déjà avec cet e-mail. Connectez-vous avec votre mot de passe.';
      } else if (s.contains('network-request-failed')) {
        message = l?.tr('login_error_network') ?? 'Erreur réseau, vérifiez votre connexion';
      } else if (s.contains('blocking-function-error-response') || s.contains('resource-exhausted')) {
        message = l?.tr('register_error_rate_limit') ?? 'Trop de comptes créés. Réessayez plus tard.';
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), backgroundColor: Colors.redAccent),
      );
    } finally {
      if (mounted) setState(() => _socialBusy = null);
    }
  }

  Widget _socialButton({required bool apple, required String label}) {
    final busy = _socialBusy == (apple ? 'apple' : 'google');
    final fg = apple ? Colors.white : AppColors.greenDeep;
    return SizedBox(
      height: 52,
      child: OutlinedButton(
        onPressed: _socialBusy != null || _isLoading ? null : () => _handleSocial(apple: apple),
        style: OutlinedButton.styleFrom(
          backgroundColor: apple ? Colors.black : Colors.white,
          disabledBackgroundColor: apple ? Colors.black : Colors.white,
          foregroundColor: fg,
          side: BorderSide(color: apple ? Colors.black : AppColors.border, width: 1.2),
          shape: const StadiumBorder(),
        ),
        child: busy
            ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: fg))
            : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                apple
                    ? const Icon(Icons.apple, size: 22, color: Colors.white)
                    : const FaIcon(FontAwesomeIcons.google, size: 17, color: Color(0xFF4285F4)),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(label,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.body(15).copyWith(fontWeight: FontWeight.w600, color: fg)),
                ),
              ]),
      ),
    );
  }

  void _handleForgotPassword() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ForgotPasswordScreen(
          initialEmail: _emailController.text.trim(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AuthScaffold(
      child: FadeTransition(
        opacity: _fadeAnim,
        child: SlideTransition(
          position: _slideAnim,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: isTablet(context) ? 0 : 26),
              // Logo
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: Image.asset('assets/icone.png', width: 64, height: 64),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                l?.tr('login_title') ?? 'Mon Salon Pro',
                textAlign: TextAlign.center,
                style: AppText.display(32),
              ),
              const SizedBox(height: 6),
              Text(
                l?.tr('login_subtitle') ?? 'Connectez-vous pour gérer votre salon.',
                textAlign: TextAlign.center,
                style: AppText.muted(14.5),
              ),
              const SizedBox(height: 22),

              // ── Role switcher: Propriétaire (this screen) | Employé (code flow)
              Segmented(
                items: [
                  l?.tr('login_tab_owner') ?? 'Propriétaire',
                  l?.tr('login_tab_employee') ?? 'Employé',
                ],
                selected: 0,
                onSelect: (i) {
                  if (i == 1) {
                    Navigator.push(
                      context,
                      kIsWeb
                          ? instantRoute(const EmployeeLoginScreen())
                          : MaterialPageRoute(builder: (_) => const EmployeeLoginScreen()),
                    );
                  }
                },
              ),
              const SizedBox(height: 18),

              Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AuthTextField(
                      label: l?.tr('login_email_label') ?? 'Email',
                      hint: l?.tr('login_email_hint') ?? 'karim@exemple.com',
                      controller: _emailController,
                      icon: Icons.mail_outline,
                      keyboardType: TextInputType.emailAddress,
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return l?.tr('login_email_required') ?? 'Veuillez entrer votre email';
                        }
                        if (!value.contains('@')) {
                          return l?.tr('login_email_invalid') ?? 'Veuillez entrer un email valide';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 14),
                    AuthTextField(
                      label: l?.tr('login_password_label') ?? 'Mot de passe',
                      hint: l?.tr('login_password_hint') ?? '••••••••••••',
                      controller: _passwordController,
                      icon: Icons.lock_outline,
                      isPassword: true,
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return l?.tr('login_password_required') ?? 'Veuillez entrer votre mot de passe';
                        }
                        if (value.length < 6) {
                          return l?.tr('login_password_min_length') ?? 'Le mot de passe doit faire au moins 6 caractères';
                        }
                        return null;
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),

              // Remember & Forgot Password
              Row(
                children: [
                  Expanded(
                    child: AppCheckbox(
                      value: _rememberMe,
                      onChanged: (v) => setState(() => _rememberMe = v),
                      label: Text(
                        l?.tr('login_remember_me') ?? 'Se souvenir de moi',
                        style: AppText.body(13.5),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerEnd,
                      child: LinkText(
                        l?.tr('login_forgot_password') ?? 'Mot de passe oublié ?',
                        onTap: _handleForgotPassword,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // CTA
              AuthLoadingButton(
                label: l?.tr('login_button') ?? 'Se connecter',
                loading: _isLoading,
                onTap: _handleLogin,
              ),
              if (_socialAvailable) ...[
                const SizedBox(height: 14),
                Row(children: [
                  const Expanded(child: Divider(color: AppColors.border)),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(l?.tr('login_or') ?? 'ou', style: AppText.muted(13)),
                  ),
                  const Expanded(child: Divider(color: AppColors.border)),
                ]),
                const SizedBox(height: 14),
                // Pas de bouton Apple sur Android (décision 29/11) : Google suffit ;
                // il reste sur iPhone et sur le web.
                if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) ...[
                  _socialButton(apple: true, label: l?.tr('login_apple') ?? 'Continuer avec Apple'),
                  const SizedBox(height: 10),
                ],
                _socialButton(apple: false, label: l?.tr('login_google') ?? 'Continuer avec Google'),
                const SizedBox(height: 8),
              ],
              const SizedBox(height: 4),

              // 2026-11-25 : inscription ouverte aussi sur le web (« C'est mon
              // salon » / « Ajouter mon salon » depuis le site).
              Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: LinkText(
                    l?.tr('login_create_account') ?? 'Créer un compte',
                    prefix: l?.tr('login_no_account') ?? 'Pas encore de compte ?',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) =>
                              const BasicRegistrationScreen(isClient: false),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────
// Shared building blocks of the auth screens (login, employee code login,
// forgot password, signup, registration success).
// ─────────────────────────────────────────────────────────────────────────

/// Auth layout: full-screen cream page on phones, centered white card
/// (max [width] px) on a plain cream background on tablets / desktop.
class AuthScaffold extends StatelessWidget {
  const AuthScaffold({
    super.key,
    required this.child,
    this.width = 500,
    this.card = true,
  });

  final Widget child;
  final double width;
  final bool card;

  @override
  Widget build(BuildContext context) {
    // Web dashboard, wide window: brand panel on the start side, the card
    // on the other (the card alone below 1100 px).
    if (kIsWeb && MediaQuery.sizeOf(context).width >= 1100) {
      return Scaffold(
        backgroundColor: AppColors.cream,
        body: Row(children: [
          const Expanded(flex: 6, child: AuthShowcasePanel()),
          Expanded(
            flex: 4,
            child: CenteredPanel(
              width: 480,
              child: card
                  ? AppCard(padding: const EdgeInsets.all(32), radius: 28, child: child)
                  : child,
            ),
          ),
        ]),
      );
    }
    if (isTablet(context)) {
      return Scaffold(
        backgroundColor: AppColors.cream,
        body: SafeArea(
          child: CenteredPanel(
            width: width,
            child: card
                ? AppCard(padding: const EdgeInsets.all(32), radius: 28, child: child)
                : child,
          ),
        ),
      );
    }
    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 10, 24, 32),
          child: child,
        ),
      ),
    );
  }
}

/// Labelled form field (design-system look) with validator support and an
/// optional show/hide toggle for passwords.
class AuthTextField extends StatefulWidget {
  const AuthTextField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.icon,
    this.isPassword = false,
    this.validator,
    this.keyboardType,
    this.textInputAction,
    this.autocorrect = true,
  });

  final String label;
  final String? hint;
  final IconData? icon;
  final bool isPassword;
  final bool autocorrect;
  final TextEditingController controller;
  final String? Function(String?)? validator;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;

  @override
  State<AuthTextField> createState() => _AuthTextFieldState();
}

class _AuthTextFieldState extends State<AuthTextField> {
  bool _obscure = true;

  @override
  Widget build(BuildContext context) {
    final errBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.field),
      borderSide: const BorderSide(color: AppColors.redFg),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FieldLabel(widget.label),
        TextFormField(
 inputFormatters: [LengthLimitingTextInputFormatter(2000)],
          controller: widget.controller,
          validator: widget.validator,
          keyboardType: widget.keyboardType,
          textInputAction: widget.textInputAction,
          autocorrect: widget.autocorrect,
          obscureText: widget.isPassword ? _obscure : false,
          style: AppText.body(14.5, w: FontWeight.w600),
          decoration: InputDecoration(
            hintText: widget.hint,
            prefixIcon: widget.icon != null
                ? Icon(widget.icon, size: 18, color: AppColors.textMuted)
                : null,
            suffixIcon: widget.isPassword
                ? IconButton(
                    icon: Icon(
                      _obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                      color: AppColors.textMuted,
                    ),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  )
                : null,
            errorBorder: errBorder,
            focusedErrorBorder: errBorder.copyWith(
              borderSide: const BorderSide(color: AppColors.redFg, width: 2),
            ),
            errorStyle: AppText.body(12.5, w: FontWeight.w600, c: AppColors.redFg),
            errorMaxLines: 2,
          ),
        ),
      ],
    );
  }
}

/// Primary CTA that swaps its label for a spinner while [loading] (taps are
/// ignored meanwhile).
class AuthLoadingButton extends StatelessWidget {
  const AuthLoadingButton({
    super.key,
    required this.label,
    required this.loading,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool loading;
  final VoidCallback? onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    if (!loading) return PrimaryButton(label, icon: icon, onTap: onTap);
    return Container(
      height: 54,
      width: double.infinity,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.green.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(27),
      ),
      child: const SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white),
      ),
    );
  }
}

/// Round icon badge used at the top of the auth screens.
class AuthIconBadge extends StatelessWidget {
  const AuthIconBadge({
    super.key,
    required this.icon,
    this.bg = AppColors.greenSoft,
    this.fg = AppColors.green,
    this.size = 76,
  });

  final IconData icon;
  final Color bg, fg;
  final double size;

  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
          child: Icon(icon, size: size * .42, color: fg),
        ),
      );
}
