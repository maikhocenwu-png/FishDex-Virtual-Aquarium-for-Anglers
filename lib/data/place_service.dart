import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// One place the user can pick (a lake, a town, a street...).
class PlaceSuggestion {
  const PlaceSuggestion({
    required this.label,
    required this.latitude,
    required this.longitude,
  });

  final String label;
  final double latitude;
  final double longitude;
}

/// Looks places up with Photon (https://photon.komoot.io), a free search
/// built on OpenStreetMap data. It supports search-as-you-type.
/// Uses dart:io so no extra package is needed.
class PlaceService {
  static const _host = 'photon.komoot.io';

  /// Suggestions for what the user has typed so far.
  /// Pass [nearLat]/[nearLng] to prefer places close to the user.
  static Future<List<PlaceSuggestion>> search(
    String query, {
    double? nearLat,
    double? nearLng,
  }) async {
    final q = query.trim();
    if (q.length < 3) return const [];
    final params = <String, String>{'q': q, 'limit': '6'};
    if (nearLat != null && nearLng != null) {
      params['lat'] = '$nearLat';
      params['lon'] = '$nearLng';
    }
    return _parse(await _get(Uri.https(_host, '/api', params)));
  }

  /// A readable name for a GPS point, or null if nothing is found.
  static Future<String?> reverse(double lat, double lng) async {
    final uri = Uri.https(_host, '/reverse', {'lat': '$lat', 'lon': '$lng'});
    final found = _parse(await _get(uri));
    return found.isEmpty ? null : found.first.label;
  }

  static Future<Object?> _get(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.userAgentHeader, 'FishDex/1.0');
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      if (response.statusCode != 200) return null;
      final body = await response.transform(utf8.decoder).join();
      return jsonDecode(body);
    } finally {
      client.close(force: true);
    }
  }

  static List<PlaceSuggestion> _parse(Object? json) {
    if (json is! Map) return const [];
    final features = json['features'];
    if (features is! List) return const [];
    final out = <PlaceSuggestion>[];
    final seen = <String>{};
    for (final f in features) {
      if (f is! Map) continue;
      final geo = f['geometry'];
      final props = f['properties'];
      if (geo is! Map || props is! Map) continue;
      final c = geo['coordinates'];
      if (c is! List || c.length < 2) continue;
      final lon = c[0];
      final lat = c[1];
      if (lon is! num || lat is! num) continue;
      final label = _label(props);
      if (label.isEmpty || !seen.add(label)) continue;
      out.add(
        PlaceSuggestion(
          label: label,
          latitude: lat.toDouble(),
          longitude: lon.toDouble(),
        ),
      );
    }
    return out;
  }

  static String _label(Map<dynamic, dynamic> p) {
    String? s(String key) {
      final v = p[key];
      return v is String && v.trim().isNotEmpty ? v.trim() : null;
    }

    final street = s('street');
    final number = s('housenumber');
    final first =
        s('name') ??
        (street == null ? null : (number == null ? street : '$street $number'));
    final parts = <String>[];
    for (final part in [
      first,
      s('district'),
      s('city') ?? s('county'),
      s('state'),
      s('country'),
    ]) {
      if (part != null && (parts.isEmpty || parts.last != part)) {
        parts.add(part);
      }
    }
    return parts.join(', ');
  }
}
