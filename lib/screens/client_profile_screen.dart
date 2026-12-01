import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/country_phone_field.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import '../widgets/whatsapp_otp_dialog.dart';
import '../models/user_model.dart';
import '../providers/auth_providers.dart';
import '../providers/owner_providers.dart';
import '../services/auth_service.dart';
import '../services/app_localizations.dart';
import '../providers/locale_provider.dart';
import '../services/locale_service.dart';
import '../utils/media_compressor.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'login_screen.dart';
import 'zayna/zayna_page.dart';
import 'owner_subscription_screen.dart';
import 'owner_guide_screen.dart' show OwnerGuidePage;
import '../services/plan_config.dart';
import '../widgets/zayna_coming_soon.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../providers/team_providers.dart';

/// True when someone other than the owner is using the app: an employee
/// logged in with their code, OR a gérant/member picked in the profile
/// selector on the owner's device (that path reuses the owner's Firebase
/// session, so `employeeSessionProvider` alone misses it). Account-level
/// actions — delete account, PIN, subscription, bot, password — are hidden.
bool _isStaffSession(WidgetRef ref) =>
    ref.watch(employeeSessionProvider).valueOrNull != null ||
    ref.watch(activeTeamMemberProvider) != null;

String _hashPin(String pin) {
  final bytes = utf8.encode(pin);
  return sha256.convert(bytes).toString();
}

/// Bottom sheet on phone (scrollable, keyboard-aware), centered dialog
/// (max 600 px) on tablet.
Future<T?> _showProfileSheet<T>(
  BuildContext context, {
  required String title,
  required Widget Function(BuildContext) builder,
}) {
  if (isTablet(context)) {
    return showAdaptiveSheet<T>(context, title: title, builder: builder);
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppRadius.sheet),
      ),
    ),
    builder: (ctx) => Padding(
      padding: EdgeInsets.fromLTRB(
        22,
        18,
        22,
        24 + MediaQuery.viewInsetsOf(ctx).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(title, style: AppText.title(23))),
                RoundIconButton(
                  icon: Icons.close_rounded,
                  bg: AppColors.beige,
                  size: 40,
                  onTap: () => Navigator.pop(ctx),
                ),
              ],
            ),
            const SizedBox(height: 14),
            builder(ctx),
          ],
        ),
      ),
    ),
  );
}

/// Primary button that shows a spinner while [loading].
class _BusyPrimaryButton extends StatelessWidget {
  const _BusyPrimaryButton(
    this.label, {
    required this.loading,
    required this.onTap,
  });
  final String label;
  final bool loading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    if (!loading) {
      return PrimaryButton(label, height: 52, onTap: onTap);
    }
    return Container(
      height: 52,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.green.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(26),
      ),
      child: const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
      ),
    );
  }
}

// ── Screen ───────────────────────────────────────────────────────────────────

class ClientProfileScreen extends ConsumerStatefulWidget {
  const ClientProfileScreen({super.key});

  @override
  ConsumerState<ClientProfileScreen> createState() =>
      _ClientProfileScreenState();
}

class _ClientProfileScreenState extends ConsumerState<ClientProfileScreen> {
  late final Future<PackageInfo> _packageInfo = PackageInfo.fromPlatform();
  bool _uploadingPhoto = false;

  Future<void> _pickPhoto(UserModel user) async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (picked == null || !mounted) return;

    // Compress image before upload
    final overlay = MediaCompressor.showCompressionOverlay(
      context,
      isVideo: false,
    );
    final result = await MediaCompressor.compressImage(picked);
    overlay.remove();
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

