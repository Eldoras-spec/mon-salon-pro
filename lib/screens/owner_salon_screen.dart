import 'package:cloud_firestore/cloud_firestore.dart' show FieldValue, Timestamp;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../constants/map_tiles.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_map/flutter_map.dart'
    show FlutterMap, MapOptions, InteractionOptions, InteractiveFlag, TileLayer, MarkerLayer, Marker, RetinaMode;
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import '../services/media_store.dart';
import 'package:intl/intl.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/ui.dart';
import '../widgets/ds/responsive.dart';
import '../models/salon_model.dart';
import '../providers/owner_providers.dart';
import '../services/app_localizations.dart';
import '../services/database_service.dart';
import '../services/geocoder.dart';
import '../utils/media_compressor.dart';
import 'owner_onboarding_step1_screen.dart';
import '../utils/currency_helper.dart';
import '../utils/timezone_helper.dart';

// ── Shared day constants ─────────────────────────────────────────────────────

const _kDayKeys = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];
const _kDayTrKeys = [
  'day_monday', 'day_tuesday', 'day_wednesday', 'day_thursday',
  'day_friday', 'day_saturday', 'day_sunday',
];
const _kDayFallbacks = ['Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche'];

String _langOf(BuildContext context) =>
    AppLocalizations.of(context)?.locale.languageCode ?? 'fr';

/// "2026-11-18" → "mer. 18 nov. 2026" (pure calendar date, no TZ math).
String _prettyIsoDate(BuildContext context, String iso) {
  try {
    final d = DateTime.parse(iso);
    return DateFormat('EEE d MMM y', _langOf(context)).format(d);
  } catch (_) {
    return iso;
  }
}

// ── Screen ───────────────────────────────────────────────────────────────────

class OwnerSalonScreen extends ConsumerWidget {
  const OwnerSalonScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final salonAsync = ref.watch(ownerSalonProvider);

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: salonAsync.when(
        loading: () => const Center(
          child: CircularProgressIndicator(color: AppColors.green),
        ),
        error: (e, _) => Center(child: Text('${l?.tr('common_error_short') ?? 'Erreur'} : $e')),
        data: (salon) {
          if (salon == null) {
            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      EmptyState(
                        icon: Icons.storefront_outlined,
                        title: l?.tr('salon_not_configured') ?? 'Salon non configuré',
                        text: l?.tr('salon_configure_hint') ?? 'Complétez la configuration de votre salon.',
                        boxed: false,
                      ),
                      const SizedBox(height: 8),
                      PrimaryButton(
                        l?.tr('salon_configure_button') ?? 'Configurer mon salon',
                        icon: Icons.settings_outlined,
                        expand: false,
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const OwnerOnboardingStep1Screen(),
                            ),
                          ).then((_) => ref.invalidate(ownerSalonProvider));
                        },
                      ),
                    ],
                  ),
                ),
              ),
            );
          }
          return _SalonBody(salon: salon, ref: ref);
        },
      ),
    );
  }
}

// ── Body ─────────────────────────────────────────────────────────────────────

class _SalonBody extends StatefulWidget {
  const _SalonBody({required this.salon, required this.ref});
  final SalonModel salon;
  final WidgetRef ref;

  @override
  State<_SalonBody> createState() => _SalonBodyState();
}

class _SalonBodyState extends State<_SalonBody> {
  bool _coverOpen = true;

  SalonModel get salon => widget.salon;

  void _invalidate() {
    try {
      widget.ref.invalidate(ownerSalonProvider);
    } catch (_) {
      // Widget rebuilt during async save — the Firestore StreamProvider
      // will pick up the change on its own.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tablet = isTablet(context);
    final wide = isWideLayout(context);
    final grid = ResponsiveGrid(
                tabletColumns: 2,
                children: [
                  // ── Identité & contact ─────────────────────────────────────
                  _SectionCard(
                    title: l?.tr('salon_section_identity') ?? 'Identité & contact',
                    actionLabel: l?.tr('salon_edit') ?? 'Modifier',
                    onAction: () => _showEditInfoSheet(context, salon),
                    child: _InfoRows(salon: salon),
                  ),
                  // ── Adresse & carte ────────────────────────────────────────
                  _SectionCard(
                    title: l?.tr('salon_section_address') ?? 'Adresse & carte',
                    actionLabel: l?.tr('salon_edit') ?? 'Modifier',
                    onAction: () => _showEditInfoSheet(context, salon),
                    child: _AddressBlock(salon: salon),
                  ),
                  // ── Horaires & fermetures ──────────────────────────────────
                  _SectionCard(
                    title: l?.tr('salon_section_hours_closures') ?? 'Horaires & fermetures',
                    actionLabel: l?.tr('salon_edit') ?? 'Modifier',
                    onAction: () => _showEditHoursSheet(context, salon),
                    child: _HoursBlock(
                      salon: salon,
                      onManageClosures: () => _showEditHoursSheet(context, salon),
                    ),
                  ),
                  // ── Vérification WhatsApp des réservations (Business) ─────
                  if (salon.isBusiness) _BookingVerificationCard(salon: salon),
                  // ── Galerie ────────────────────────────────────────────────
                  _GallerySection(salon: salon),
                  // ── Avant / Après ──────────────────────────────────────────
                  _BeforeAfterSection(salonId: salon.id),
                  // Services & Packs are managed exclusively from the dedicated
                  // "Services & Packs" screen (OwnerServicesScreen) — the inline
                  // sections here were a non-synced duplicate, removed to avoid
                  // confusion.
                ],
              );

    if (wide) {
      // ── Web dashboard (Claude Design « Salon ») ──
      return SafeArea(
        bottom: false,
        child: DeskPage(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DeskHeader(l?.tr('salon_title') ?? 'Mon Salon'),
              const SizedBox(height: 12),
              _buildCover(context),
              const SizedBox(height: 16),
              _IdentityCard(salon: salon, wide: true),
              const SizedBox(height: 16),
              grid,
            ],
          ),
        ),
      );
    }

