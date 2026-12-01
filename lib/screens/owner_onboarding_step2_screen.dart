
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../services/media_store.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../services/auth_service.dart';
import '../services/plan_config.dart';
import '../services/onboarding_progress.dart';
import '../utils/media_compressor.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import '../services/app_localizations.dart';
import 'owner_onboarding_step1_screen.dart'
    show OnboardingStepScaffold, OnboardingPrimaryButton;
import 'owner_onboarding_step3_screen.dart';
import 'owner_onboarding_step5_screen.dart';

class OwnerOnboardingStep2Screen extends StatefulWidget {
  final Map<String, dynamic> salonData;
  const OwnerOnboardingStep2Screen({super.key, required this.salonData});

  @override
  State<OwnerOnboardingStep2Screen> createState() =>
      _OwnerOnboardingStep2ScreenState();
}

class _OwnerOnboardingStep2ScreenState
    extends State<OwnerOnboardingStep2Screen> {
  final _picker = ImagePicker();

  // Cover photo
  XFile? _coverPhotoFile;
  String? _coverPhotoUrl;
  bool _isUploadingCover = false;

  // Gallery: each item holds the local file, the remote URL and its upload state
  final List<Map<String, dynamic>> _galleryItems = [];
  // each map: {'file': XFile, 'url': String?, 'uploading': bool}

  bool get _hasCoverPhoto => _coverPhotoFile != null;
  bool get _isAnyUploading =>
      _isUploadingCover ||
      _galleryItems.any((g) => g['uploading'] == true);

  // Video uploads are gated on Business plan. During onboarding the salon
  // doc doesn't exist yet, so we read the in-progress salonData.
  bool get _isBusinessPlan =>
      widget.salonData['plan'] == PlanConfig.planBusiness;

  // ── Upload helper ────────────────────────────────────────────────────────────

  // R2 : salons/{uid}/{folder}/… (le salon n'existe pas encore, mais son id
  // sera l'uid du propriétaire).
  Future<String?> _uploadToStorage(XFile file, String uid, String folder) async {
    return MediaStore.uploadFile(file, kind: 'salon', salonId: uid, folder: folder);
  }

  // ── Cover photo ──────────────────────────────────────────────────────────────

  Future<void> _pickCoverPhoto() async {
    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;

    // Compress
    if (!mounted) return;
    final compressOverlay = MediaCompressor.showCompressionOverlay(context, isVideo: false);
    final result = await MediaCompressor.compressImage(picked);
    compressOverlay.remove();
    if (!mounted) return;
    if (result == null) {
      await MediaCompressor.showSizeErrorDialog(context, isVideo: false, afterCompression: false);
      return;
    }
    if (result.compressedSize > MediaCompressor.maxImageSizeBytes) {
      await MediaCompressor.showSizeErrorDialog(context, isVideo: false, afterCompression: true);
      return;
    }

    final file = result.file;
    setState(() {
      _coverPhotoFile = file;
      _coverPhotoUrl = null;
      _isUploadingCover = true;
    });

    try {
      final uid = AuthService().currentUserId;
      if (uid == null) {
        throw StateError('Not authenticated');
      }
      final url = await _uploadToStorage(file, uid, 'cover');
      if (mounted) {
        setState(() {
          _coverPhotoUrl = url;
          _isUploadingCover = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _coverPhotoFile = null;
          _isUploadingCover = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text((AppLocalizations.of(context)
                      ?.tr('onb_upload_cover_error') ??
                  'Erreur upload photo de couverture : {error}')
              .replaceAll('{error}', '$e')),
          backgroundColor: Colors.redAccent,
        ));
      }
    }
  }

  void _removeCoverPhoto() => setState(() {
        _coverPhotoFile = null;
        _coverPhotoUrl = null;
      });

  // ── Gallery ──────────────────────────────────────────────────────────────────

  Future<void> _pickGalleryPhoto() async {
    if (_galleryItems.length >= 10) return;

    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;

    // Compress
    if (!mounted) return;
    final compressOverlay = MediaCompressor.showCompressionOverlay(context, isVideo: false);
    final result = await MediaCompressor.compressImage(picked);
    compressOverlay.remove();
    if (!mounted) return;
    if (result == null) {
      await MediaCompressor.showSizeErrorDialog(context, isVideo: false, afterCompression: false);
      return;
    }
    if (result.compressedSize > MediaCompressor.maxImageSizeBytes) {
      await MediaCompressor.showSizeErrorDialog(context, isVideo: false, afterCompression: true);
      return;
    }

    final file = result.file;
    final index = _galleryItems.length;

    setState(() {
      _galleryItems.add({
        'file': file,
        'url': null,
        'uploading': true,
        'isVideo': false,
      });
    });

    try {
      final uid = AuthService().currentUserId;
      if (uid == null) {
        throw StateError('Not authenticated');
      }
      final url = await _uploadToStorage(file, uid, 'gallery');
      if (mounted) {
        setState(() {
          _galleryItems[index]['url'] = url;
          _galleryItems[index]['uploading'] = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _galleryItems.removeAt(index));
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text((AppLocalizations.of(context)
                      ?.tr('onb_upload_gallery_error') ??
                  'Erreur upload image galerie : {error}')
              .replaceAll('{error}', '$e')),
          backgroundColor: Colors.redAccent,
        ));
      }
    }
  }

  Future<void> _pickGalleryVideo() async {
    if (_galleryItems.length >= 10) return;

    final picked = await _picker.pickVideo(
      source: ImageSource.gallery,
      maxDuration: const Duration(seconds: 60),
    );
    if (picked == null) return;

    if (!mounted) return;
    final compressOverlay =
        MediaCompressor.showCompressionOverlay(context, isVideo: true);
    final result = await MediaCompressor.compressVideo(picked);
    compressOverlay.remove();
    if (!mounted) return;
    if (result == null) {
      await MediaCompressor.showSizeErrorDialog(context,
          isVideo: true, afterCompression: false);
      return;
    }
    if (result.compressedSize > MediaCompressor.maxVideoSizeBytes) {
      await MediaCompressor.showSizeErrorDialog(context,
          isVideo: true, afterCompression: true);
      return;
    }

    final file = result.file;
    final index = _galleryItems.length;

    setState(() {
      _galleryItems.add({
        'file': file,
        'url': null,
        'uploading': true,
        'isVideo': true,
      });
    });

    try {
      final uid = AuthService().currentUserId;
      if (uid == null) {
        throw StateError('Not authenticated');
      }
      final url = await _uploadToStorage(file, uid, 'gallery');
      if (mounted) {
        setState(() {
          _galleryItems[index]['url'] = url;
          _galleryItems[index]['uploading'] = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _galleryItems.removeAt(index));
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text((AppLocalizations.of(context)
                      ?.tr('onb_upload_video_error') ??
                  'Erreur upload vidéo galerie : {error}')
              .replaceAll('{error}', '$e')),
          backgroundColor: Colors.redAccent,
        ));
      }
    }
  }

  void _removeGalleryImage(int index) =>
      setState(() => _galleryItems.removeAt(index));

  // Video tile is unlocked only on the Business plan. Otherwise the locked
  // tile shows this upsell dialog.
  void _showVideoPremiumDialog() {
    final l = AppLocalizations.of(context);
    showDialog(
      context: context,
      builder: (dCtx) => AlertDialog(
        icon: Container(
          width: 56,
          height: 56,
          decoration: const BoxDecoration(
            color: AppColors.goldBg,
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.workspace_premium_rounded,
              color: AppColors.goldFg, size: 28),
        ),
        title: Text(
          l?.tr('video_premium_dialog_title') ?? 'Fonctionnalité Business',
          textAlign: TextAlign.center,
          style: AppText.title(21),
        ),
        content: Text(
          l?.tr('gallery_premium_required') ??
              'Les vidéos sont disponibles avec le plan Business',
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

  // ── Navigation ───────────────────────────────────────────────────────────────

  void _handleNext() {
    if (_isAnyUploading) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(AppLocalizations.of(context)?.tr('onb_wait_uploads') ??
            'Veuillez attendre la fin des uploads…'),
      ));
      return;
    }

    final updatedData = Map<String, dynamic>.from(widget.salonData);
    final galleryUrls = _galleryItems
        .where((g) => g['url'] != null)
        .map((g) => g['url'] as String)
        .toList();
    // Cover photo goes first in images array
    final allImages = <String>[
      if (_coverPhotoUrl != null) _coverPhotoUrl!,
      ...galleryUrls,
    ];
    updatedData['images'] = allImages;
    updatedData['logoUrl'] = _coverPhotoUrl;
    // « C'est mon salon » : horaires déjà validés dans la checklist → équipe.
    if (updatedData['claimedListingId'] != null) {
      OnboardingProgress.save(step: 5, stepName: 'team', data: updatedData);
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => OwnerOnboardingStep5Screen(salonData: updatedData),
        ),
      );
      return;
    }
    OnboardingProgress.save(step: 4, stepName: 'hours', data: updatedData);

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => OwnerOnboardingStep3Screen(salonData: updatedData),
      ),
    );
  }

  // ── Build ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final cols = isTablet(context) ? 5 : 4;
    final canAdd = _galleryItems.length < 10;

    return OnboardingStepScaffold(
      step: 3,
      stepLabel: l?.tr('onboarding_step2_step') ?? 'Étape 3 sur 6',
      title: l?.tr('onboarding_step2_subtitle') ?? 'Ajoutez vos photos de salon',
      subtitle: l?.tr('onb_step2_desc') ??
          'Choisissez une belle photo de couverture et des photos de votre espace. Ce sont les premières images que les clients verront.',
      children: [
        // ── Cover photo ──
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FieldLabel(
              l?.tr('onboarding_step2_cover') ?? 'Photo de couverture *',
              trailing: Pill(
                l?.tr('onboarding_step2_cover_format') ??
                    'Format 16:9 recommandé',
                height: 22,
              ),
            ),
            AspectRatio(aspectRatio: 16 / 9, child: _buildCover(l)),
          ],
        ),

        // ── Gallery ──
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FieldLabel(
              l?.tr('onboarding_step2_gallery') ?? 'Images de galerie',
              trailing: Text(
                '${_galleryItems.length} / 10',
                style: AppText.body(12.5,
                    w: FontWeight.w700, c: AppColors.textMuted),
              ),
            ),
            Text(
              l?.tr('onb_step2_gallery_hint') ??
                  'Intérieur, équipements, clients satisfaits…',
              style: AppText.muted(12.5),
            ),
            const SizedBox(height: 10),
            GridView.count(
              crossAxisCount: cols,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              children: [
                for (var i = 0; i < _galleryItems.length; i++)
                  _buildGalleryTile(i),
                if (canAdd) ...[
                  _addTile(
                    icon: Icons.add_rounded,
                    label: l?.tr('gallery_add_photo') ?? 'Photo',
                    onTap: _pickGalleryPhoto,
                  ),
                  // Video uploads are Business-only: locked tile opens the
                  // upsell dialog, unlocked tile opens the video picker.
                  _isBusinessPlan
                      ? _addTile(
                          icon: Icons.videocam_outlined,
                          label: l?.tr('gallery_add_video') ?? 'Vidéo',
                          onTap: _pickGalleryVideo,
                        )
                      : _lockedVideoTile(l),
                ],
              ],
            ),
          ],
        ),

        // ── Guidelines ──
        InfoBox(
          title: l?.tr('onb_step2_tips_title') ?? 'Conseils photos',
          bg: AppColors.greenSoft,
          fg: AppColors.greenOk,
          text: l?.tr('onb_step2_tips_text') ??
              '• Taille recommandée : 1920×1080px (min 800×600px)\n• Taille max : 5 Mo par image\n• Formats acceptés : JPG, PNG, WEBP',
        ),

        // ── Actions ──
        OnboardingPrimaryButton(
          l?.tr('onboarding_step2_continue') ?? 'Continuer',
          icon: Icons.arrow_forward_rounded,
          loading: _isAnyUploading,
          onTap: _handleNext,
        ),
        Center(
          child: LinkText(
            l?.tr('onboarding_back') ?? 'Retour',
            color: AppColors.textMuted,
            onTap: () => Navigator.maybePop(context),
          ),
        ),
      ],
    );
  }

  Widget _buildCover(AppLocalizations? l) {
    if (!_hasCoverPhoto) {
      return Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: _isUploadingCover ? null : _pickCoverPhoto,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFCFC8BB), width: 1.5),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const IconTile(Icons.add_photo_alternate_outlined,
                    bg: AppColors.greenSoft,
                    fg: AppColors.green,
                    size: 52,
                    radius: 26),
                const SizedBox(height: 12),
                Text(
                  l?.tr('onboarding_step2_cover_tap') ??
                      'Appuyer pour choisir une photo',
                  textAlign: TextAlign.center,
                  style: AppText.body(14, w: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  l?.tr('onboarding_step2_cover_formats') ??
                      'JPG, PNG ou WEBP (Max 5 Mo)',
                  style: AppText.muted(11.5),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image(image: MediaCompressor.imageProvider(_coverPhotoFile!), fit: BoxFit.cover),
          Container(color: Colors.black.withValues(alpha: 0.25)),
          if (_isUploadingCover)
            const Center(
              child: CircularProgressIndicator(
                  color: Colors.white, strokeWidth: 2),
            )
          else ...[
            PositionedDirectional(
              bottom: 12,
              start: 12,
              child: Pill(
                l?.tr('onboarding_step2_cover_label') ?? 'Couverture',
                icon: Icons.star_rounded,
                bg: Colors.white.withValues(alpha: 0.92),
                fg: AppColors.greenOk,
              ),
            ),
            PositionedDirectional(
              top: 10,
              end: 10,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RoundIconButton(
                    icon: Icons.edit_outlined,
                    size: 38,
                    onTap: _pickCoverPhoto,
                  ),
                  const SizedBox(width: 8),
                  RoundIconButton(
                    icon: Icons.delete_outline_rounded,
                    size: 38,
                    bg: AppColors.redBg,
                    fg: AppColors.redFg,
                    onTap: _removeCoverPhoto,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildGalleryTile(int index) {
    final item = _galleryItems[index];
    final file = item['file'] as XFile;
    final uploading = item['uploading'] as bool;
    final isVideo = item['isVideo'] == true;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (isVideo)
            Container(
              color: AppColors.greenDark,
              alignment: Alignment.center,
              child: const Icon(Icons.play_circle_fill_rounded,
                  color: Colors.white, size: 32),
            )
          else
            Image(image: MediaCompressor.imageProvider(file), fit: BoxFit.cover),
          if (uploading)
            Container(
              color: Colors.black.withValues(alpha: 0.45),
              child: const Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                      color: Colors.white, strokeWidth: 2),
                ),
              ),
            )
          else
            PositionedDirectional(
              top: 4,
              end: 4,
              child: GestureDetector(
                onTap: () => _removeGalleryImage(index),
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.92),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.close_rounded,
                      size: 13, color: AppColors.greenDeep),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _addTile({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFCFC8BB), width: 1.5),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: AppColors.green),
              Text(label,
                  style: AppText.body(10.5,
                      w: FontWeight.w700, c: AppColors.green)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _lockedVideoTile(AppLocalizations? l) {
    return Material(
      color: AppColors.beige,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: _showVideoPremiumDialog,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.lock_outline,
                size: 17, color: AppColors.textMuted),
            Text(l?.tr('gallery_add_video') ?? 'Vidéo',
                style: AppText.body(10.5,
                    w: FontWeight.w700, c: AppColors.textMuted)),
            const SizedBox(height: 2),
            const Pill('Business',
                bg: AppColors.greenDark, fg: AppColors.cream, height: 18),
          ],
        ),
      ),
    );
  }
}