    setState(() => _uploadingPhoto = true);
    try {
      final url = await AuthService().uploadProfilePicture(
        user.id,
        result.file,
      );
      await AuthService().updateProfileImageUrl(user.id, url);
      // userStreamProvider auto-updates — no invalidation needed
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)?.tr('common_error_retry') ??
                  'Une erreur est survenue. Réessayez.',
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _uploadingPhoto = false);
    }
  }

  Future<void> _signOut() async {
    await signOutAll(ref);
    if (mounted) {
      Navigator.of(
        context,
        rootNavigator: true,
      ).popUntil((route) => route.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final userAsync = ref.watch(userStreamProvider);
    final tablet = isTablet(context);

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: userAsync.when(
        loading: () => const Center(
          child: CircularProgressIndicator(color: AppColors.green),
        ),
        error: (e, _) => Center(
          child: Text(
            (l?.tr('common_error') ?? 'Erreur : {error}').replaceAll(
              '{error}',
              '$e',
            ),
          ),
        ),
        data: (user) {
          if (user == null) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l?.tr('profile_not_found') ?? 'Profil introuvable',
                    style: AppText.body(15, w: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  LinkText(
                    l?.tr('profile_retry') ?? 'Réessayer',
                    onTap: () => ref.invalidate(userStreamProvider),
                  ),
                ],
              ),
            );
          }
          final isOwner = user.userType == UserType.owner;
          final staff = _isStaffSession(ref);
          final wide = isWideLayout(context);
          final content = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (wide)
                      DeskHeader(l?.tr('profile_title') ?? 'Profil')
                    else
                      Text(
                        l?.tr('profile_title') ?? 'Profil',
                        style: AppText.title(28),
                      ),
                    const SizedBox(height: 18),

                    // ── Avatar + identity ──────────────────────────────────
                    _AvatarSection(
                      user: user,
                      uploading: _uploadingPhoto,
                      // Staff sessions have no users/{uid} doc to write the
                      // photo to: no photo editing there.
                      onPickPhoto: staff ? null : () => _pickPhoto(user),
                      staffRole:
                          ref.watch(activeTeamMemberProvider)?.role ??
                          ref.watch(employeeSessionProvider).valueOrNull?.role,
                    ),

                    const SizedBox(height: 20),

                    // ── Mon compte ─────────────────────────────────────────
                    // Hidden for employees (code-logged): they don't have a
                    // users/{uid} doc so editing would silently fail, and a
                    // phone field here could confuse the account/phone flow.
                    if (!staff) ...[
                      _AccountCard(user: user, onSaved: () {}),
                      const SizedBox(height: 14),
                    ],

                    // ── Section spécifique au type ─────────────────────────
                    if (isOwner) ...[
                      _SalonShortcuts(user: user),
                      if (!staff) const _SocialLinksCard(),
                    ] else ...[
                      _ClientStatsCard(user: user),
                      const SizedBox(height: 14),
                    ],

                    // ── Réglages ───────────────────────────────────────────
                    // Owner: dedicated "Réglages" page. Staff sessions only
                    // have language / notifications / help, shown inline.
                    if (!staff)
                      AppCard(
                        padding: EdgeInsets.zero,
                        child: ListRow(
                          leading: const IconTile(Icons.tune_rounded, size: 36),
                          title: l?.tr('profile_settings') ?? 'Paramètres',
                          chevron: true,
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => _SettingsScreen(user: user),
                            ),
                          ),
                        ),
                      )
                    else
                      _SettingsGroups(user: user),

                    // ── Guide (chat d'aide : mode d'emploi de l'app) ───────
                    const SizedBox(height: 14),
                    AppCard(
                      padding: EdgeInsets.zero,
                      child: ListRow(
                        leading: const IconTile(
                          Icons.menu_book_outlined,
                          bg: AppColors.greenLight,
                          fg: AppColors.greenOk,
                          size: 36,
                        ),
                        title: l?.tr('guide_profile_row_title') ?? 'Guide',
                        subtitle: l?.tr('guide_profile_row_subtitle') ??
                            'Une question sur l’app ? Je vous explique.',
                        chevron: true,
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const OwnerGuidePage(),
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 18),

                    // ── Déconnexion ────────────────────────────────────────
                    DangerButton(
                      l?.tr('profile_sign_out') ?? 'Se déconnecter',
                      icon: Icons.logout_rounded,
                      height: 52,
                      onTap: _signOut,
                    ),

                    const SizedBox(height: 12),
                    Center(
                      child: FutureBuilder<PackageInfo>(
                        future: _packageInfo,
                        builder: (_, snap) => Text(
                          snap.hasData
                              ? 'Mon Salon Pro v${snap.data!.version}'
                              : 'Mon Salon Pro',
                          style: AppText.muted(12),
                        ),
                      ),
                    ),
                  ],
                );
          // Web dashboard (≥ 1100 px): 720 px text column + DeskHeader.
          if (wide) {
            return SafeArea(
              bottom: false,
              child: DeskPage(maxWidth: 720, child: content),
            );
          }
          return SafeArea(
            bottom: false,
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                AppSpace.screen,
                tablet ? 24 : 16,
                AppSpace.screen,
                40,
              ),
              child: MaxWidth(child: content),
            ),
          );
        },
      ),
    );
  }
}

// ── Réglages (pushed page) ───────────────────────────────────────────────────

class _SettingsScreen extends ConsumerWidget {
  const _SettingsScreen({required this.user});
  final UserModel user;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    // Live user so the PIN label (définir / changer) follows changes.
    final live = ref.watch(userStreamProvider).valueOrNull ?? user;
    final tablet = isTablet(context);
    // Web dashboard (≥ 1100 px): 720 px column + DeskHeader with back arrow.
    if (isWideLayout(context)) {
      return Scaffold(
        backgroundColor: AppColors.cream,
        body: SafeArea(
          child: DeskPage(
            maxWidth: 720,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DeskHeader(
                  l?.tr('profile_settings') ?? 'Paramètres',
                  onBack: () => Navigator.maybePop(context),
                ),
                const SizedBox(height: 16),
                _SettingsGroups(user: live),
              ],
            ),
          ),
        ),
      );
    }
    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            AppSpace.screen,
            tablet ? 24 : 12,
            AppSpace.screen,
            40,
          ),
          child: MaxWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ScreenTitle(
                  l?.tr('profile_settings') ?? 'Paramètres',
                  onBack: () => Navigator.maybePop(context),
                ),
                const SizedBox(height: 16),
                _SettingsGroups(user: live),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Avatar section ───────────────────────────────────────────────────────────

class _AvatarSection extends StatelessWidget {
  const _AvatarSection({
    required this.user,
    required this.uploading,
    required this.onPickPhoto,
    this.staffRole,
  });
  final UserModel user;
  final bool uploading;
  final VoidCallback? onPickPhoto;
  // 'gerant' / 'member' when a team member is using the app: the badge
  // said "Propriétaire" for them (their synthetic UserModel is typed owner).
  final String? staffRole;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final isOwner = user.userType == UserType.owner;
    final memberYear = DateFormat('yyyy').format(user.createdAt);

    return Column(
      children: [
        Center(
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              SizedBox(
                width: 96,
                height: 96,
                child: ClipOval(
                  child: uploading
                      ? Container(
                          color: AppColors.greenSoft,
                          child: const Center(
                            child: CircularProgressIndicator(
                              color: AppColors.green,
                              strokeWidth: 2,
                            ),
                          ),
                        )
                      : user.profileImageUrl != null
                      ? Image.network(
                          user.profileImageUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              _avatarFallback(user.fullName),
                        )
                      : _avatarFallback(user.fullName),
                ),
              ),
              if (onPickPhoto != null)
                Positioned(
                  right: -4,
                  bottom: -4,
                  child: GestureDetector(
                    onTap: uploading ? null : onPickPhoto,
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: AppColors.green,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.cream, width: 3),
                      ),
                      child: const Icon(
                        Icons.photo_camera_outlined,
                        color: Colors.white,
                        size: 16,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          user.fullName,
          textAlign: TextAlign.center,
          style: AppText.title(24),
        ),
        if (user.email.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            user.email,
            textAlign: TextAlign.center,
            style: AppText.muted(13),
          ),
        ],
        const SizedBox(height: 10),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 6,
          runSpacing: 6,
          children: [
            Pill(
              staffRole == 'gerant'
                  ? (l?.tr('team_role_manager') ?? 'Gérant(e)')
                  : staffRole != null
                  ? (l?.tr('team_role_member') ?? 'Employé(e)')
                  : isOwner
                  ? (l?.tr('profile_owner') ?? 'Propriétaire')
                  : (l?.tr('profile_client') ?? 'Client'),
              icon: isOwner
                  ? Icons.storefront_outlined
                  : Icons.person_outline_rounded,
              bg: AppColors.greenLight,
              fg: AppColors.greenOk,
              height: 26,
            ),
            Pill(
              (l?.tr('profile_member_since') ?? 'Membre depuis {year}')
                  .replaceAll('{year}', memberYear),
              icon: Icons.calendar_today_outlined,
              height: 26,
            ),
          ],
        ),
      ],
    );
  }

  Widget _avatarFallback(String name) => Avatar(
    name,
    size: 96,
    serif: true,
    initials: name.trim().isEmpty ? '?' : null,
  );
}

