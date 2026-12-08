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

/// Looks places up with Photon (https://photon.komoot.io), with
/// OpenStreetMap's Nominatim search as the backup. Both are free and use
/// OpenStreetMap data.
/// Uses dart:io so no extra package is needed.
class PlaceService {
  static const _host = 'photon.komoot.io';
  static const _backupHost = 'nominatim.openstreetmap.org';

  // When Photon fails, it is not asked again for a couple of minutes, so a
  // dead Photon costs one short wait instead of a wait on every keystroke.
  static DateTime? _photonDownUntil;

  static bool get _photonUsable {
    final until = _photonDownUntil;
    return until == null || DateTime.now().isAfter(until);
  }

  /// Suggestions for what the user has typed so far.
  /// Pass [nearLat]/[nearLng] to prefer places close to the user.
  ///
  /// Photon answers first: it finds places from the first letters ("brook"),
  /// which is what search-as-you-type needs. OpenStreetMap's Nominatim only
  /// matches whole words, so it is just the backup for when Photon is down.
  static Future<List<PlaceSuggestion>> search(
    String query, {
    double? nearLat,
    double? nearLng,
  }) async {
    final q = query.trim();
    if (q.length < 3) return const [];
    if (_photonUsable) {
      final params = <String, String>{'q': q, 'limit': '6', 'lang': 'en'};
      if (nearLat != null && nearLng != null) {
        params['lat'] = '$nearLat';
        params['lon'] = '$nearLng';
      }
      try {
        return _parse(
          await _get(
            Uri.https(_host, '/api', params),
            limit: const Duration(seconds: 3),
          ),
        );
      } catch (_) {
        _photonDownUntil = DateTime.now().add(const Duration(minutes: 2));
      }
    }
    final backup = <String, String>{
      'q': q,
      'format': 'jsonv2',
      'limit': '6',
      'accept-language': 'en',
    };
    return _parseNominatim(await _get(Uri.https(_backupHost, '/search', backup)));
  }

  /// A readable name for a GPS point, or null if nothing is found.
  static Future<String?> reverse(double lat, double lng) async {
    if (_photonUsable) {
      try {
        final uri = Uri.https(_host, '/reverse', {
          'lat': '$lat',
          'lon': '$lng',
          'lang': 'en',
        });
        final found = _parse(
          await _get(uri, limit: const Duration(seconds: 4)),
        );
        return found.isEmpty ? null : found.first.label;
      } catch (_) {
        _photonDownUntil = DateTime.now().add(const Duration(minutes: 2));
      }
    }
    final uri = Uri.https(_backupHost, '/reverse', {
      'lat': '$lat',
      'lon': '$lng',
      'format': 'jsonv2',
      'accept-language': 'en',
    });
    final json = await _get(uri);
    final name = json is Map ? json['display_name'] : null;
    return name is String && name.trim().isNotEmpty ? name.trim() : null;
  }

  // One request. The whole thing (connecting, waiting and reading the answer)
  // has a time limit, and closing the client by force stops a request that
  // hangs, so a bad connection ends in an error instead of waiting forever.
  static Future<Object?> _get(
    Uri uri, {
    Duration limit = const Duration(seconds: 6),
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5);
    try {
      return await _fetch(client, uri).timeout(limit);
    } finally {
      client.close(force: true);
    }
  }

  static Future<Object?> _fetch(HttpClient client, Uri uri) async {
    final request = await client.getUrl(uri);
    request.headers.set(HttpHeaders.userAgentHeader, 'FishDex/1.0');
    final response = await request.close();
    // A refused or failed request is an error, not "no places found".
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}', uri: uri);
    }
    final body = await response.transform(utf8.decoder).join();
    return jsonDecode(body);
  }

  // The answer of OpenStreetMap's own search: a list of places.
  static List<PlaceSuggestion> _parseNominatim(Object? json) {
    if (json is! List) return const [];
    final out = <PlaceSuggestion>[];
    final seen = <String>{};
    for (final p in json) {
      if (p is! Map) continue;
      final name = p['display_name'];
      final lat = double.tryParse('${p['lat']}');
      final lon = double.tryParse('${p['lon']}');
      if (name is! String || lat == null || lon == null) continue;
      if (!seen.add(name)) continue;
      out.add(PlaceSuggestion(label: name, latitude: lat, longitude: lon));
    }
    return out;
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
