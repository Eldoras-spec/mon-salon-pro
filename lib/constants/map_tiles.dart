import 'package:flutter/material.dart';

/// Map tiles (MapTiler « base-v4 »). CARTO basemaps now require an API key.
/// The key is a public client key — restrict it to the app ids and the
/// appmonsalon domains in the MapTiler dashboard.
class MapTiles {
  /// Public client key, shared by the tiles and the web geocoder.
  static const String key = 'ugLBfac9XLuanvvRLZzm';
  static const String urlTemplate =
      'https://api.maptiler.com/maps/base-v4/256/{z}/{x}/{y}{r}.png?key=$key';
  static const String attribution = '© MapTiler © OpenStreetMap contributors';
}

/// Compact map credit (required by MapTiler / OSM). Replaces flutter_map's
/// SimpleAttributionWidget, whose single line overflowed small map previews.
class MapAttribution extends StatelessWidget {
  const MapAttribution({super.key});
  @override
  Widget build(BuildContext context) => Align(
        alignment: AlignmentDirectional.bottomEnd,
        child: Container(
          margin: const EdgeInsets.all(4),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: .82),
            borderRadius: BorderRadius.circular(6),
          ),
          child: const Text(
            MapTiles.attribution,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 9, color: Color(0xFF55644E)),
          ),
        ),
      );
}