// ── Account card (editable) ───────────────────────────────────────────────────

class _AccountCard extends StatelessWidget {
  const _AccountCard({required this.user, required this.onSaved});
  final UserModel user;
  final VoidCallback onSaved;

  void _openEdit(BuildContext context) {
    final l = AppLocalizations.of(context);
    _showProfileSheet(
      context,
      title: l?.tr('profile_edit_title') ?? 'Modifier mon profil',
      builder: (_) => _EditProfileSheet(user: user, onSaved: onSaved),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return _Card(
      title: l?.tr('profile_my_account') ?? 'Mon compte',
      trailing: _CardAction(
        label: l?.tr('profile_edit') ?? 'Modifier',
        onTap: () => _openEdit(context),
      ),
      child: Column(
        children: [
          KvRow(l?.tr('profile_full_name') ?? 'Nom complet', user.fullName),
          KvRow(l?.tr('profile_email') ?? 'Email', user.email),
          KvRow(
            l?.tr('profile_whatsapp') ?? 'WhatsApp',
            user.whatsapp.isNotEmpty ? user.whatsapp : '—',
          ),
          KvRow(
            l?.tr('profile_city') ?? 'Ville',
            user.city.isNotEmpty ? user.city : '—',
          ),
        ],
      ),
    );
  }
}

// ── Client stats card ────────────────────────────────────────────────────────

class _ClientStatsCard extends StatelessWidget {
  const _ClientStatsCard({required this.user});
  final UserModel user;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return _Card(
      title: l?.tr('profile_my_activity') ?? 'Mon activité',
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: StatTile(
                  flat: true,
                  icon: Icons.favorite_border_rounded,
                  value: '${user.favorites.length}',
                  label: l?.tr('profile_favorites') ?? 'Favoris',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StatTile(
                  flat: true,
                  icon: Icons.calendar_today_outlined,
                  iconBg: AppColors.blueBg,
                  iconFg: AppColors.blueFg,
                  value: '—',
                  label: l?.tr('profile_bookings') ?? 'Réservations',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StatTile(
                  flat: true,
                  icon: Icons.star_outline_rounded,
                  iconBg: AppColors.goldBg,
                  iconFg: AppColors.goldFg,
                  value: '—',
                  label: l?.tr('profile_reviews') ?? 'Avis',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Owner salon card ─────────────────────────────────────────────────────────

/// Owner shortcuts that used to sit in Paramètres › Salon: subscription and
/// the Zayna bot. Shown on the profile page itself.
class _SalonShortcuts extends ConsumerWidget {
  const _SalonShortcuts({required this.user});
  final UserModel user;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final staff = _isStaffSession(ref);
    final codeSession = ref.watch(employeeSessionProvider).valueOrNull != null;
    final ownerAccount = user.userType == UserType.owner && !staff;

    final salonRows = <Widget>[
      // ── Abonnement (propriétaire uniquement — pas pour les gérants
      // qui partagent la session owner via custom token) ──────────
      if (ownerAccount && !codeSession)
        ListRow(
          leading: const IconTile(
            Icons.workspace_premium_outlined,
            bg: AppColors.goldBg,
            fg: AppColors.goldFg,
            size: 36,
          ),
          title: l?.tr('menu_subscription') ?? 'Mon abonnement',
          chevron: true,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const OwnerSubscriptionScreen()),
          ),
        ),
      // ── Assistant BOT (propriétaire uniquement, gate Business in-screen) ─
      if (ownerAccount)
        ListRow(
          leading: const IconTile(
            Icons.smart_toy_outlined,
            bg: AppColors.greenDark,
            fg: AppColors.greenMint,
            size: 36,
          ),
          title: l?.tr('menu_bot_settings') ?? 'Assistant BOT',
          trailing: PlanConfig.zaynaAvailable
              ? null
              : Pill(l?.tr('zayna_soon_pill') ?? 'Bientôt',
                  bg: AppColors.goldBg, fg: AppColors.goldFg),
          chevron: true,
          onTap: () => PlanConfig.zaynaAvailable
              ? Navigator.push(
                  context,
                  MaterialPageRoute(
                      // salonId == uid of the owner.
                      builder: (_) => ZaynaPage(
                          salonId: FirebaseAuth.instance.currentUser?.uid ?? '')),
                )
              : showZaynaComingSoonSheet(context),
        ),
    ];

    if (salonRows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8, top: 4),
            child: Text((l?.tr('profile_group_salon') ?? 'Salon').toUpperCase(), style: AppText.label()),
          ),
          DividedList(children: salonRows),
        ],
      ),
    );
  }
}

class _SocialLinksCard extends ConsumerStatefulWidget {
  const _SocialLinksCard();

  @override
  ConsumerState<_SocialLinksCard> createState() => _SocialLinksCardState();
}

class _SocialLinksCardState extends ConsumerState<_SocialLinksCard> {
  bool _editing = false;
  bool _saving = false;

  late final TextEditingController _instagramCtrl;
  late final TextEditingController _facebookCtrl;
  late final TextEditingController _tiktokCtrl;
  bool _initialized = false;

  void _initControllers(Map<String, String> links, String country) {
    if (_initialized) return;
    _instagramCtrl = TextEditingController(text: links['instagram'] ?? '');
    _facebookCtrl = TextEditingController(text: links['facebook'] ?? '');
    _tiktokCtrl = TextEditingController(text: links['tiktok'] ?? '');
    _initialized = true;
  }