    return SafeArea(
      bottom: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(AppSpace.screen, tablet ? 24 : 16, AppSpace.screen, 32),
        child: MaxWidth(
          width: tablet ? 1100 : 760,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l?.tr('salon_title') ?? 'Mon Salon', style: AppText.title(28)),
              const SizedBox(height: 16),
              _buildCover(context),
              const SizedBox(height: 16),
              _IdentityCard(salon: salon),
              const SizedBox(height: 16),
              grid,
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCover(BuildContext context) {
    final l = AppLocalizations.of(context);
    final hasCover = salon.images.isNotEmpty;
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      alignment: Alignment.topCenter,
      child: SizedBox(
        height: _coverOpen
            ? (isWideLayout(context) ? 260 : (isTablet(context) ? 220 : 170))
            : 56,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: Stack(
            fit: StackFit.expand,
            children: [
              hasCover
                  ? Image.network(
                      salon.images.first,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => _coverPlaceholder(),
                    )
                  : _coverPlaceholder(),
              Positioned(
                right: 10,
                top: 10,
                child: Row(
                  children: [
                    _overlayBtn(
                      _coverOpen
                          ? (l?.tr('salon_cover_collapse') ?? 'Replier')
                          : (l?.tr('salon_cover_expand') ?? 'Déplier'),
                      _coverOpen ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                      () => setState(() => _coverOpen = !_coverOpen),
                    ),
                    const SizedBox(width: 6),
                    _overlayBtn(
                      hasCover
                          ? (l?.tr('salon_edit_cover') ?? 'Modifier')
                          : (l?.tr('salon_add_cover') ?? 'Ajouter une photo'),
                      Icons.photo_camera_outlined,
                      () => _pickCoverPhoto(context),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _overlayBtn(String label, IconData icon, VoidCallback onTap) => Material(
        color: Colors.white.withValues(alpha: .94),
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: AppColors.greenDeep),
                const SizedBox(width: 5),
                Text(label, style: AppText.body(12.5, w: FontWeight.w700)),
              ],
            ),
          ),
        ),
      );

  Widget _coverPlaceholder() => Container(
        color: AppColors.beigeDark,
        child: const Center(
          child: Icon(Icons.storefront_outlined, size: 40, color: AppColors.textDisabled),
        ),
      );

  Future<void> _pickCoverPhoto(BuildContext context) async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;

    // Compress image
    if (!context.mounted) return;
    final compressOverlay = MediaCompressor.showCompressionOverlay(context, isVideo: false);
    final result = await MediaCompressor.compressImage(picked);
    compressOverlay.remove();
    if (!context.mounted) return;
    if (result == null) {
      await MediaCompressor.showSizeErrorDialog(context, isVideo: false, afterCompression: false);
      return;
    }
    if (result.compressedSize > MediaCompressor.maxImageSizeBytes) {
      await MediaCompressor.showSizeErrorDialog(context, isVideo: false, afterCompression: true);
      return;
    }

    // Show loading
    if (context.mounted) {
      final l = AppLocalizations.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l?.tr('salon_uploading') ?? 'Upload en cours…')),
      );
    }

    try {
      final file = result.file;
      final url = await MediaStore.uploadFile(
        file,
        kind: 'salon',
        salonId: salon.id,
        folder: 'cover',
      );

      // The cover is images[0], and the gallery shows ALL images. Replace
      // slot 0 only when it is itself a previous cover upload (and delete
      // that file); otherwise insert in front — overwriting slot 0 used to
      // silently drop the first gallery photo and orphan its file.
      final updatedImages = List<String>.from(salon.images);
      // Ancienne couverture : Firebase (…%2Fcover_…) ou R2 (…/cover/…).
      if (updatedImages.isNotEmpty &&
          (updatedImages[0].contains('%2Fcover_') || updatedImages[0].contains('/cover/'))) {
        final old = updatedImages[0];
        updatedImages[0] = url;
        MediaStore.delete([old]);
      } else {
        updatedImages.insert(0, url);
      }
      await DatabaseService().updateSalonImages(salon.id, updatedImages);
      _invalidate();

      if (context.mounted) {
        final l = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l?.tr('salon_cover_updated') ?? 'Photo de couverture mise à jour !')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        final l = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${l?.tr('common_error_short') ?? 'Erreur'} : $e')),
        );
      }
    }
  }

  // ── Edit info ─────────────────────────────────────────────────────────────

  void _showEditInfoSheet(BuildContext context, SalonModel salon) {
    final l = AppLocalizations.of(context);
    showAdaptiveSheet(
      context,
      title: l?.tr('salon_edit_info_title') ?? 'Modifier les informations',
      heightFactor: .9,
      builder: (_) => _EditInfoSheet(salon: salon, onSaved: _invalidate),
    );
  }

  // ── Edit hours ────────────────────────────────────────────────────────────

  void _showEditHoursSheet(BuildContext context, SalonModel salon) {
    final l = AppLocalizations.of(context);
    showAdaptiveSheet(
      context,
      title: l?.tr('salon_edit_hours_title') ?? "Horaires d'ouverture",
      builder: (_) => _EditHoursSheet(salon: salon, onSaved: _invalidate),
    );
  }
}

// ── Identity card (logo + name + stats) ─────────────────────────────────────

class _IdentityCard extends StatelessWidget {
  const _IdentityCard({required this.salon, this.wide = false});
  final SalonModel salon;

