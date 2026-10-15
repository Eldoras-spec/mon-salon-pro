import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../providers/auth_providers.dart';
import '../services/app_localizations.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'login_screen.dart' show AuthScaffold, AuthIconBadge, AuthLoadingButton, AuthTextField;

class ForgotPasswordScreen extends ConsumerStatefulWidget {
  final String initialEmail;

  const ForgotPasswordScreen({super.key, this.initialEmail = ''});

  @override
  ConsumerState<ForgotPasswordScreen> createState() =>
      _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _emailController;
  bool _isLoading = false;
  bool _emailSent = false;

  @override
  void initState() {
    super.initState();
    _emailController = TextEditingController(text: widget.initialEmail);
  }

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _sendResetEmail() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isLoading = true);
    try {
      await ref
          .read(authServiceProvider)
          .sendPasswordResetEmail(_emailController.text.trim());
      if (mounted) {
        setState(() {
          _isLoading = false;
          _emailSent = true;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        final l = AppLocalizations.of(context);
        final errorString = e.toString().toLowerCase();
        String message = l?.tr('login_error_generic') ?? 'Une erreur est survenue';
        if (errorString.contains('user-not-found')) {
          message = l?.tr('forgot_error_user_not_found') ?? 'Aucun compte trouv\u00e9 avec cet email';
        } else if (errorString.contains('network-request-failed')) {
          message = l?.tr('login_error_network') ?? 'Erreur r\u00e9seau, v\u00e9rifiez votre connexion';
        } else if (errorString.contains('too-many-requests')) {
          message = l?.tr('login_error_too_many_attempts') ?? 'Trop de tentatives, r\u00e9essayez plus tard';
        } else if (errorString.contains('invalid-email')) {
          message = l?.tr('login_email_invalid') ?? 'Adresse email invalide';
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
    return AuthScaffold(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (kIsWeb)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () => Navigator.pop(context),
                style: TextButton.styleFrom(padding: EdgeInsets.zero, foregroundColor: AppColors.green),
                icon: const Icon(Icons.arrow_back_rounded, size: 18),
                label: Text(
                  l?.tr('forgot_back_to_login') ?? 'Retour à la connexion',
                  style: AppText.body(13.5, w: FontWeight.w700, c: AppColors.green),
                ),
              ),
            )
          else
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: RoundIconButton(
                icon: Icons.chevron_left_rounded,
                onTap: () => Navigator.pop(context),
              ),
            ),
          SizedBox(height: _emailSent && !isTablet(context) ? 56 : 12),
          _emailSent ? _buildSuccessView(l) : _buildFormView(l),
        ],
      ),
    );
  }

  Widget _buildFormView(AppLocalizations? l) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          kIsWeb
              ? const AuthIconBadge(icon: Icons.key_outlined, size: 56, bg: AppColors.amberBg, fg: AppColors.amberFg)
              : const AuthIconBadge(icon: Icons.key_outlined),
          const SizedBox(height: 12),
          Text(
            l?.tr('forgot_title') ?? 'Mot de passe oublié',
            textAlign: TextAlign.center,
            style: AppText.title(kIsWeb ? 26 : 28),
          ),
          const SizedBox(height: 8),
          Text(
            l?.tr('forgot_subtitle') ?? 'Entrez votre adresse email pour recevoir un lien de réinitialisation.',
            textAlign: TextAlign.center,
            style: AppText.body(14.5, c: AppColors.textMuted, h: 1.5),
          ),
          const SizedBox(height: 22),
          AuthTextField(
            label: l?.tr('forgot_email_label') ?? 'Email',
            hint: l?.tr('forgot_email_hint') ?? 'votre@email.com',
            controller: _emailController,
            icon: Icons.mail_outline,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            validator: (value) {
              if (value == null || value.trim().isEmpty) {
                return l?.tr('login_email_required') ?? 'Veuillez entrer votre email';
              }
              if (!value.contains('@') || !value.contains('.')) {
                return l?.tr('login_email_invalid') ?? 'Veuillez entrer un email valide';
              }
              return null;
            },
          ),
          const SizedBox(height: 18),
          AuthLoadingButton(
            label: l?.tr('forgot_send_button') ?? 'Envoyer le lien',
            loading: _isLoading,
            onTap: _sendResetEmail,
          ),
          // Web: the "Retour à la connexion" link is already on top.
          if (!kIsWeb) ...[
            const SizedBox(height: 4),
            Center(
              child: LinkText(
                l?.tr('forgot_back_to_login') ?? 'Retour à la connexion',
                color: AppColors.textMuted,
                onTap: () => Navigator.pop(context),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSuccessView(AppLocalizations? l) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AuthIconBadge(
          icon: Icons.mark_email_read_rounded,
          bg: AppColors.greenLight,
          fg: AppColors.greenOk,
        ),
        const SizedBox(height: 12),
        Text(
          l?.tr('forgot_success_title') ?? 'Email envoyé !',
          textAlign: TextAlign.center,
          style: AppText.title(28),
        ),
        const SizedBox(height: 8),
        Text(
          l?.tr('forgot_success_message') ?? 'Un lien de réinitialisation a été envoyé à',
          textAlign: TextAlign.center,
          style: AppText.body(14.5, c: AppColors.textMuted, h: 1.5),
        ),
        const SizedBox(height: 4),
        Text(
          _emailController.text.trim(),
          textAlign: TextAlign.center,
          style: AppText.body(15, w: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          l?.tr('forgot_check_inbox') ?? 'Vérifiez votre boîte de réception et vos spams.',
          textAlign: TextAlign.center,
          style: AppText.body(14, c: AppColors.textMuted, h: 1.5),
        ),
        const SizedBox(height: 22),
        PrimaryButton(
          l?.tr('forgot_back_to_login') ?? 'Retour à la connexion',
          onTap: () => Navigator.pop(context),
        ),
        const SizedBox(height: 4),
        Center(
          child: LinkText(
            l?.tr('forgot_resend') ?? 'Renvoyer l\'email',
            onTap: _isLoading
                ? null
                : () {
                    setState(() => _emailSent = false);
                  },
          ),
        ),
      ],
    );
  }
}
