/// Map tiles (MapTiler « base-v4 »). CARTO basemaps now require an API key.
/// The key is a public client key — restrict it to the app ids and the
/// appmonsalon domains in the MapTiler dashboard.
class MapTiles {
  static const String urlTemplate =
      'https://api.maptiler.com/maps/base-v4/256/{z}/{x}/{y}{r}.png?key=ugLBfac9XLuanvvRLZzm';
  static const String attribution = '© MapTiler © OpenStreetMap contributors';
}