  @override
  void dispose() {
    if (_initialized) {
      _instagramCtrl.dispose();
      _facebookCtrl.dispose();
      _tiktokCtrl.dispose();
    }
    super.dispose();
  }

  Future<void> _save(String salonId) async {
    setState(() => _saving = true);
    try {
      // Mirror the owner's verified `users.whatsapp` into the salon's
      // socialLinks.whatsapp so the public view (client app + website)
      // keeps showing a working WhatsApp without the owner managing two
      // values. user.whatsapp stays the SoT (OTP-verified, used by bot,
      // alerts, etc.) — the social-links copy is a denormalised read.
      final ownerWhatsapp = ref.read(userStreamProvider).valueOrNull?.whatsapp ?? '';
      await FirebaseFirestore.instance.collection('salons').doc(salonId).update(
        {
          'socialLinks': {
            'instagram': _instagramCtrl.text.trim().replaceAll('@', ''),
            'facebook': _facebookCtrl.text.trim().replaceAll('@', ''),
            'tiktok': _tiktokCtrl.text.trim().replaceAll('@', ''),
            'whatsapp': ownerWhatsapp,
          },
        },
      );
      ref.invalidate(ownerSalonProvider);
      if (mounted) {
        setState(() {
          _editing = false;
          _saving = false;
        });
        final l = AppLocalizations.of(context);
        showToast(
          context,
          l?.tr('profile_social_updated') ?? 'Réseaux sociaux mis à jour',
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)?.tr('common_error_retry') ??
                  'Une erreur est survenue. Réessayez.',
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final salonAsync = ref.watch(ownerSalonProvider);
    final salon = salonAsync.valueOrNull;
    if (salon == null) return const SizedBox.shrink();

    _initControllers(salon.socialLinks, salon.country);

    final l = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: _Card(
        title: l?.tr('profile_social_links') ?? 'Réseaux sociaux',
        trailing: _saving
            ? const Padding(
                padding: EdgeInsets.all(8),
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.green,
                  ),
                ),
              )
            : _CardAction(
                label: _editing
                    ? (l?.tr('common_save') ?? 'Enregistrer')
                    : (l?.tr('profile_edit') ?? 'Modifier'),
                onTap: () {
                  if (_editing) {
                    _save(salon.id);
                  } else {
                    setState(() => _editing = true);
                  }
                },
              ),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Column(
            children: [
              _socialRow(
                icon: FontAwesomeIcons.instagram,
                color: const Color(0xFFE1306C),
                label: 'Instagram',
                controller: _instagramCtrl,
                hint: 'nom_utilisateur',
              ),
              _socialRow(
                icon: FontAwesomeIcons.facebook,
                color: const Color(0xFF1877F2),
                label: 'Facebook',
                controller: _facebookCtrl,
                hint: 'nom_utilisateur',
              ),
              _socialRow(
                icon: FontAwesomeIcons.tiktok,
                color: AppColors.greenDark,
                label: 'TikTok',
                controller: _tiktokCtrl,
                hint: 'nom_utilisateur',
              ),
              // WhatsApp row removed — the OTP-verified number stored in
              // `users/{uid}.whatsapp` is the single source of truth (used
              // by OTP, the bot's owner identification, quota alerts, etc.).
              // We auto-mirror it into `salon.socialLinks.whatsapp` on save
              // so the public salon view (which reads socialLinks.whatsapp)
              // keeps the same value without the owner having to enter it
              // twice.
            ],
          ),
        ),
      ),
    );
  }

  Widget _socialRow({
    required FaIconData icon,
    required Color color,
    required String label,
    required TextEditingController controller,
    required String hint,
  }) {
    final tile = Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.beige,
        borderRadius: BorderRadius.circular(11),
      ),
      child: FaIcon(icon, color: color, size: 16),
    );
    if (_editing) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            tile,
            const SizedBox(width: 12),
            Expanded(
              child: AppField(
                controller: controller,
                hint: hint,
                fill: AppColors.cream,
              ),
            ),
          ],
        ),
      );
    }
    final empty = controller.text.isEmpty;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Row(
        children: [
          tile,
          const SizedBox(width: 12),
          Text(label, style: AppText.body(14.5, w: FontWeight.w700)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              empty
                  ? (AppLocalizations.of(
                          context,
                        )?.tr('profile_social_not_set') ??
                        'Non renseigné')
                  : controller.text,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.body(
                13.5,
                w: FontWeight.w600,
                c: empty ? AppColors.textDisabled : AppColors.greenDeep,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // _whatsappRow() removed — see comment in build(). The WhatsApp number
  // displayed publicly on the salon page is auto-mirrored from the
  // owner's verified `users/{uid}.whatsapp` (set during signup OTP).
}

// ── Settings groups ───────────────────────────────────────────────────────────

class _SettingsGroups extends ConsumerStatefulWidget {
  const _SettingsGroups({required this.user});
  final UserModel user;

  @override
  ConsumerState<_SettingsGroups> createState() => _SettingsGroupsState();
}

class _SettingsGroupsState extends ConsumerState<_SettingsGroups> {
  late bool _notifs;

  static const _supportCategories = ['Bug', 'Suggestion', 'Question'];

  @override
  void initState() {
    super.initState();
    _notifs = widget.user.notificationsEnabled;
  }

  Future<void> _toggleNotifs(bool value) async {
    setState(() => _notifs = value);
    await FirebaseFirestore.instance
        .collection('users')
        .doc(widget.user.id)
        .update({'notificationsEnabled': value});
  }

  void _openSecurity() {
    final l = AppLocalizations.of(context);
    _showProfileSheet(
      context,
      title: l?.tr('profile_security_title') ?? 'Sécurité',
      builder: (_) => _SecuritySheet(userEmail: widget.user.email),
    );
  }

  void _openChangePin() {
    final l = AppLocalizations.of(context);
    _showProfileSheet(
      context,
      title: widget.user.pinHash != null
          ? (l?.tr('profile_pin_title_change') ?? 'Changer le PIN de profil')
          : (l?.tr('profile_pin_title_set') ?? 'Définir un PIN de profil'),
      builder: (_) => _ChangePinSheet(user: widget.user),
    );
  }

  void _openSupport(String category) {
    final l = AppLocalizations.of(context);
    _showProfileSheet(
      context,
      title: l?.tr('profile_support_title') ?? 'Aide & Support',
      builder: (_) =>
          _SupportSheet(user: widget.user, initialCategory: category),
    );
  }

  Future<void> _setLanguage(String code) async {
    if (code == 'auto') {
      await LocaleService.resetToAuto();
      final detected = await LocaleService.getSavedLocale();
      ref.read(localeProvider.notifier).setLocale(detected);
    } else {
      ref.read(localeProvider.notifier).setLocale(Locale(code));
    }
  }

  Future<void> _deleteAccount() async {
    final l = AppLocalizations.of(context);
    final confirm1 = await showConfirm(
      context,
      icon: Icons.warning_amber_rounded,
      title: l?.tr('profile_delete_title') ?? 'Supprimer votre compte ?',
      text:
          l?.tr('profile_delete_message') ??
          'Cette action est irréversible. Toutes vos données, réservations et conversations seront définitivement supprimées.',
      confirm: l?.tr('common_delete') ?? 'Supprimer',
      cancel: l?.tr('common_cancel') ?? 'Annuler',
    );
    if (confirm1 != true || !mounted) return;

    final confirm2 = await showConfirm(
      context,
      icon: Icons.delete_forever_outlined,
      title:
          l?.tr('profile_delete_confirm_title') ?? 'Êtes-vous vraiment sûr ?',
      text:
          l?.tr('profile_delete_confirm_message') ??
          'Votre compte et toutes vos données seront supprimés de façon permanente. Cette action ne peut pas être annulée.',
      confirm:
          l?.tr('profile_delete_confirm') ?? 'Oui, supprimer définitivement',
      cancel: l?.tr('profile_delete_keep') ?? 'Non, garder mon compte',
    );
    if (confirm2 != true || !mounted) return;

    try {
      await AuthService().deleteAccount();
      if (mounted) {
        ref.invalidate(authStateProvider);
        ref.invalidate(userModelProvider);
        ref.invalidate(employeeSessionProvider);
        Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const LoginScreen()),
          (route) => false,
        );
      }
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      String msg =
          l?.tr('profile_delete_error') ?? 'Erreur lors de la suppression.';
      if (e.code == 'requires-recent-login') {
        msg =
            l?.tr('profile_delete_relogin') ??
            'Veuillez vous reconnecter puis réessayer la suppression.';
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(msg), backgroundColor: Colors.red));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            (l?.tr('common_error') ?? 'Erreur : {error}').replaceAll(
              '{error}',
              '$e',
            ),
          ),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Widget _group(String title, List<Widget> rows) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8, top: 4),
          child: Text(title.toUpperCase(), style: AppText.label()),
        ),
        DividedList(children: rows),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = ref.watch(localeProvider);
    final staff = _isStaffSession(ref);
    final codeSession = ref.watch(employeeSessionProvider).valueOrNull != null;
    final ownerAccount = widget.user.userType == UserType.owner && !staff;

    final securityRows = <Widget>[
      // ── Sécurité (owner only: resets the OWNER's password) ───────
      if (!staff)
        ListRow(
          leading: const IconTile(
            Icons.lock_outline_rounded,
            bg: AppColors.blueBg,
            fg: AppColors.blueFg,
            size: 36,
          ),
          title: l?.tr('login_password_label') ?? 'Mot de passe',
          chevron: true,
          onTap: _openSecurity,
        ),
      // ── PIN de profil (propriétaire uniquement) ───────────────────
      if (ownerAccount)
        ListRow(
          leading: const IconTile(
            Icons.pin_outlined,
            bg: AppColors.goldBg,
            fg: AppColors.goldFg,
            size: 36,
          ),
          title: widget.user.pinHash != null
              ? (l?.tr('profile_change_pin') ?? 'Changer le PIN de profil')
              : (l?.tr('profile_set_pin') ?? 'Définir un PIN de profil'),
          subtitle:
              l?.tr('profile_pin_subtitle') ??
              'Demandé sur un appareil partagé',
          chevron: true,
          onTap: _openChangePin,
        ),
    ];

    const langs = ['auto', 'fr', 'en', 'ar', 'es'];
    final langLabels = [
      l?.tr('profile_language_auto') ?? 'Automatique',
      l?.tr('profile_language_fr') ?? 'Français',
      l?.tr('profile_language_en') ?? 'English',
      l?.tr('profile_language_ar') ?? 'العربية',
      l?.tr('profile_language_es') ?? 'Español',
    ];

    final appRows = <Widget>[
      // ── Notifications (inline toggle) ──────────────────────────────
      // Not for code-logged employees: the toggle writes users/{uid},
      // which doesn't exist for them (the write always failed).
      // Hidden on the web: no web push there.
      if (!codeSession && !kIsWeb)
        ListRow(
          leading: const IconTile(
            Icons.notifications_none_rounded,
            bg: AppColors.greenLight,
            fg: AppColors.greenOk,
            size: 36,
          ),
          title: l?.tr('profile_notifications') ?? 'Notifications',
          trailing: AppToggle(
            value: _notifs,
            onChanged: (v) => _toggleNotifs(v),
          ),
        ),
      // ── Langue ─────────────────────────────────────────────────────
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const IconTile(
                  Icons.language_rounded,
                  bg: AppColors.plumBg,
                  fg: AppColors.plumFg,
                  size: 36,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    l?.tr('profile_language') ?? 'Langue',
                    style: AppText.body(14.5, w: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ChipRow(
              items: langLabels,
              selected: langs.indexOf(locale.languageCode),
              scroll: false,
              onSelect: (i) => _setLanguage(langs[i]),
            ),
          ],
        ),
      ),
    ];

    final helpRows = <Widget>[
      for (final cat in _supportCategories)
        ListRow(
          leading: cat == 'Bug'
              ? const IconTile(
                  Icons.bug_report_outlined,
                  bg: AppColors.redBg,
                  fg: AppColors.redFg,
                  size: 36,
                )
              : cat == 'Suggestion'
              ? const IconTile(
                  Icons.lightbulb_outline_rounded,
                  bg: AppColors.greenLight,
                  fg: AppColors.greenOk,
                  size: 36,
                )
              : const IconTile(
                  Icons.help_outline_rounded,
                  bg: AppColors.terraBg,
                  fg: AppColors.terraFg,
                  size: 36,
                ),
          title: cat == 'Bug'
              ? (l?.tr('profile_support_category_bug') ?? 'Bug')
              : cat == 'Suggestion'
              ? (l?.tr('profile_support_category_suggestion') ?? 'Suggestion')
              : (l?.tr('profile_support_category_question') ?? 'Question'),
          chevron: true,
          onTap: () => _openSupport(cat),
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (securityRows.isNotEmpty)
          _group(l?.tr('profile_security') ?? 'Sécurité', securityRows),
        _group(l?.tr('profile_group_app') ?? 'Application', appRows),
        _group(l?.tr('profile_help_support') ?? 'Aide & Support', helpRows),
        // ── Supprimer le compte (owner only) ─────────────────────────
        if (!staff)
          _group(l?.tr('profile_group_danger') ?? 'Zone sensible', [
            ListRow(
              leading: const IconTile(
                Icons.delete_outline_rounded,
                bg: AppColors.redBg,
                fg: AppColors.redFg,
                size: 36,
              ),
              title: l?.tr('profile_delete_account') ?? 'Supprimer mon compte',
              subtitle:
                  l?.tr('profile_delete_subtitle') ??
                  'Double confirmation demandée',
              titleColor: AppColors.redFg,
              chevron: true,
              onTap: _deleteAccount,
            ),
          ]),
      ],
    );
  }
}

