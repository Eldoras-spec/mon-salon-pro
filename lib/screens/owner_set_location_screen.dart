import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../constants/map_tiles.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import '../services/geocoder.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../constants/allowed_countries.dart';
import '../models/salon_model.dart';
import '../services/app_localizations.dart';
import '../services/ip_country_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import 'owner_onboarding_step1_screen.dart' show OnboardingPrimaryButton;

/// Dedicated, focused screen to set the salon's location AFTER onboarding.
/// Surfaced by the Home "set location" setup card. The owner is encouraged
/// to use the GPS button **while physically at the salon** for an exact
/// position; typing the address is the fallback (forward-geocoded on save).
class OwnerSetLocationScreen extends StatefulWidget {
  const OwnerSetLocationScreen({super.key, this.salon});

  /// The current salon — used to pre-fill any address already entered.
  final SalonModel? salon;

  @override
  State<OwnerSetLocationScreen> createState() => _OwnerSetLocationScreenState();
}

class _OwnerSetLocationScreenState extends State<OwnerSetLocationScreen> {
  final _streetController = TextEditingController();
  final _cityController = TextEditingController();
  final _postalCodeController = TextEditingController();

  Country? _selectedCountry;
  double? _latitude;
  double? _longitude;
  bool _isGettingLocation = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final s = widget.salon;
    if (s != null) {
      _cityController.text = s.city;
      _latitude = s.latitude;
      _longitude = s.longitude;
      // The salon stores a single joined `address` string; we keep it in the
      // street field as a best-effort prefill (the owner can tidy it).
      if (s.address.trim().isNotEmpty) _streetController.text = s.address;
      // Re-hydrate the country dropdown from the saved name (FR display name).
      if (s.country.trim().isNotEmpty) {
        for (final c in kAllowedCountries) {
          if (c.name.toLowerCase() == s.country.trim().toLowerCase()) {
            _selectedCountry = c;
            break;
          }
        }
      }
    }
    // Pre-select the country from the visitor's IP (like the old onboarding),
    // unless one was already restored from the salon above.
    if (_selectedCountry == null) {
      IpCountryService.detect().then((c) {
        if (mounted && _selectedCountry == null && c != null) {
          setState(() => _selectedCountry = c);
        }
      });
    }
  }

  @override
  void dispose() {
    _streetController.dispose();
    _cityController.dispose();
    _postalCodeController.dispose();
    super.dispose();
  }

  Future<void> _getCurrentLocation() async {
    setState(() => _isGettingLocation = true);
    final l = AppLocalizations.of(context);
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        throw l?.tr('salon_edit_info_location_disabled') ??
            'Le service de localisation est désactivé.';
      }
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          throw l?.tr('salon_edit_info_location_denied') ??
              'Permission de localisation refusée.';
        }
      }
      if (permission == LocationPermission.deniedForever) {
        throw l?.tr('salon_edit_info_location_denied_forever') ??
            'Permission de localisation définitivement refusée. Activez-la dans les paramètres.';
      }

      final position = await Geolocator.getCurrentPosition();
      final p = await Geocoder.reverse(
        position.latitude,
        position.longitude,
      );
      if (!mounted) return;
      setState(() {
        _latitude = position.latitude;
        _longitude = position.longitude;
        if (p != null) {
          if ((p.street ?? '').trim().isNotEmpty) {
            _streetController.text = p.street!.trim();
          }
          final city = p.city ?? '';
          if (city.isNotEmpty) _cityController.text = city;
          if ((p.postalCode ?? '').isNotEmpty) {
            _postalCodeController.text = p.postalCode!;
          }
          // Map the reverse-geocoded ISO code to our allowed-country list so
          // the dropdown reflects the GPS result.
          final iso = (p.isoCountryCode ?? '').trim();
          final matched = findCountryByCode(iso);
          if (matched != null) _selectedCountry = matched;
        }
        _isGettingLocation = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isGettingLocation = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('$e'),
        backgroundColor: Colors.redAccent,
      ));
    }
  }

  Future<void> _save() async {
    final l = AppLocalizations.of(context);
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    final countryName = _selectedCountry?.name ?? '';
    final addressParts = [
      if (_streetController.text.trim().isNotEmpty) _streetController.text.trim(),
      if (_postalCodeController.text.trim().isNotEmpty)
        _postalCodeController.text.trim(),
      if (_cityController.text.trim().isNotEmpty) _cityController.text.trim(),
      if (countryName.isNotEmpty) countryName,
    ];
    final fullAddress = addressParts.join(', ');

    setState(() => _saving = true);

    double? lat = _latitude;
    double? lng = _longitude;
    // Forward-geocode the typed address when GPS wasn't used.
    if ((lat == null || lng == null) && fullAddress.isNotEmpty) {
      try {
        final found = await Geocoder.forward(fullAddress);
        if (found != null) {
          lat = found.latitude;
          lng = found.longitude;
        }
      } catch (_) {}
    }

    if (lat == null || lng == null) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(l?.tr('salon_edit_info_geocode_error') ??
            'Impossible de localiser cette adresse. Utilisez le bouton « Ma position » une fois au salon.'),
        backgroundColor: Colors.redAccent,
        duration: const Duration(seconds: 4),
      ));
      return;
    }

    try {
      await FirebaseFirestore.instance.collection('salons').doc(uid).update({
        'address': fullAddress,
        'city': _cityController.text.trim(),
        'country': countryName,
        'latitude': lat,
        'longitude': lng,
      });
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${l?.tr('common_error_short') ?? 'Erreur'} : $e'),
        backgroundColor: Colors.redAccent,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final hasCoords = _latitude != null && _longitude != null;
    final saveButton = OnboardingPrimaryButton(
      l?.tr('common_save') ?? 'Enregistrer',
      icon: Icons.check_rounded,
      loading: _saving,
      onTap: _save,
    );
    final form = <Widget>[
                      // GPS recommendation banner.
                      InfoBox(
                        icon: Icons.tips_and_updates_outlined,
                        bg: AppColors.greenSoft,
                        fg: AppColors.greenOk,
                        text: l?.tr('set_location_gps_tip') ??
                            'Pour une position exacte, utilisez le bouton « Ma position » une fois sur place, au salon. La saisie manuelle de l\'adresse est moins précise.',
                      ),
                      const SizedBox(height: 16),

                      // GPS button.
                      _buildGpsButton(l, hasCoords),
                      const SizedBox(height: 16),

                      // Carte : touchez pour poser / déplacer l'épingle
                      // (« Ajouter mon salon » : pas de validation sans
                      // épingle). Sans position : centrée sur le Maroc.
                      ...[
                        Text(
                          l?.tr('set_location_tap_map') ??
                              'Touchez la carte pour placer l\'épingle sur votre salon.',
                          style: AppText.muted(13),
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(AppRadius.card),
                          child: SizedBox(
                            height: 260,
                            child: FlutterMap(
                                key: ValueKey('${_latitude}_$_longitude'),
                                options: MapOptions(
                                  initialCenter: hasCoords
                                      ? LatLng(_latitude!, _longitude!)
                                      : const LatLng(32.2, -6.9),
                                  initialZoom: hasCoords ? 16 : 5.5,
                                  interactionOptions: const InteractionOptions(
                                      flags: InteractiveFlag.all &
                                          ~InteractiveFlag.rotate),
                                  onTap: (_, point) => setState(() {
                                    _latitude = point.latitude;
                                    _longitude = point.longitude;
                                  }),
                                ),
                                children: [
                                  TileLayer(
                                    urlTemplate: MapTiles.urlTemplate,
                                    retinaMode:
                                        RetinaMode.isHighDensity(context),
                                    userAgentPackageName:
                                        'com.blagence.monsalon',
                                  ),
                                  const MapAttribution(),
                                  if (hasCoords)
                                    MarkerLayer(markers: [
                                      Marker(
                                        point: LatLng(_latitude!, _longitude!),
                                        width: 34,
                                        height: 34,
                                        alignment: Alignment.topCenter,
                                        child: const Icon(Icons.location_on,
                                            color: AppColors.green, size: 34),
                                      ),
                                    ]),
                                ],
                              ),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      AppCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _countryDropdown(l),
                            const SizedBox(height: 14),
                            _field(
                                _streetController,
                                l?.tr('salon_edit_info_street') ??
                                    'Adresse (rue et numéro)',
                                icon: Icons.signpost_outlined),
                            const SizedBox(height: 14),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: _field(_cityController,
                                      l?.tr('salon_edit_info_city') ?? 'Ville',
                                      icon: Icons.location_city_outlined),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  flex: 2,
                                  child: _field(
                                      _postalCodeController,
                                      l?.tr('salon_edit_info_postal') ??
                                          'Code postal',
                                      icon: Icons.markunread_mailbox_outlined,
                                      keyboardType: TextInputType.number,
                                      inputFormatters: [
                                        FilteringTextInputFormatter.digitsOnly
                                      ]),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
    ];

    if (isWideLayout(context)) {
      // ── Web dashboard: same content framed in a 600 px page ──
      return Scaffold(
        backgroundColor: AppColors.cream,
        body: SafeArea(
          child: DeskPage(
            maxWidth: 600,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DeskHeader(
                  l?.tr('set_location_title') ?? 'Localisation du salon',
                  onBack: () => Navigator.pop(context),
                ),
                const SizedBox(height: 16),
                ...form,
                const SizedBox(height: 20),
                saveButton,
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
                child: MaxWidth(
                  width: 600,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ScreenTitle(
                        l?.tr('set_location_title') ?? 'Localisation du salon',
                        onBack: () => Navigator.pop(context),
                      ),
                      const SizedBox(height: 18),
                      ...form,
                    ],
                  ),
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              decoration: const BoxDecoration(
                color: AppColors.cream,
                border: Border(top: BorderSide(color: AppColors.border)),
              ),
              child: MaxWidth(
                width: 600,
                child: saveButton,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGpsButton(AppLocalizations? l, bool hasCoords) {
    final label = _isGettingLocation
        ? (l?.tr('salon_edit_info_gps_loading') ?? 'Localisation...')
        : (hasCoords
            ? (l?.tr('salon_edit_info_gps_captured') ?? 'Position capturée')
            : (l?.tr('salon_edit_info_gps_use') ?? 'Utiliser ma position'));
    final fg = hasCoords ? AppColors.greenOk : AppColors.green;
    return Material(
      color: hasCoords ? AppColors.greenLight : Colors.white,
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: _isGettingLocation ? null : _getCurrentLocation,
        child: Container(
          height: 48,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: fg, width: 1.5),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (_isGettingLocation)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: AppColors.green),
                )
              else
                Icon(
                    hasCoords
                        ? Icons.check_circle_rounded
                        : Icons.my_location_rounded,
                    size: 18,
                    color: fg),
              const SizedBox(width: 8),
              Flexible(
                child: Text(label,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body(14, w: FontWeight.w700, c: fg)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _countryDropdown(AppLocalizations? l) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(l?.tr('salon_edit_info_country') ?? 'Pays'),
        DropdownButtonFormField<Country>(
          // Re-key on the selected code so an async IP-detected pre-fill (set
          // after the first build) actually rebinds the field's initial value.
          key: ValueKey(_selectedCountry?.code),
          initialValue: _selectedCountry,
          isExpanded: true,
          icon: const Icon(Icons.keyboard_arrow_down_rounded,
              color: AppColors.textMuted),
          style: AppText.body(14.5, w: FontWeight.w600),
          dropdownColor: Colors.white,
          borderRadius: BorderRadius.circular(AppRadius.field),
          hint: Text(l?.tr('set_location_country_hint') ?? 'Sélectionnez un pays',
              style: AppText.body(14.5,
                  w: FontWeight.w600, c: AppColors.textDisabled)),
          items: [
            for (final c in kAllowedCountries)
              DropdownMenuItem<Country>(
                value: c,
                child: Text('${c.flag}  ${c.name}',
                    overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (c) => setState(() => _selectedCountry = c),
          decoration: const InputDecoration(
            fillColor: AppColors.cream,
            prefixIcon: Icon(Icons.public_outlined,
                size: 18, color: AppColors.textMuted),
          ),
        ),
      ],
    );
  }

  Widget _field(TextEditingController c, String label,
      {required IconData icon,
      TextInputType keyboardType = TextInputType.text,
      List<TextInputFormatter>? inputFormatters}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(label),
        TextField(
          controller: c,
          keyboardType: keyboardType,
          inputFormatters: inputFormatters,
          style: AppText.body(14.5, w: FontWeight.w600),
          decoration: InputDecoration(
            fillColor: AppColors.cream,
            prefixIcon: Icon(icon, size: 18, color: AppColors.textMuted),
          ),
        ),
      ],
    );
  }
}
