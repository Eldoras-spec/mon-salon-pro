import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb, debugPrint;
import 'package:geocoding/geocoding.dart' as native;
import 'package:http/http.dart' as http;

import '../constants/map_tiles.dart';

/// One geocoding result (street address parts + coordinates).
class GeoPlace {
  const GeoPlace({
    this.street,
    this.city,
    this.postalCode,
    this.country,
    this.isoCountryCode,
    this.latitude,
    this.longitude,
  });
  final String? street;
  final String? city;
  final String? postalCode;
  final String? country;
  final String? isoCountryCode;
  final double? latitude;
  final double? longitude;
}

/// Address ⇄ coordinates. Mobile uses the platform geocoder (geocoding
/// plugin); the web has no platform geocoder, so it calls the MapTiler
/// Geocoding API with the same public key as the map tiles.
class Geocoder {
  static Future<GeoPlace?> reverse(double lat, double lng) async {
    if (!kIsWeb) {
      final placemarks = await native.placemarkFromCoordinates(lat, lng);
      if (placemarks.isEmpty) return null;
      final p = placemarks.first;
      return GeoPlace(
        street: p.street,
        city: p.locality ?? p.administrativeArea,
        postalCode: p.postalCode,
        country: p.country,
        isoCountryCode: p.isoCountryCode,
        latitude: lat,
        longitude: lng,
      );
    }
    final features = await _query('$lng,$lat');
    if (features.isEmpty) return null;
    String? street, municipality, place, postal, country, iso;
    for (final f in features) {
      final types = List<String>.from(f['place_type'] ?? const []);
      final text = (f['text'] ?? '').toString();
      if (text.isEmpty) continue;
      if (street == null && (types.contains('address') || types.contains('street') || types.contains('road'))) {
        final number = (f['address'] ?? '').toString();
        street = number.isNotEmpty ? '$number $text' : text;
      } else if (municipality == null && types.contains('municipality')) {
        municipality = text;
      } else if (place == null && (types.contains('place') || types.contains('locality'))) {
        place = text;
      } else if (postal == null && types.contains('postal_code')) {
        postal = text;
      } else if (country == null && types.contains('country')) {
        country = text;
        iso = (f['properties']?['country_code'] ?? '').toString().toUpperCase();
      }
    }
    return GeoPlace(
      street: street,
      // The city, not the neighbourhood ("Centre-Ville") that comes first.
      city: municipality ?? place,
      postalCode: postal,
      country: country,
      isoCountryCode: (iso ?? '').isEmpty ? null : iso,
      latitude: lat,
      longitude: lng,
    );
  }

  /// First match for a typed address, or null.
  static Future<GeoPlace?> forward(String address) async {
    if (!kIsWeb) {
      final locations = await native.locationFromAddress(address);
      if (locations.isEmpty) return null;
      return GeoPlace(latitude: locations.first.latitude, longitude: locations.first.longitude);
    }
    final features = await _query(Uri.encodeComponent(address), limit: 1);
    if (features.isEmpty) return null;
    final center = features.first['center'];
    if (center is! List || center.length < 2) return null;
    return GeoPlace(
      longitude: (center[0] as num).toDouble(),
      latitude: (center[1] as num).toDouble(),
    );
  }

  static Future<List<Map<String, dynamic>>> _query(String q, {int? limit}) async {
    final uri = Uri.parse(
      'https://api.maptiler.com/geocoding/$q.json?language=fr&key=${MapTiles.key}${limit != null ? '&limit=$limit' : ''}',
    );
    try {
      final res = await http.get(uri).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return const [];
      final data = jsonDecode(res.body);
      return List<Map<String, dynamic>>.from(data['features'] ?? const []);
    } catch (e) {
      debugPrint('MapTiler geocoding error: $e');
      return const [];
    }
  }
}