  /// Web dashboard: one line (logo · name/city · pills on the end side).
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final fallback = Avatar(
      salon.name,
      size: 60,
      tone: (AppColors.greenDark, AppColors.cream),
      serif: true,
    );
    final subtitle = [salon.city, salon.category].where((s) => s.trim().isNotEmpty).join(' · ');
    final logo = salon.logoUrl != null
        ? ClipOval(
            child: Image.network(
              salon.logoUrl!,
              width: 60,
              height: 60,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
            ),
          )
        : fallback;
    final ratingPill = Pill(
      (l?.tr('salon_rating_pill') ?? '{rating} · {count} avis')
          .replaceAll('{rating}', salon.rating.toStringAsFixed(1))
          .replaceAll('{count}', '${salon.reviewCount}'),
      icon: Icons.star_rounded,
      bg: AppColors.goldBg,
      fg: const Color(0xFF6B4E12),
      height: wide ? 30 : 24,
    );
    final servicesPill = Pill(
      (l?.tr('salon_packs_services_count') ?? '{count} services')
          .replaceAll('{count}', '${salon.services.length}'),
      icon: Icons.content_cut_rounded,
      height: wide ? 30 : 24,
    );
    if (wide) {
      return AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        child: Row(
          children: [
            logo,
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(salon.name, style: AppText.title(22), maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(subtitle, style: AppText.muted(13.5)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            ratingPill,
            const SizedBox(width: 8),
            servicesPill,
          ],
        ),
      );
    }
    return AppCard(
      child: Row(
        children: [
          logo,
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(salon.name, style: AppText.title(21), maxLines: 2, overflow: TextOverflow.ellipsis),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(subtitle, style: AppText.muted(12.5)),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [ratingPill, servicesPill],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Section card wrapper ─────────────────────────────────────────────────────

/// Business : vérification WhatsApp (code à 6 chiffres) des réservations faites
/// sur le site par un numéro inconnu. Désactivée par défaut ; le salon l'active.
/// Contrôlée côté serveur par `requestWhatsappOtp` (salons/{id}.bookingWaVerification).
class _BookingVerificationCard extends StatefulWidget {
  const _BookingVerificationCard({required this.salon});
  final SalonModel salon;

  @override
  State<_BookingVerificationCard> createState() => _BookingVerificationCardState();
}

class _BookingVerificationCardState extends State<_BookingVerificationCard> {
  late bool _on = widget.salon.bookingWaVerification;
  bool _saving = false;

  @override
  void didUpdateWidget(covariant _BookingVerificationCard old) {
    super.didUpdateWidget(old);
    if (!_saving && old.salon.bookingWaVerification != widget.salon.bookingWaVerification) {
      _on = widget.salon.bookingWaVerification;
    }
  }

  Future<void> _toggle(bool v) async {
    setState(() { _on = v; _saving = true; });
    try {
      await DatabaseService().updateSalonField(widget.salon.id, 'bookingWaVerification', v);
    } catch (e) {
      if (!mounted) return;
      setState(() => _on = !v);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${AppLocalizations.of(context)?.tr('common_error_short') ?? 'Erreur'} : $e'), backgroundColor: AppColors.redFg),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return _SectionCard(
      title: l?.tr('salon_section_booking_verif') ?? 'Réservations en ligne',
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l?.tr('booking_verif_title') ?? 'Vérification WhatsApp des réservations inconnues',
                    style: AppText.body(14, w: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(
                  l?.tr('booking_verif_desc') ??
                      'Quand un numéro inconnu réserve sur votre page, il reçoit un code WhatsApp à saisir pour confirmer. Les numéros déjà vérifiés ces 90 derniers jours ne reçoivent pas de code.',
                  style: AppText.muted(13),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Switch(
            value: _on,
            activeThumbColor: AppColors.green,
            onChanged: _saving ? null : _toggle,
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.child,
    this.actionLabel,
    this.onAction,
    this.trailing,
    this.count,
  });
  final String title;
  final Widget child;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Widget? trailing;
  final int? count;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(
            title,
            count: count,
            trailing: trailing ??
                (actionLabel != null && onAction != null ? LinkText(actionLabel!, onTap: onAction) : null),
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

/// Key/value row with optional value colour (KvRow lookalike).
class _Kv extends StatelessWidget {
  const _Kv(this.label, this.value, {this.valueColor, this.leading});
  final String label;
  final String value;
  final Color? valueColor;
  final Widget? leading;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 42),
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 10)],
            Text(label, style: AppText.body(13.5, w: FontWeight.w600, c: AppColors.textMuted)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.right,
                style: AppText.body(14, w: FontWeight.w700, c: valueColor ?? AppColors.greenDeep),
              ),
            ),
          ],
        ),
      );
}

/// Small boxed empty-state used inside section cards.
class _EmptyBox extends StatelessWidget {
  const _EmptyBox({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
        decoration: BoxDecoration(color: AppColors.beige, borderRadius: BorderRadius.circular(16)),
        child: Column(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: const BoxDecoration(color: AppColors.greenSoft, shape: BoxShape.circle),
              child: Icon(icon, size: 22, color: AppColors.green),
            ),
            const SizedBox(height: 8),
            Text(text, textAlign: TextAlign.center, style: AppText.muted(13)),
          ],
        ),
      );
}

// ── Info rows ────────────────────────────────────────────────────────────────

class _InfoRows extends StatelessWidget {
  const _InfoRows({required this.salon});
  final SalonModel salon;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Kv(l?.tr('salon_info_name') ?? 'Nom', salon.name),
        _Kv(l?.tr('salon_info_city') ?? 'Ville', salon.city),
        _Kv(
          l?.tr('salon_info_currency') ?? 'Devise',
          CurrencyHelper.allCurrencies
              .firstWhere((c) => c.code == salon.currency,
                  orElse: () => const CurrencyOption('MAD', 'MAD — Dirham marocain'))
              .label,
        ),
        if (salon.phone.isNotEmpty) _Kv(l?.tr('salon_info_phone') ?? 'Téléphone', salon.phone),
        const SizedBox(height: 6),
        Text(l?.tr('salon_info_description') ?? 'Description',
            style: AppText.body(13.5, w: FontWeight.w600, c: AppColors.textMuted)),
        const SizedBox(height: 4),
        Text(
          salon.description.isNotEmpty ? salon.description : '—',
          style: AppText.body(14, h: 1.45),
        ),
      ],
    );
  }
}

// ── Address block ────────────────────────────────────────────────────────────

class _AddressBlock extends StatelessWidget {
  const _AddressBlock({required this.salon});
  final SalonModel salon;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SalonMiniMap(lat: salon.latitude, lng: salon.longitude, height: 140),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(Icons.location_on_outlined, size: 17, color: AppColors.green),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                salon.address.isNotEmpty ? salon.address : '—',
                style: AppText.body(14, w: FontWeight.w600, h: 1.45),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Read-only map preview (same tiles as the set-location screen). Shows a
/// neutral placeholder while the salon has no coordinates yet.
class _SalonMiniMap extends StatelessWidget {
  const _SalonMiniMap({required this.lat, required this.lng, this.height = 130});
  final double? lat;
  final double? lng;
  final double height;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final has = lat != null && lng != null;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        height: height,
        child: has
            ? IgnorePointer(
                child: FlutterMap(
                  key: ValueKey('$lat,$lng'),
                  options: MapOptions(
                    initialCenter: LatLng(lat!, lng!),
                    initialZoom: 15,
                    interactionOptions: const InteractionOptions(flags: InteractiveFlag.none),
                  ),
                  children: [
                    TileLayer(
                      urlTemplate: MapTiles.urlTemplate,
                      retinaMode: RetinaMode.isHighDensity(context),
                      userAgentPackageName: 'com.blagence.monsalon',
                    ),
                    const MapAttribution(),
                    MarkerLayer(markers: [
                      Marker(
                        point: LatLng(lat!, lng!),
                        width: 32,
                        height: 32,
                        child: const Icon(Icons.location_on, color: Color(0xFFC4553F), size: 32),
                      ),
                    ]),
                  ],
                ),
              )
            : Container(
                color: AppColors.beige,
                child: Stack(
                  children: [
                    Positioned.fill(child: CustomPaint(painter: _GridPainter())),
                    Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.location_off_outlined, color: AppColors.textMuted, size: 26),
                          const SizedBox(height: 6),
                          Text(l?.tr('salon_map_no_position') ?? 'Position non définie',
                              style: AppText.body(12.5, w: FontWeight.w600, c: AppColors.textMuted)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final p = Paint()..color = AppColors.beigeDark;
    for (double x = 0; x < s.width; x += 22) {
      c.drawLine(Offset(x, 0), Offset(x, s.height), p);
    }
    for (double y = 0; y < s.height; y += 22) {
      c.drawLine(Offset(0, y), Offset(s.width, y), p);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// ── Hours block ──────────────────────────────────────────────────────────────

class _HoursBlock extends StatelessWidget {
  const _HoursBlock({required this.salon, required this.onManageClosures});
  final SalonModel salon;
  final VoidCallback onManageClosures;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    // Upcoming closures only (salon TZ) — same filter as the edit sheet.
    final tzNow = TimezoneHelper.salonNow(salon.timezone);
    final todayIso = '${tzNow.year}-${tzNow.month.toString().padLeft(2, '0')}'
        '-${tzNow.day.toString().padLeft(2, '0')}';
    final upcoming = salon.closedDates.where((d) => d.compareTo(todayIso) >= 0).toList()..sort();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...List.generate(_kDayKeys.length, (i) {
          final dayLabel = l?.tr(_kDayTrKeys[i]) ?? _kDayFallbacks[i];
          final data = salon.workingHours[_kDayKeys[i]] as Map<String, dynamic>?;
          final isOpen = data?['isOpen'] == true;
          final hours = isOpen
              ? '${data!['open']} – ${data['close']}'
              : (l?.tr('salon_hours_closed') ?? 'Fermé');
          return _Kv(
            dayLabel,
            hours,
            valueColor: isOpen ? null : AppColors.textDisabled,
            leading: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isOpen ? AppColors.greenBar : AppColors.secondary300,
              ),
            ),
          );
        }),
        const Divider(color: AppColors.divider, height: 16),
        Row(
          children: [
            const Icon(Icons.public, size: 15, color: AppColors.textMuted),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                (l?.tr('salon_timezone_line') ?? 'Fuseau : {tz}')
                    .replaceAll('{tz}', TimezoneHelper.labelFor(salon.timezone)),
                style: AppText.body(13, w: FontWeight.w600, c: AppColors.textMuted),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(l?.tr('salon_closed_days_title') ?? 'Jours de fermeture',
            style: AppText.body(13.5, w: FontWeight.w700)),
        if (upcoming.isEmpty) ...[
          const SizedBox(height: 6),
          Text(l?.tr('salon_closed_days_none') ?? 'Aucune fermeture exceptionnelle prévue.',
              style: AppText.muted(12.5)),
        ] else
          for (final iso in upcoming)
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(color: AppColors.redBg, borderRadius: BorderRadius.circular(14)),
              child: Row(
                children: [
                  const Icon(Icons.event_busy_outlined, size: 16, color: AppColors.redFg),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _prettyIsoDate(context, iso),
                      style: AppText.body(13.5, w: FontWeight.w700, c: const Color(0xFF7A2F22)),
                    ),
                  ),
                ],
              ),
            ),
        const SizedBox(height: 12),
        OutlineButton(
          l?.tr('salon_closed_days_add') ?? 'Ajouter un jour',
          icon: Icons.add_rounded,
          height: 44,
          onTap: onManageClosures,
        ),
      ],
    );
  }
}

