import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/team_member_model.dart';
import '../models/user_model.dart';
import '../providers/auth_providers.dart';
import '../providers/owner_providers.dart';
import '../providers/team_providers.dart';
import '../services/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import '../widgets/member_avatar.dart';

/// Save FCM token for a team member so Cloud Functions can send individual push notifications.
Future<void> _saveMemberFcmToken(String salonId, String memberId) async {
  try {
    final token = await FirebaseMessaging.instance.getToken();
    if (token != null) {
      await FirebaseFirestore.instance
          .collection('salons')
          .doc(salonId)
          .collection('teamMembers')
          .doc(memberId)
          .update({'fcmToken': token});
    }
  } catch (_) {}
}

/// Dark background of the shared-device profile picker.
const Color _bezel = Color(0xFF1F241C);

class TeamProfileSelectorScreen extends ConsumerWidget {
  const TeamProfileSelectorScreen({super.key, required this.userModel});
  final UserModel userModel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final teamAsync = ref.watch(ownerTeamProvider);
    // Watch the live stream so pinHash updates in real-time
    final liveUser = ref.watch(userStreamProvider).valueOrNull ?? userModel;
    final hasPinSet = liveUser.pinHash != null;
    // Already loaded by ownerTeamProvider (which depends on it): no extra read.
    final salon = ref.watch(ownerSalonProvider).valueOrNull;

    final tiles = <Widget>[
      // Owner tile — PIN requis si défini
      _OwnerTile(
        userModel: liveUser,
        onEnter: () {
          ref.read(activeTeamMemberProvider.notifier).state = null;
          ref.read(profileSelectedProvider.notifier).state = true;
        },
      ),
      // Team member tiles
      ...?teamAsync.valueOrNull?.map((m) => _MemberTile(member: m)),
    ];