// ── Security sheet ────────────────────────────────────────────────────────────

class _SecuritySheet extends StatefulWidget {
  const _SecuritySheet({required this.userEmail});
  final String userEmail;

  @override
  State<_SecuritySheet> createState() => _SecuritySheetState();
}

class _SecuritySheetState extends State<_SecuritySheet> {
  bool _loading = false;
  bool _sent = false;

  Future<void> _resetPassword() async {
    setState(() => _loading = true);
    try {
      await sendMonSalonPasswordReset(widget.userEmail);
      if (mounted)
        setState(() {
          _sent = true;
          _loading = false;
        });
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)?.tr('common_error_retry') ??
                  'Une erreur est survenue. Réessayez.',
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_sent) ...[
          InfoBox(
            icon: Icons.check_circle_outline_rounded,
            bg: AppColors.greenLight,
            fg: AppColors.greenOk,
            text:
                (l?.tr('profile_security_reset_sent') ??
                        'Un email de réinitialisation a été envoyé à {email}')
                    .replaceAll('{email}', widget.userEmail),
          ),
          const SizedBox(height: 20),
          PrimaryButton(
            l?.tr('profile_security_close') ?? 'Fermer',
            height: 52,
            onTap: () => Navigator.pop(context),
          ),
        ] else ...[
          InfoBox(
            icon: Icons.lock_outline_rounded,
            text:
                (l?.tr('profile_security_reset_hint') ??
                        'Un lien de réinitialisation sera envoyé à\n{email}')
                    .replaceAll('{email}', widget.userEmail),
          ),
          const SizedBox(height: 20),
          _BusyPrimaryButton(
            l?.tr('profile_security_reset_button') ??
                'Réinitialiser le mot de passe',
            loading: _loading,
            onTap: _resetPassword,
          ),
        ],
      ],
    );
  }
}