// ── Edit info sheet ───────────────────────────────────────────────────────────

class _EditInfoSheet extends StatefulWidget {
  const _EditInfoSheet({required this.salon, required this.onSaved});
  final SalonModel salon;
  final VoidCallback onSaved;

  @override
  State<_EditInfoSheet> createState() => _EditInfoSheetState();
}

class _EditInfoSheetState extends State<_EditInfoSheet> {
  late final TextEditingController _name;
  late final TextEditingController _description;
  late final TextEditingController _country;
  late final TextEditingController _street;
  late final TextEditingController _city;
  late final TextEditingController _postalCode;

  bool _loading = false;
  bool _isGettingLocation = false;
  double? _latitude;
  double? _longitude;
  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.salon.name);
    _description = TextEditingController(text: widget.salon.description);

    _latitude = widget.salon.latitude;
    _longitude = widget.salon.longitude;

    // Parse existing address into structured fields
    final parts = widget.salon.address.split(',').map((s) => s.trim()).toList();
    // Address format: "street, postalCode, city, country" or partial
    if (parts.length >= 4) {
      _street = TextEditingController(text: parts[0]);
      _postalCode = TextEditingController(text: parts[1]);
      _city = TextEditingController(text: parts[2]);
      _country = TextEditingController(text: parts[3]);
    } else if (parts.length == 3) {
      _street = TextEditingController(text: parts[0]);
      _postalCode = TextEditingController();
      _city = TextEditingController(text: parts[1]);
      _country = TextEditingController(text: parts[2]);
    } else if (parts.length == 2) {
      _street = TextEditingController(text: parts[0]);
      _postalCode = TextEditingController();
      _city = TextEditingController(text: parts[1]);
      _country = TextEditingController(text: 'Maroc');
    } else {
      _street = TextEditingController(text: widget.salon.address);
      _postalCode = TextEditingController();
      _city = TextEditingController(text: widget.salon.city);
      _country = TextEditingController(text: 'Maroc');
    }

    // Always sync city from salon model if available
    if (widget.salon.city.isNotEmpty) {
      _city.text = widget.salon.city;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _country.dispose();
    _street.dispose();
    _city.dispose();
    _postalCode.dispose();
    super.dispose();
  }

  Future<void> _getCurrentLocation() async {
    setState(() => _isGettingLocation = true);
    try {
      final l = AppLocalizations.of(context);
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) throw l?.tr('salon_edit_info_location_disabled') ?? 'Le service de localisation est désactivé.';

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          throw l?.tr('salon_edit_info_location_denied') ?? 'Permission de localisation refusée.';
        }
      }
      if (permission == LocationPermission.deniedForever) {
        throw l?.tr('salon_edit_info_location_denied_forever') ?? 'Permission de localisation définitivement refusée. Activez-la dans les paramètres.';
      }

      final position = await Geolocator.getCurrentPosition();
      final p = await Geocoder.reverse(
        position.latitude,
        position.longitude,
      );

      if (p != null) {
        setState(() {
          _latitude = position.latitude;
          _longitude = position.longitude;
          _street.text = (p.street ?? '').trim();
          _city.text = p.city ?? '';
          _postalCode.text = p.postalCode ?? '';
          _country.text =
              (p.country ?? '').isNotEmpty ? p.country! : 'Maroc';
          _isGettingLocation = false;
        });
      } else {
        setState(() {
          _latitude = position.latitude;
          _longitude = position.longitude;
          _isGettingLocation = false;
        });
      }
    } catch (e) {
      setState(() => _isGettingLocation = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${AppLocalizations.of(context)?.tr('common_error_short') ?? 'Erreur'} : ${e.toString()}'),
            backgroundColor: AppColors.redFg,
          ),
        );
      }
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final city = _city.text.trim();

    if (name.isEmpty || city.isEmpty) {
      final l = AppLocalizations.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l?.tr('salon_edit_info_required') ?? 'Veuillez remplir les champs obligatoires (nom et ville)'),
        ),
      );
      return;
    }

    setState(() => _loading = true);
    try {
      // Build full address string
      final addressParts = [
        if (_street.text.trim().isNotEmpty) _street.text.trim(),
        if (_postalCode.text.trim().isNotEmpty) _postalCode.text.trim(),
        city,
        if (_country.text.trim().isNotEmpty) _country.text.trim(),
      ];
      final fullAddress = addressParts.join(', ');

      // Forward geocoding when GPS wasn't used, or when the typed address
      // changed without a fresh GPS fix (otherwise the map pin stays on the
      // old address forever).
      double? lat = _latitude;
      double? lng = _longitude;
      final gpsMoved = _latitude != widget.salon.latitude ||
          _longitude != widget.salon.longitude;
      final addressChanged = fullAddress != widget.salon.address;
      if (addressChanged && !gpsMoved) {
        lat = null;
        lng = null;
      }
      if (lat == null || lng == null) {
        try {
          final found = await Geocoder.forward(fullAddress);
          if (found != null) {
            lat = found.latitude;
            lng = found.longitude;
          }
        } catch (_) {}
        // Geocoder miss on a salon that already had a pin: keep the old pin
        // rather than blocking the save.
        lat ??= _latitude;
        lng ??= _longitude;
        if (lat == null || lng == null) {
          if (!mounted) return;
          final l = AppLocalizations.of(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                l?.tr('salon_edit_info_geocode_error') ?? 'Impossible de localiser cette adresse. Veuillez utiliser le bouton GPS.',
              ),
              backgroundColor: AppColors.redFg,
              duration: const Duration(seconds: 4),
            ),
          );
          setState(() => _loading = false);
          return;
        }
      }

      final updated = widget.salon.copyWith(
        name: name,
        city: city,
        country: _country.text.trim().isNotEmpty ? _country.text.trim() : widget.salon.country,
        address: fullAddress,
        description: _description.text.trim(),
        latitude: lat,
        longitude: lng,
      );
      await DatabaseService().saveSalon(updated);
      widget.onSaved();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${AppLocalizations.of(context)?.tr('common_error_short') ?? 'Erreur'} : $e'), backgroundColor: AppColors.redFg),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final captured = _latitude != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Salon name
        AppField(controller: _name, label: l?.tr('salon_edit_info_name') ?? 'Nom du salon', fill: AppColors.cream),
        const SizedBox(height: 18),

        // Address header
        Text(
          l?.tr('salon_edit_info_address_title') ?? 'Adresse',
          style: AppText.body(15, w: FontWeight.w700),
        ),
        const SizedBox(height: 10),

        // GPS button
        SoftButton(
          _isGettingLocation
              ? (l?.tr('salon_edit_info_gps_loading') ?? 'Localisation...')
              : (captured
                  ? (l?.tr('salon_edit_info_gps_captured') ?? 'Position capturée')
                  : (l?.tr('salon_edit_info_gps_use') ?? 'Utiliser ma position')),
          icon: captured ? Icons.check_circle : Icons.my_location,
          bg: AppColors.greenSoft,
          fg: AppColors.greenOk,
          height: 46,
          onTap: _isGettingLocation ? null : _getCurrentLocation,
        ),
        const SizedBox(height: 14),

        // Country
        AppField(controller: _country, label: l?.tr('salon_edit_info_country') ?? 'Pays', fill: AppColors.cream),
        const SizedBox(height: 14),

        // Street
        AppField(controller: _street, label: l?.tr('salon_edit_info_street') ?? 'Adresse (rue et numéro)', fill: AppColors.cream),
        const SizedBox(height: 14),

        // City + Postal code side by side
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 3,
              child: AppField(controller: _city, label: l?.tr('salon_edit_info_city') ?? 'Ville *', fill: AppColors.cream),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: AppField(
                controller: _postalCode,
                label: l?.tr('salon_edit_info_postal') ?? 'Code postal',
                keyboard: TextInputType.number,
                fill: AppColors.cream,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // Map preview of the current pin
        _SalonMiniMap(lat: _latitude, lng: _longitude, height: 110),
        const SizedBox(height: 18),

        // Description
        AppField(
          controller: _description,
          label: l?.tr('salon_edit_info_description') ?? 'Description',
          maxLines: 3,
          fill: AppColors.cream,
        ),
        const SizedBox(height: 22),

        // Save button
        _SaveButton(
          label: l?.tr('common_save') ?? 'Enregistrer',
          loading: _loading,
          onTap: _save,
        ),
      ],
    );
  }
}