    // Web dashboard, wide window: 3 tiles per row on the brand green.
    final wide = kIsWeb && MediaQuery.sizeOf(context).width >= 1100;
    return Scaffold(
      backgroundColor: wide ? AppColors.greenDark : _bezel,
      body: SafeArea(
        child: CenteredPanel(
          width: wide ? 560 : 500,
          child: Column(
            children: [
              const SizedBox(height: 12),
              if (salon != null) ...[
                ClipOval(
                  child: salon.logoUrl != null && salon.logoUrl!.isNotEmpty
                      ? Image.network(
                          salon.logoUrl!,
                          width: 56,
                          height: 56,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => _salonInitials(salon.name),
                        )
                      : _salonInitials(salon.name),
                ),
                const SizedBox(height: 10),
                Text(
                  salon.name,
                  textAlign: TextAlign.center,
                  style: AppText.body(13,
                      w: FontWeight.w600,
                      c: AppColors.cream.withValues(alpha: 0.7)),
                ),
                const SizedBox(height: 4),
              ],
              Text(
                l?.tr('selector_title') ?? 'Qui êtes-vous ?',
                textAlign: TextAlign.center,
                style: AppText.title(32).copyWith(color: AppColors.cream),
              ),
              const SizedBox(height: 6),
              Text(
                l?.tr('selector_subtitle') ?? 'Sélectionnez votre profil pour continuer',
                textAlign: TextAlign.center,
                style: AppText.body(13.5,
                    c: AppColors.cream.withValues(alpha: 0.55)),
              ),
              const SizedBox(height: 28),

              GridView.count(
                crossAxisCount: wide ? 3 : 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 1.0,
                children: tiles,
              ),

              if (teamAsync.isLoading && !teamAsync.hasValue)
                const Padding(
                  padding: EdgeInsets.only(top: 20),
                  child: CircularProgressIndicator(color: AppColors.greenBar),
                ),

              const SizedBox(height: 24),

              // Skip button — masqué si le propriétaire a un PIN
              if (!hasPinSet)
                LinkText(
                  l?.tr('selector_continue_owner') ?? 'Continuer en tant que propriétaire',
                  color: AppColors.cream.withValues(alpha: 0.55),
                  onTap: () {
                    ref.read(activeTeamMemberProvider.notifier).state = null;
                    ref.read(profileSelectedProvider.notifier).state = true;
                  },
                ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }

  Widget _salonInitials(String name) => Avatar(
        name,
        size: 56,
        serif: true,
        tone: (AppColors.cream, AppColors.greenDark),
        initials: name.trim().isEmpty ? '?' : null,
      );
}

// ─── Profile tile (shared look) ───────────────────────────────────────────────

class _ProfileTile extends StatelessWidget {
  const _ProfileTile({
    required this.name,
    required this.photoUrl,
    required this.role,
    required this.locked,
    required this.onTap,
    this.highlight = false,
  });
  final String name;
  final String? photoUrl;
  final String role;
  final bool locked;
  final bool highlight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(22);
    return Material(
      color: AppColors.cream.withValues(alpha: highlight ? 0.10 : 0.06),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(
          color: highlight
              ? AppColors.greenBar.withValues(alpha: 0.55)
              : AppColors.cream.withValues(alpha: 0.12),
          width: highlight ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  MemberAvatar(name: name, photoUrl: photoUrl, radius: 32),
                  if (locked)
                    Positioned(
                      right: -4,
                      bottom: -4,
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: AppColors.greenDark,
                          shape: BoxShape.circle,
                          border: Border.all(color: _bezel, width: 2),
                        ),
                        child: const Icon(Icons.lock_outline_rounded,
                            size: 13, color: AppColors.cream),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: AppText.body(15, w: FontWeight.w700, c: AppColors.cream),
              ),
              const SizedBox(height: 2),
              Text(
                role,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: AppText.body(12,
                    w: FontWeight.w600,
                    c: highlight
                        ? AppColors.greenBar
                        : AppColors.cream.withValues(alpha: 0.65)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Owner Tile ───────────────────────────────────────────────────────────────

class _OwnerTile extends ConsumerWidget {
  const _OwnerTile({required this.userModel, required this.onEnter});
  final UserModel userModel;
  final VoidCallback onEnter;

  void _onTap(BuildContext context) {
    if (userModel.pinHash != null) {
      showDialog(
        context: context,
        builder: (ctx) => _PinDialog(
          memberName: userModel.fullName,
          photoUrl: userModel.profileImageUrl,
          expectedHash: userModel.pinHash!,
          isOwner: true,
          userId: userModel.id,
          onSuccess: () {
            Navigator.pop(ctx);
            onEnter();
          },
        ),
      );
    } else {
      onEnter();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    return _ProfileTile(
      name: userModel.fullName,
      photoUrl: userModel.profileImageUrl,
      role: l?.tr('selector_owner') ?? 'Propriétaire',
      locked: userModel.pinHash != null,
      highlight: true,
      onTap: () => _onTap(context),
    );
  }
}

// ─── Member Tile ──────────────────────────────────────────────────────────────

class _MemberTile extends ConsumerWidget {
  const _MemberTile({required this.member});
  final TeamMemberModel member;

  String _roleLabel(BuildContext context) {
    final l = AppLocalizations.of(context);
    return member.role == 'gerant'
        ? (l?.tr('selector_manager') ?? 'Gérant(e)')
        : (l?.tr('selector_employee') ?? 'Employé(e)');
  }

  void _showPinDialog(BuildContext context, WidgetRef ref) {
    showDialog(
      context: context,
      builder: (ctx) => _PinDialog(
        memberName: member.name,
        photoUrl: member.photoUrl,
        expectedHash: member.pinHash,
        onSuccess: () {
          Navigator.pop(ctx);
          ref.read(activeTeamMemberProvider.notifier).state = member;
          ref.read(profileSelectedProvider.notifier).state = true;
          final uid = FirebaseAuth.instance.currentUser?.uid;
          if (uid != null) _saveMemberFcmToken(uid, member.id);
        },
      ),
    );
  }

  void _enterDirectly(WidgetRef ref) {
    ref.read(activeTeamMemberProvider.notifier).state = member;
    ref.read(profileSelectedProvider.notifier).state = true;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) _saveMemberFcmToken(uid, member.id);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // New gérant accounts have no PIN (they authenticate on their own
    // device via the WhatsApp login code). Old accounts created before
    // that change still carry a `pinHash` — keep prompting for them so
    // existing setups don't suddenly bypass the lock.
    final requiresPin = member.role == 'gerant' && member.pinHash.isNotEmpty;
    // No "share login code" button here: this selector is visible to
    // whoever holds the shared device (an employee could read the
    // gérant's code). Codes are shared from the owner's Team screen.
    return _ProfileTile(
      name: member.name,
      photoUrl: member.photoUrl,
      role: _roleLabel(context),
      locked: requiresPin,
      onTap: requiresPin
          ? () => _showPinDialog(context, ref)
          : () => _enterDirectly(ref),
    );
  }
}

// ─── PIN Dialog ───────────────────────────────────────────────────────────────

class _PinDialog extends StatefulWidget {
  const _PinDialog({
    required this.memberName,
    required this.expectedHash,
    required this.onSuccess,
    this.photoUrl,
    this.isOwner = false,
    this.userId,
  });
  final String memberName;
  final String? photoUrl;
  final String expectedHash;
  final VoidCallback onSuccess;
  final bool isOwner;
  final String? userId;

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog>
    with SingleTickerProviderStateMixin {
  final _pinCtrl = TextEditingController();
  bool _wrong = false;
  late AnimationController _shakeCtrl;
  late Animation<double> _shakeAnim;

  @override
  void initState() {
    super.initState();
    _shakeCtrl = AnimationController(
      duration: const Duration(milliseconds: 400),
      vsync: this,
    );
    _shakeAnim = Tween<double>(begin: 0, end: 10).animate(
      CurvedAnimation(parent: _shakeCtrl, curve: Curves.elasticIn),
    );
  }

  @override
  void dispose() {
    _pinCtrl.dispose();
    _shakeCtrl.dispose();
    super.dispose();
  }

  void _verify() {
    final entered = hashPin(_pinCtrl.text.trim());
    if (entered == widget.expectedHash) {
      widget.onSuccess();
    } else {
      setState(() => _wrong = true);
      _pinCtrl.clear();
      _shakeCtrl.forward(from: 0);
    }
  }

  void _showForgotPin() {
    final l = AppLocalizations.of(context);
    final emailCtrl = TextEditingController();
    final passwordCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) {
        bool loading = false;
        return StatefulBuilder(
          builder: (ctx, setDialogState) => Dialog(
            insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 56,
                        height: 56,
                        decoration: const BoxDecoration(
                            color: AppColors.greenSoft, shape: BoxShape.circle),
                        child: const Icon(Icons.lock_reset_rounded,
                            color: AppColors.green),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      l?.tr('selector_forgot_pin_title') ?? 'PIN oublié ?',
                      style: AppText.title(21),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      l?.tr('selector_forgot_pin_subtitle') ?? 'Connectez-vous avec votre email et mot de passe pour supprimer le PIN.',
                      style: AppText.muted(13),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 18),
                    AppField(
                      controller: emailCtrl,
                      label: l?.tr('login_email_label') ?? 'Email',
                      keyboard: TextInputType.emailAddress,
                      fill: AppColors.cream,
                    ),
                    const SizedBox(height: 12),
                    AppField(
                      controller: passwordCtrl,
                      label: l?.tr('login_password_label') ?? 'Mot de passe',
                      obscure: true,
                      fill: AppColors.cream,
                    ),
                    const SizedBox(height: 18),
                    if (loading)
                      Container(
                        height: 50,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: AppColors.green.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(25),
                        ),
                        child: const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                color: Colors.white, strokeWidth: 2)),
                      )
                    else
                      PrimaryButton(
                        l?.tr('selector_confirm') ?? 'Confirmer',
                        height: 50,
                        onTap: () async {
                          setDialogState(() => loading = true);
                          try {
                            final user = FirebaseAuth.instance.currentUser;
                            if (user == null || user.email == null) throw Exception('No user');

                            final credential = EmailAuthProvider.credential(
                              email: emailCtrl.text.trim(),
                              password: passwordCtrl.text.trim(),
                            );
                            await user.reauthenticateWithCredential(credential);

                            // Re-auth successful — remove PIN
                            await FirebaseFirestore.instance
                                .collection('users')
                                .doc(widget.userId)
                                .update({'pinHash': FieldValue.delete()});

                            if (ctx.mounted) Navigator.pop(ctx); // close forgot dialog
                            // onSuccess will pop the PIN dialog and call onEnter()
                            widget.onSuccess();

                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(l?.tr('selector_pin_removed') ?? 'PIN supprimé. Vous pouvez en définir un nouveau depuis votre profil.'),
                                  backgroundColor: Colors.green,
                                ),
                              );
                            }
                          } on FirebaseAuthException catch (e) {
                            setDialogState(() => loading = false);
                            final msg = e.code == 'wrong-password' || e.code == 'invalid-credential'
                                ? (l?.tr('selector_wrong_credentials') ?? 'Email ou mot de passe incorrect')
                                : (l?.tr('common_error_short') ?? 'Erreur');
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                SnackBar(content: Text(msg), backgroundColor: Colors.red),
                              );
                            }
                          } catch (e) {
                            setDialogState(() => loading = false);
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                SnackBar(content: Text('${l?.tr('common_error_short') ?? 'Erreur'}: $e'), backgroundColor: Colors.red),
                              );
                            }
                          }
                        },
                      ),
                    const SizedBox(height: 8),
                    SoftButton(
                      l?.tr('selector_cancel') ?? 'Annuler',
                      onTap: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    MemberAvatar(
                        name: widget.memberName,
                        photoUrl: widget.photoUrl,
                        radius: 28),
                    Positioned(
                      right: -4,
                      bottom: -4,
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: AppColors.greenDark,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                        child: const Icon(Icons.lock_outline_rounded,
                            size: 12, color: AppColors.cream),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                widget.memberName,
                style: AppText.title(22),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              Text(
                l?.tr('selector_enter_pin') ?? 'Entrez votre PIN à 6 chiffres',
                style: AppText.muted(13.5),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 18),
              AnimatedBuilder(
                animation: _shakeAnim,
                builder: (ctx, child) => Transform.translate(
                  offset: Offset(
                      _shakeAnim.value * (_shakeCtrl.value < 0.5 ? 1 : -1), 0),
                  child: child,
                ),
                child: TextField(
                  controller: _pinCtrl,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  maxLength: 6,
                  autofocus: true,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(6),
                  ],
                  onSubmitted: (_) => _verify(),
                  style: AppText.body(22, w: FontWeight.w700)
                      .copyWith(letterSpacing: 12),
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: '••••••',
                    hintStyle: AppText.body(22, c: AppColors.textDisabled)
                        .copyWith(letterSpacing: 8),
                    errorText: _wrong ? (l?.tr('selector_pin_incorrect') ?? 'PIN incorrect') : null,
                    fillColor: AppColors.cream,
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.field),
                      borderSide: BorderSide(
                        color: _wrong ? AppColors.redFg : AppColors.border,
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.isOwner)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: LinkText(
                    l?.tr('selector_forgot_pin') ?? 'PIN oublié ?',
                    onTap: _showForgotPin,
                  ),
                ),
              const SizedBox(height: 12),
              PrimaryButton(
                l?.tr('selector_enter') ?? 'Entrer',
                height: 50,
                onTap: _verify,
              ),
              const SizedBox(height: 8),
              SoftButton(
                l?.tr('selector_cancel') ?? 'Annuler',
                onTap: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