// ── Support sheet ─────────────────────────────────────────────────────────────

class _SupportSheet extends StatefulWidget {
  const _SupportSheet({required this.user, this.initialCategory = 'Bug'});
  final UserModel user;
  final String initialCategory;

  @override
  State<_SupportSheet> createState() => _SupportSheetState();
}

class _SupportSheetState extends State<_SupportSheet> {
  late String _category = _categories.contains(widget.initialCategory)
      ? widget.initialCategory
      : 'Bug';
  final _messageController = TextEditingController();
  bool _loading = false;
  bool _sent = false;

  static const _categories = ['Bug', 'Suggestion', 'Question'];

  @override
  void dispose() {
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final msg = _messageController.text.trim();
    if (msg.isEmpty) return;
    setState(() => _loading = true);
    try {
      await FirebaseFirestore.instance.collection('contactMessages').add({
        'profile': 'pro',
        'name': widget.user.fullName.isNotEmpty
            ? widget.user.fullName
            : 'Utilisateur',
        'email': widget.user.email,
        'salon': '',
        'subject': '[$_category] (via app)',
        'message': msg,
        'isRead': false,
        'createdAt': FieldValue.serverTimestamp(),
        'userAgent': 'mon_salon_pro',
        'lang': Localizations.localeOf(context).languageCode,
      });
      if (mounted)
        setState(() {
          _sent = true;
          _loading = false;
        });
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)?.tr('common_error_retry') ??
                  'Une erreur est survenue. Réessayez.',
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    String catLabel(String cat) => cat == 'Bug'
        ? (l?.tr('profile_support_category_bug') ?? 'Bug')
        : cat == 'Suggestion'
        ? (l?.tr('profile_support_category_suggestion') ?? 'Suggestion')
        : (l?.tr('profile_support_category_question') ?? 'Question');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_sent) ...[
          const SizedBox(height: 8),
          Center(
            child: Container(
              width: 64,
              height: 64,
              decoration: const BoxDecoration(
                color: AppColors.greenSoft,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.check_rounded,
                color: AppColors.green,
                size: 30,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            l?.tr('profile_support_sent_title') ?? 'Rapport envoyé !',
            textAlign: TextAlign.center,
            style: AppText.title(21),
          ),
          const SizedBox(height: 6),
          Text(
            l?.tr('profile_support_sent_message') ??
                'Merci pour votre retour. Nous traiterons votre demande dans les meilleurs délais.',
            textAlign: TextAlign.center,
            style: AppText.muted(13.5),
          ),
          const SizedBox(height: 20),
          PrimaryButton(
            l?.tr('common_close') ?? 'Fermer',
            height: 52,
            onTap: () => Navigator.pop(context),
          ),
        ] else ...[
          Text(
            l?.tr('profile_support_subtitle') ??
                'Décrivez votre problème ou suggestion',
            style: AppText.muted(13.5),
          ),
          const SizedBox(height: 14),
          Segmented(
            items: [for (final c in _categories) catLabel(c)],
            selected: _categories.indexOf(_category),
            onSelect: (i) => setState(() => _category = _categories[i]),
          ),
          const SizedBox(height: 14),
          AppField(
            controller: _messageController,
            maxLines: 5,
            hint: _category == 'Bug'
                ? (l?.tr('profile_support_bug_hint') ??
                      'Décrivez le problème rencontré...')
                : _category == 'Suggestion'
                ? (l?.tr('profile_support_suggestion_hint') ??
                      'Décrivez votre suggestion...')
                : (l?.tr('profile_support_question_hint') ??
                      'Posez votre question...'),
            fill: AppColors.cream,
          ),
          const SizedBox(height: 18),
          _BusyPrimaryButton(
            l?.tr('profile_support_send') ?? 'Envoyer',
            loading: _loading,
            onTap: _submit,
          ),
        ],
      ],
    );
  }
}