class _SaveButton extends StatelessWidget {
  const _SaveButton({required this.label, required this.loading, required this.onTap});
  final String label;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (!loading) return PrimaryButton(label, onTap: onTap);
    return Container(
      height: 54,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.green.withValues(alpha: .7),
        borderRadius: BorderRadius.circular(27),
      ),
      child: const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
      ),
    );
  }
}

// ── Edit hours sheet ─────────────────────────────────────────────────────────

class _EditHoursSheet extends StatefulWidget {
  const _EditHoursSheet({required this.salon, required this.onSaved});
  final SalonModel salon;
  final VoidCallback onSaved;

  @override
  State<_EditHoursSheet> createState() => _EditHoursSheetState();
}

class _EditHoursSheetState extends State<_EditHoursSheet> {
  late Map<String, Map<String, dynamic>> _hours;
  late String _timezone;
  late Set<String> _closedDates; // ISO "YYYY-MM-DD" salon-wide closures
  String? _closedDateError; // inline error (e.g. day has booked appointments)
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _hours = {};
    for (final key in _kDayKeys) {
      final data = widget.salon.workingHours[key] as Map<String, dynamic>?;
      _hours[key] = {
        'isOpen': data?['isOpen'] ?? false,
        'open': data?['open'] ?? '09:00',
        'close': data?['close'] ?? '18:00',
      };
    }
    // Pre-fill with the salon's stored timezone. The dropdown uses
    // optionsIncluding(), so an IANA outside the curated list is kept as-is
    // instead of being silently reset to Casablanca on save.
    _timezone = widget.salon.timezone;
    // Drop past closures (salon TZ) — once a day passes it's auto-removed here
    // (and persisted on the next save).
    final tzNow = TimezoneHelper.salonNow(_timezone);
    final todayIso = '${tzNow.year}-${tzNow.month.toString().padLeft(2, '0')}'
        '-${tzNow.day.toString().padLeft(2, '0')}';
    _closedDates = Set<String>.from(
        widget.salon.closedDates.where((d) => d.compareTo(todayIso) >= 0));
  }

  Future<void> _addClosedDate() async {
    final now = TimezoneHelper.salonNow(_timezone);
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: today,
      firstDate: today,
      lastDate: DateTime(today.year + 2, 12, 31),
    );
    if (picked == null || !mounted) return;
    final iso =
        '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    if (_closedDates.contains(iso)) return;
    // Refuse to mark a day closed when it already has booked appointments —
    // the owner must cancel/move them first.
    final appts = await DatabaseService()
        .getSalonAppointmentsForDate(widget.salon.id, picked);
    if (!mounted) return;
    if (appts.isNotEmpty) {
      final l = AppLocalizations.of(context);
      setState(() {
        _closedDateError = (l?.tr('salon_closed_days_has_appts') ??
                'Des rendez-vous sont déjà programmés le {date}. Annulez-les avant de fermer ce jour.')
            .replaceAll('{date}', _formatClosedDate(iso));
      });
      return;
    }
    setState(() {
      _closedDateError = null;
      _closedDates.add(iso);
    });
  }

  String _formatClosedDate(String iso) {
    final parts = iso.split('-');
    if (parts.length != 3) return iso;
    return '${parts[2]}/${parts[1]}/${parts[0]}';
  }

  Future<void> _pickTime(String day, String field) async {
    final parts = (_hours[day]![field] as String).split(':');
    final initial = TimeOfDay(
        hour: int.parse(parts[0]), minute: int.parse(parts[1]));
    final picked = await showTimePicker(context: context, initialTime: initial);
    if (picked != null) {
      setState(() {
        _hours[day]![field] =
            '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
      });
    }
  }

  Future<void> _save() async {
    setState(() => _loading = true);
    try {
      final updated = widget.salon.copyWith(
        workingHours: Map<String, dynamic>.from(_hours),
        timezone: _timezone,
        closedDates: _closedDates.toList(),
      );
      await DatabaseService().saveSalon(updated);
      widget.onSaved();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${AppLocalizations.of(context)?.tr('common_error_short') ?? 'Erreur'} : $e'), backgroundColor: AppColors.redFg),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _buildClosedDatesSection(AppLocalizations? l) {
    final sorted = _closedDates.toList()..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l?.tr('salon_closed_days_title') ?? 'Jours de fermeture',
          style: AppText.body(15, w: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          l?.tr('salon_closed_days_hint') ??
              'Jours fériés ou fermetures exceptionnelles. Le salon sera fermé ces jours-là, en plus des horaires hebdomadaires.',
          style: AppText.muted(12.5),
        ),
        if (sorted.isNotEmpty) ...[
          const SizedBox(height: 4),
          for (final iso in sorted)
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.only(left: 12, top: 4, bottom: 4),
              decoration: BoxDecoration(color: AppColors.redBg, borderRadius: BorderRadius.circular(14)),
              child: Row(
                children: [
                  const Icon(Icons.event_busy_outlined, size: 16, color: AppColors.redFg),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _prettyIsoDate(context, iso),
                      style: AppText.body(13.5, w: FontWeight.w700, c: const Color(0xFF7A2F22)),
                    ),
                  ),
                  IconButton(
                    onPressed: () => setState(() => _closedDates.remove(iso)),
                    icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.redFg),
                    tooltip: l?.tr('common_delete') ?? 'Supprimer',
                  ),
                ],
              ),
            ),
        ],
        if (_closedDateError != null) ...[
          const SizedBox(height: 10),
          InfoBox(
            text: _closedDateError!,
            icon: Icons.error_outline,
            bg: AppColors.redBg,
            fg: AppColors.redFg,
          ),
        ],
        const SizedBox(height: 10),
        OutlineButton(
          l?.tr('salon_closed_days_add') ?? 'Ajouter un jour',
          icon: Icons.add_rounded,
          height: 44,
          onTap: _addClosedDate,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── Weekly hours ──
        AppCard(
          color: AppColors.cream,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Column(
            children: List.generate(_kDayKeys.length, (i) {
              final dayKey = _kDayKeys[i];
              final dayLabel = l?.tr(_kDayTrKeys[i]) ?? _kDayFallbacks[i];
              final data = _hours[dayKey]!;
              final isOpen = data['isOpen'] as bool;
              return Column(
                children: [
                  if (i > 0) const Divider(height: 1, color: AppColors.border),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 52),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(dayLabel, style: AppText.body(14.5, w: FontWeight.w700)),
                        ),
                        if (!isOpen)
                          Padding(
                            padding: const EdgeInsets.only(right: 10),
                            child: Text(l?.tr('salon_hours_closed') ?? 'Fermé', style: AppText.muted(13)),
                          ),
                        AppToggle(
                          value: isOpen,
                          onChanged: (v) => setState(() => _hours[dayKey]!['isOpen'] = v),
                        ),
                      ],
                    ),
                  ),
                  if (isOpen)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: _TimeButton(
                              label: l?.tr('salon_edit_hours_opening') ?? 'Ouverture',
                              time: data['open'] as String,
                              onTap: () => _pickTime(dayKey, 'open'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _TimeButton(
                              label: l?.tr('salon_edit_hours_closing') ?? 'Fermeture',
                              time: data['close'] as String,
                              onTap: () => _pickTime(dayKey, 'close'),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            }),
          ),
        ),
        const SizedBox(height: 20),

        // Timezone picker — drives how working hours are interpreted
        // by Zayna's availability and the reminders. Same field is
        // captured at onboarding step1; this is the in-app override.
        Text(
          l?.tr('salon_edit_hours_timezone') ?? 'Fuseau horaire',
          style: AppText.body(15, w: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          l?.tr('salon_edit_hours_timezone_hint') ??
              'Vos horaires ci-dessous sont enregistrés dans ce fuseau.',
          style: AppText.muted(12.5),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: _timezone,
          isExpanded: true,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.public, size: 18, color: AppColors.green),
            fillColor: AppColors.cream,
            contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          ),
          style: AppText.body(14, w: FontWeight.w600),
          dropdownColor: Colors.white,
          borderRadius: BorderRadius.circular(16),
          items: TimezoneHelper.optionsIncluding(_timezone)
              .map((t) => DropdownMenuItem<String>(
                    value: t.iana,
                    child: Text(
                      t.label,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.body(13.5, w: FontWeight.w600),
                    ),
                  ))
              .toList(),
          onChanged: (val) {
            if (val != null) setState(() => _timezone = val);
          },
        ),
        const SizedBox(height: 20),
        const Divider(height: 1, color: AppColors.divider),
        const SizedBox(height: 16),

        // ── Closure days (holidays / exceptional) ──
        _buildClosedDatesSection(l),
        const SizedBox(height: 22),

        _SaveButton(
          label: l?.tr('common_save') ?? 'Enregistrer',
          loading: _loading,
          onTap: _save,
        ),
      ],
    );
  }
}

