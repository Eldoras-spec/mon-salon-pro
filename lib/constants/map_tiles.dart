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