// ── Change PIN sheet ──────────────────────────────────────────────────────────

class _ChangePinSheet extends StatefulWidget {
  const _ChangePinSheet({required this.user});
  final UserModel user;

  @override
  State<_ChangePinSheet> createState() => _ChangePinSheetState();
}

class _ChangePinSheetState extends State<_ChangePinSheet> {
  final _currentCtrl = TextEditingController();
  final _newCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _loading = false;
  bool _success = false;
  bool _removed = false;
  bool _showNew = false;
  String? _errorText;

  bool get _hasPinSet => widget.user.pinHash != null;

  @override
  void dispose() {
    _currentCtrl.dispose();
    _newCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final newPin = _newCtrl.text.trim();
    final confirmPin = _confirmCtrl.text.trim();

    final l = AppLocalizations.of(context);
    if (newPin.length != 6) {
      setState(
        () => _errorText =
            l?.tr('profile_pin_error_length') ??
            'Le PIN doit contenir exactement 6 chiffres',
      );
      return;
    }
    if (newPin != confirmPin) {
      setState(
        () => _errorText =
            l?.tr('profile_pin_error_mismatch') ??
            'Les PINs ne correspondent pas',
      );
      return;
    }

    // Si un PIN existe déjà, vérifier l'ancien PIN
    if (_hasPinSet) {
      final currentHash = _hashPin(_currentCtrl.text.trim());
      if (currentHash != widget.user.pinHash) {
        setState(
          () => _errorText =
              l?.tr('profile_pin_error_wrong') ?? 'PIN actuel incorrect',
        );
        return;
      }
    }
    setState(() => _errorText = null);

    setState(() => _loading = true);
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(widget.user.id)
          .update({'pinHash': _hashPin(newPin)});
      if (mounted)
        setState(() {
          _success = true;
          _loading = false;
        });
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)?.tr('common_error_retry') ??
                  'Une erreur est survenue. Réessayez.',
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _removePin() async {
    final l = AppLocalizations.of(context);
    // Verify current PIN before removing
    final currentHash = _hashPin(_currentCtrl.text.trim());
    if (currentHash != widget.user.pinHash) {
      setState(
        () => _errorText =
            l?.tr('profile_pin_error_wrong') ?? 'PIN actuel incorrect',
      );
      return;
    }
    setState(() => _errorText = null);

    setState(() => _loading = true);
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(widget.user.id)
          .update({'pinHash': FieldValue.delete()});
      if (mounted)
        setState(() {
          _removed = true;
          _loading = false;
        });
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)?.tr('common_error_retry') ??
                  'Une erreur est survenue. Réessayez.',
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l?.tr('profile_pin_description') ??
              'Ce PIN sera demandé lors de la sélection de votre profil.',
          style: AppText.muted(13.5),
        ),
        const SizedBox(height: 18),
        if (_success || _removed) ...[
          InfoBox(
            icon: Icons.check_circle_outline_rounded,
            bg: AppColors.greenLight,
            fg: AppColors.greenOk,
            text: _removed
                ? (l?.tr('profile_pin_success_remove') ??
                      'PIN supprimé avec succès !')
                : _hasPinSet
                ? (l?.tr('profile_pin_success_change') ??
                      'PIN modifié avec succès !')
                : (l?.tr('profile_pin_success_set') ??
                      'PIN défini avec succès !'),
          ),
          const SizedBox(height: 20),
          PrimaryButton(
            l?.tr('common_close') ?? 'Fermer',
            height: 52,
            onTap: () => Navigator.pop(context),
          ),
        ] else ...[
          // Ancien PIN (si déjà défini)
          if (_hasPinSet) ...[
            _PinInputField(
              controller: _currentCtrl,
              label: l?.tr('profile_pin_current') ?? 'PIN actuel',
              showPin: false,
            ),
            const SizedBox(height: 14),
          ],
          // Nouveau PIN
          _PinInputField(
            controller: _newCtrl,
            label: l?.tr('profile_pin_new') ?? 'Nouveau PIN (6 chiffres)',
            showPin: _showNew,
            suffixIcon: IconButton(
              icon: Icon(
                _showNew
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: 18,
                color: AppColors.textMuted,
              ),
              onPressed: () => setState(() => _showNew = !_showNew),
            ),
          ),
          const SizedBox(height: 14),
          // Confirmer PIN
          _PinInputField(
            controller: _confirmCtrl,
            label: l?.tr('profile_pin_confirm') ?? 'Confirmer le nouveau PIN',
            showPin: false,
          ),
          if (_errorText != null) ...[
            const SizedBox(height: 12),
            InfoBox(
              icon: Icons.error_outline,
              bg: AppColors.redBg,
              fg: AppColors.redFg,
              text: _errorText!,
            ),
          ],
          const SizedBox(height: 22),
          _BusyPrimaryButton(
            _hasPinSet
                ? (l?.tr('profile_change_pin') ?? 'Changer le PIN de profil')
                : (l?.tr('profile_set_pin') ?? 'Définir un PIN de profil'),
            loading: _loading,
            onTap: _save,
          ),
          // Remove PIN button (only when a PIN is already set)
          if (_hasPinSet) ...[
            const SizedBox(height: 10),
            DangerButton(
              l?.tr('profile_remove_pin') ?? 'Supprimer le PIN',
              height: 50,
              onTap: _loading ? null : _removePin,
            ),
          ],
        ],
      ],
    );
  }
}