class _TimeButton extends StatelessWidget {
  const _TimeButton(
      {required this.label, required this.time, required this.onTap});
  final String label;
  final String time;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(label, overflow: TextOverflow.ellipsis, style: AppText.muted(12)),
              ),
              Text(time, style: AppText.body(14, w: FontWeight.w800, c: AppColors.greenOk)),
            ],
          ),
        ),
      ),
    );
  }
}

// Service form dialog moved to widgets/service_form_dialog.dart (ServiceFormDialog)

// ── Gallery section ─────────────────────────────────────────────────────────

class _GallerySection extends StatefulWidget {
  const _GallerySection({required this.salon});
  final SalonModel salon;

  @override
  State<_GallerySection> createState() => _GallerySectionState();
}

class _GallerySectionState extends State<_GallerySection> {
  late List<String> _images;
  bool _uploading = false;
  double _uploadProgress = 0;
  int? _hover; // hovered tile (web dashboard)
  int get _maxStorageBytes => widget.salon.isPremium
      ?  5 * 1024 * 1024 * 1024   //  5 GB premium (images + videos)
      :  3 * 1024 * 1024 * 1024;  //  3 GB standard (images only)

  bool get _isPremium => widget.salon.isPremium;

  @override
  void initState() {
    super.initState();
    _images = List<String>.from(widget.salon.images);
  }

  @override
  void didUpdateWidget(covariant _GallerySection old) {
    super.didUpdateWidget(old);
    if (old.salon.images != widget.salon.images) {
      _images = List<String>.from(widget.salon.images);
    }
  }

  bool _isVideo(String url) {
    final lower = url.toLowerCase();
    return lower.contains('.mp4') || lower.contains('.mov') || lower.contains('.avi') || lower.contains('.webm') || lower.contains('video%2F');
  }