class _PinInputField extends StatelessWidget {
  const _PinInputField({
    required this.controller,
    required this.label,
    required this.showPin,
    this.suffixIcon,
  });
  final TextEditingController controller;
  final String label;
  final bool showPin;
  final Widget? suffixIcon;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FieldLabel(label),
        TextField(
          controller: controller,
          obscureText: !showPin,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6),
          ],
          style: AppText.body(
            22,
            w: FontWeight.w700,
          ).copyWith(letterSpacing: 12),
          decoration: InputDecoration(
            suffixIcon: suffixIcon,
            fillColor: AppColors.cream,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 14,
            ),
          ),
        ),
      ],
    );
  }
}

// ── Edit profile sheet ────────────────────────────────────────────────────────

class _EditProfileSheet extends StatefulWidget {
  const _EditProfileSheet({required this.user, required this.onSaved});
  final UserModel user;
  final VoidCallback onSaved;

  @override
  State<_EditProfileSheet> createState() => _EditProfileSheetState();
}

class _EditProfileSheetState extends State<_EditProfileSheet> {
  late final TextEditingController _name;
  late final String _whatsappInitial;
  String? _whatsappE164;
  // Salon contact phone — distinct from WhatsApp. Mirrored to
  // salons/{ownerId}.phone on save and read by the public website to
  // power the "call" button. Owners only; for clients the field still
  // renders but the save just no-ops on the salon mirror.
  String _phoneInitial = '';
  String? _phoneE164;
  late final TextEditingController _city;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.user.fullName);
    _whatsappInitial = widget.user.whatsapp;
    _whatsappE164 = _whatsappInitial.isEmpty ? null : _whatsappInitial;
    _city = TextEditingController(text: widget.user.city);
    _loadSalonPhone();
  }

  Future<void> _loadSalonPhone() async {
    if (widget.user.userType != UserType.owner) return;
    try {
      final doc = await FirebaseFirestore.instance
          .collection('salons')
          .doc(widget.user.id)
          .get();
      if (!mounted) return;
      final p = (doc.data()?['phone'] as String?) ?? '';
      if (p.isNotEmpty) {
        setState(() {
          _phoneInitial = p;
          _phoneE164 = p;
        });
      }
    } catch (_) {
      // Non-fatal — owner can still type a fresh number.
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _city.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) return;
    setState(() => _loading = true);
    final newWa = _whatsappE164 ?? widget.user.whatsapp;
    final waChanged = newWa.isNotEmpty && newWa != _whatsappInitial;

    try {
      // If the WhatsApp changed, run the WA OTP claim flow. The CF
      // atomically verifies, releases from any other account, and writes
      // the new WA on the caller's user doc — no separate write needed.
      if (waChanged) {
        final result = await WhatsappOtpDialog.showForClaim(context, newWa);
        if (!mounted) return;
        if (result == null) {
          setState(() => _loading = false);
          return;
        }
      }

      await FirebaseFirestore.instance
          .collection('users')
          .doc(widget.user.id)
          .update({'fullName': _name.text.trim(), 'city': _city.text.trim()});

      // Mirror the salon contact phone to salons/{ownerId}.phone so the
      // public website can render the "call" button. Owners only — for
      // clients there's no salon doc to write to.
      if (widget.user.userType == UserType.owner) {
        final newPhone = (_phoneE164 ?? '').trim();
        if (newPhone != _phoneInitial) {
          try {
            await FirebaseFirestore.instance
                .collection('salons')
                .doc(widget.user.id)
                .update({'phone': newPhone});
          } catch (_) {
            // Non-fatal — the rest of the profile save succeeded.
          }
        }
      }

      widget.onSaved();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)?.tr('common_error_retry') ??
                  'Une erreur est survenue. Réessayez.',
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppField(
          controller: _name,
          label: l?.tr('profile_full_name') ?? 'Nom complet',
          required: true,
          fill: AppColors.cream,
        ),
        const SizedBox(height: 14),
        FieldLabel(l?.tr('profile_whatsapp') ?? 'WhatsApp'),
        CountryPhoneField(
          initialE164: _whatsappInitial,
          onChanged: (v) => _whatsappE164 = v,
        ),
        if (widget.user.userType == UserType.owner) ...[
          const SizedBox(height: 14),
          FieldLabel(l?.tr('profile_phone') ?? 'Téléphone (optionnel)'),
          CountryPhoneField(
            key: ValueKey(_phoneInitial),
            initialE164: _phoneInitial,
            onChanged: (v) => _phoneE164 = v,
          ),
        ],
        const SizedBox(height: 14),
        AppField(
          controller: _city,
          label: l?.tr('profile_city') ?? 'Ville',
          fill: AppColors.cream,
        ),
        const SizedBox(height: 22),
        _BusyPrimaryButton(
          l?.tr('common_save') ?? 'Enregistrer',
          loading: _loading,
          onTap: _save,
        ),
      ],
    );
  }
}

// ── Shared widgets ────────────────────────────────────────────────────────────

/// White card with an uppercase section label and an optional action.
class _Card extends StatelessWidget {
  const _Card({required this.title, required this.child, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 36,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.label(),
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class _CardAction extends StatelessWidget {
  const _CardAction({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onTap,
    style: TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      minimumSize: const Size(0, 36),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    child: Text(
      label,
      style: AppText.body(13, w: FontWeight.w700, c: AppColors.green),
    ),
  );
}