  static String _formatBytes(int bytes) {
    const mb = 1024 * 1024;
    const gb = 1024 * mb;
    if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(1)} GB';
    return '${(bytes / mb).toStringAsFixed(bytes < 10 * mb ? 1 : 0)} MB';
  }

  Future<void> _addMedia({bool video = false}) async {
    final l = AppLocalizations.of(context);

    if (video && !_isPremium) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l?.tr('gallery_premium_required') ?? 'Les vidéos sont disponibles avec le plan Business')),
      );
      return;
    }

    // Check storage limit
    final currentUsage = widget.salon.galleryStorageUsed;
    if (currentUsage >= _maxStorageBytes) {
      if (mounted) {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            icon: const Icon(Icons.cloud_off_rounded, color: AppColors.orangeFg, size: 48),
            title: Text(l?.tr('salon_gallery_storage_full_title') ?? 'Stockage plein'),
            content: Text((l?.tr('salon_gallery_storage_full_message') ??
                    'Vous avez atteint la limite de {limit} GB. Supprimez des fichiers pour en ajouter.')
                .replaceAll('{limit}', widget.salon.isPremium ? '5' : '3')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l?.tr('common_ok') ?? 'OK')),
            ],
          ),
        );
      }
      return;
    }

    XFile? file;

    final picker = ImagePicker();
    XFile? picked;
    if (video) {
      picked = await picker.pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(seconds: 60),
      );
    } else {
      picked = await picker.pickImage(source: ImageSource.gallery);
    }
    if (picked == null) return;

    // Compress media
    if (!mounted) return;
    final compressOverlay = MediaCompressor.showCompressionOverlay(context, isVideo: video);
    final result = video
        ? await MediaCompressor.compressVideo(picked)
        : await MediaCompressor.compressImage(picked);
    compressOverlay.remove();
    if (!mounted) return;
    if (result == null) {
      await MediaCompressor.showSizeErrorDialog(context, isVideo: video, afterCompression: false);
      return;
    }
    final maxSize = video ? MediaCompressor.maxVideoSizeBytes : MediaCompressor.maxImageSizeBytes;
    if (result.compressedSize > maxSize) {
      await MediaCompressor.showSizeErrorDialog(context, isVideo: video, afterCompression: true);
      return;
    }

    file = result.file;

    setState(() { _uploading = true; _uploadProgress = 0; });
    try {
      final fileSize = await file.length();
      // R2 (salons/{id}/gallery/), Cache-Control 7 jours posé par le serveur.
      final url = await MediaStore.uploadFile(
        file,
        kind: 'salon',
        salonId: widget.salon.id,
        folder: 'gallery',
        onProgress: (p) {
          if (mounted) setState(() => _uploadProgress = p);
        },
      );
      _images.add(url);
      await DatabaseService().updateSalonImages(widget.salon.id, _images);

      // Update storage usage
      // Atomic increment: an absolute value computed from a stale snapshot
      // drifted upward over time ("Stockage plein" shown wrongly).
      await DatabaseService().updateSalonField(
          widget.salon.id, 'galleryStorageUsed', FieldValue.increment(fileSize));

      setState(() {});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${l?.tr('common_error_short') ?? 'Erreur'} : $e')),
        );
      }
    } finally {
      if (mounted) setState(() { _uploading = false; _uploadProgress = 0; });
    }
  }

  Future<void> _deleteImage(int index) async {
    final l = AppLocalizations.of(context);
    final confirmed = await showConfirm(
      context,
      icon: Icons.delete_outline,
      title: l?.tr('salon_gallery_delete_title') ?? 'Supprimer cette photo ?',
      text: l?.tr('salon_gallery_delete_message') ?? 'Cette action est irréversible.',
      confirm: l?.tr('common_delete') ?? 'Supprimer',
      cancel: l?.tr('common_cancel') ?? 'Annuler',
    );
    if (confirmed != true) return;

    setState(() => _uploading = true);
    try {
      final url = _images[index];
      // Delete from Storage, and give the freed bytes back to the quota
      // counter (it was only ever incremented).
      final freed = await MediaStore.delete([url]);
      _images.removeAt(index);
      await DatabaseService().updateSalonImages(widget.salon.id, _images);
      if (freed > 0) {
        await DatabaseService().updateSalonField(widget.salon.id,
            'galleryStorageUsed', FieldValue.increment(-freed));
      }
      setState(() {});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${AppLocalizations.of(context)?.tr('common_error_short') ?? 'Erreur'} : $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Widget _videoButton(AppLocalizations? l) {
    return Material(
      color: _isPremium ? AppColors.beige : const Color(0xFFEFECE6),
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: _uploading ? null : () => _addMedia(video: true),
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.videocam_outlined, size: 16,
                  color: _isPremium ? AppColors.greenDeep : AppColors.textMuted),
              const SizedBox(width: 6),
              Text(
                l?.tr('gallery_add_video') ?? 'Vidéo',
                style: AppText.body(13.5, w: FontWeight.w700,
                    c: _isPremium ? AppColors.greenDeep : AppColors.textMuted),
              ),
              if (!_isPremium) ...[
                const SizedBox(width: 6),
                const Pill('Business', bg: AppColors.greenDark, fg: AppColors.cream, height: 20),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _tile(int i) {
    final l = AppLocalizations.of(context);
    final isVid = _isVideo(_images[i]);
    // Web dashboard: delete button shown on hover only.
    final wide = isWideLayout(context);
    final stack = Stack(
      fit: StackFit.expand,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: isVid
              ? Container(
                  color: AppColors.greenDark,
                  child: const Center(
                    child: Icon(Icons.play_circle_outline, size: 34, color: Colors.white70),
                  ),
                )
              : Image.network(
                  _images[i],
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(
                    color: AppColors.beige,
                    child: const Icon(Icons.broken_image_outlined, color: AppColors.textDisabled),
                  ),
                ),
        ),
        if (isVid)
          Positioned(
            bottom: 5,
            left: 5,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
              child: Text(l?.tr('salon_gallery_video_badge') ?? 'VIDÉO',
                  style: AppText.body(9, w: FontWeight.w800, c: Colors.white)),
            ),
          ),
        if (!wide || _hover == i)
          Positioned(
            top: 2,
            right: 2,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _uploading ? null : () => _deleteImage(i),
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: Container(
                  width: 26,
                  height: 26,
                  decoration: const BoxDecoration(color: Color(0x991F241C), shape: BoxShape.circle),
                  child: const Icon(Icons.delete_outline, size: 14, color: Colors.white),
                ),
              ),
            ),
          ),
      ],
    );
    if (!wide) return stack;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = i),
      onExit: (_) => setState(() {
        if (_hover == i) _hover = null;
      }),
      child: stack,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final used = widget.salon.galleryStorageUsed;
    final ratio = _maxStorageBytes == 0 ? 0.0 : used / _maxStorageBytes;
    return _SectionCard(
      title: l?.tr('salon_gallery_label') ?? 'Galerie',
      count: _images.length,
      trailing: _uploading
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_uploadProgress > 0)
                  Text('${(_uploadProgress * 100).toInt()}%',
                      style: AppText.body(12, w: FontWeight.w700, c: AppColors.green)),
                const SizedBox(width: 6),
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.green),
                ),
              ],
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SoftButton(
                l?.tr('gallery_add_photo') ?? 'Photo',
                icon: Icons.image_outlined,
                height: 38,
                expand: false,
                onTap: _uploading ? null : () => _addMedia(video: false),
              ),
              const SizedBox(width: 8),
              _videoButton(l),
            ],
          ),
          const SizedBox(height: 12),
          if (_images.isEmpty)
            _EmptyBox(
              icon: Icons.photo_library_outlined,
              text: l?.tr('salon_gallery_empty') ?? 'Aucune photo',
            )
          else
            GridView.count(
              crossAxisCount: isWideLayout(context) ? 6 : (isTablet(context) ? 4 : 3),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
              children: [for (var i = 0; i < _images.length; i++) _tile(i)],
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: Text(l?.tr('salon_gallery_storage') ?? 'Stockage', style: AppText.muted(12))),
              Text('${_formatBytes(used)} / ${_formatBytes(_maxStorageBytes)}', style: AppText.muted(12)),
            ],
          ),
          const SizedBox(height: 6),
          ProgressBar(ratio, height: 7, color: ratio >= .9 ? AppColors.redFg : AppColors.green),
        ],
      ),
    );
  }
}

// ── Before / After section ──────────────────────────────────────────────────

class _BeforeAfterSection extends StatefulWidget {
  const _BeforeAfterSection({required this.salonId});
  final String salonId;

  @override
  State<_BeforeAfterSection> createState() => _BeforeAfterSectionState();
}

class _BeforeAfterSectionState extends State<_BeforeAfterSection> {
  bool _uploading = false;
  // Created once so parent rebuilds don't resubscribe the Firestore listener.
  late final Stream<List<Map<String, dynamic>>> _stream =
      DatabaseService().getBeforeAfterStream(widget.salonId);

  Future<void> _addBeforeAfter() async {
    try {
      final picker = ImagePicker();

      // Pick "before" image
      final beforePicked = await picker.pickImage(source: ImageSource.gallery);
      if (beforePicked == null || !mounted) return;

      // Pick "after" image
      if (mounted) {
        final l = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l?.tr('salon_before_after_select_after') ?? 'Sélectionnez maintenant la photo "Après"'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
      await Future.delayed(const Duration(milliseconds: 500));
      if (!mounted) return;
      final afterPicked = await picker.pickImage(source: ImageSource.gallery);
      if (afterPicked == null || !mounted) return;

      // Compress both images
      if (!mounted) return;
      final compressOverlay = MediaCompressor.showCompressionOverlay(context, isVideo: false);
      final beforeResult = await MediaCompressor.compressImage(beforePicked);
      final afterResult = await MediaCompressor.compressImage(afterPicked);
      compressOverlay.remove();
      if (!mounted) return;
      if (beforeResult == null || afterResult == null) {
        await MediaCompressor.showSizeErrorDialog(context, isVideo: false, afterCompression: false);
        return;
      }
      if (beforeResult.compressedSize > MediaCompressor.maxImageSizeBytes ||
          afterResult.compressedSize > MediaCompressor.maxImageSizeBytes) {
        await MediaCompressor.showSizeErrorDialog(context, isVideo: false, afterCompression: true);
        return;
      }

      // Ask for a label
      final labelCtrl = TextEditingController();
      final l2 = AppLocalizations.of(context);
      final label = await showDialog<String>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text(l2?.tr('salon_before_after_label_title') ?? 'Nom du soin'),
          content: TextField(
 inputFormatters: [LengthLimitingTextInputFormatter(2000)],
            controller: labelCtrl,
            autofocus: true,
            decoration: InputDecoration(
              hintText: l2?.tr('salon_before_after_label_hint') ?? 'Ex: Coloration, Lissage…',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l2?.tr('common_cancel') ?? 'Annuler'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, labelCtrl.text.trim()),
              child: Text(l2?.tr('salon_before_after_validate') ?? 'Valider'),
            ),
          ],
        ),
      );
      if (label == null || label.isEmpty || !mounted) return;

      setState(() => _uploading = true);

      // Upload before / after (R2, dossier salons/{id}/before_after/)
      final beforeUrl = await MediaStore.uploadFile(
        beforeResult.file,
        kind: 'salon',
        salonId: widget.salonId,
        folder: 'before_after',
      );
      final afterUrl = await MediaStore.uploadFile(
        afterResult.file,
        kind: 'salon',
        salonId: widget.salonId,
        folder: 'before_after',
      );

      await DatabaseService().addBeforeAfter(widget.salonId, {
        'beforeUrl': beforeUrl,
        'afterUrl': afterUrl,
        'label': label,
        'createdAt': DateTime.now(),
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${AppLocalizations.of(context)?.tr('common_error_short') ?? 'Erreur'} : $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _deleteItem(String docId, String beforeUrl, String afterUrl) async {
    final l = AppLocalizations.of(context);
    final confirmed = await showConfirm(
      context,
      icon: Icons.delete_outline,
      title: l?.tr('salon_before_after_delete_title') ?? 'Supprimer cet avant/après ?',
      text: l?.tr('salon_before_after_delete_message') ?? 'Les deux photos seront supprimées.',
      confirm: l?.tr('common_delete') ?? 'Supprimer',
      cancel: l?.tr('common_cancel') ?? 'Annuler',
    );
    if (confirmed != true) return;

    try {
      await MediaStore.delete([beforeUrl, afterUrl]);
      await DatabaseService().deleteBeforeAfter(widget.salonId, docId);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${AppLocalizations.of(context)?.tr('common_error_short') ?? 'Erreur'} : $e')),
        );
      }
    }
  }

  Widget _thumb(String url, String caption) => SizedBox(
        width: 54,
        height: 54,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(color: AppColors.beige),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  color: Colors.black.withValues(alpha: .38),
                  padding: const EdgeInsets.symmetric(vertical: 1),
                  child: Text(caption,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.body(8.5, w: FontWeight.w700, c: Colors.white)),
                ),
              ),
            ],
          ),
        ),
      );

  String? _dateOf(BuildContext context, dynamic raw) {
    DateTime? d;
    if (raw is Timestamp) d = raw.toDate();
    if (raw is DateTime) d = raw;
    if (d == null) return null;
    return DateFormat.yMMMd(_langOf(context)).format(d);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return _SectionCard(
      title: l?.tr('salon_before_after_title') ?? 'Avant / Après',
      trailing: _uploading
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.green),
            )
          : LinkText(l?.tr('salon_gallery_add') ?? '+ Ajouter', onTap: _addBeforeAfter),
      child: StreamBuilder<List<Map<String, dynamic>>>(
        stream: _stream,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.green),
              ),
            );
          }
          final items = snap.data ?? [];
          if (items.isEmpty) {
            return _EmptyBox(
              icon: Icons.compare_outlined,
              text: l?.tr('salon_before_after_empty') ?? 'Aucun avant/après',
            );
          }
          final before = l?.tr('salon_before_after_before') ?? 'Avant';
          final after = l?.tr('salon_before_after_after') ?? 'Après';
          return Column(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const Divider(height: 1, color: AppColors.divider),
                ListRow(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  leading: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _thumb(items[i]['beforeUrl'] ?? '', before),
                      const SizedBox(width: 4),
                      _thumb(items[i]['afterUrl'] ?? '', after),
                    ],
                  ),
                  title: (items[i]['label'] ?? '').toString(),
                  subtitle: _dateOf(context, items[i]['createdAt']),
                  trailing: IconButton(
                    onPressed: () => _deleteItem(
                      items[i]['id'] ?? '',
                      items[i]['beforeUrl'] ?? '',
                      items[i]['afterUrl'] ?? '',
                    ),
                    icon: const Icon(Icons.delete_outline, size: 20, color: AppColors.redFg),
                    tooltip: l?.tr('common_delete') ?? 'Supprimer',
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
