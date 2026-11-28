import 'dart:async';

import 'package:dio/dio.dart';

import 'models.dart';

/// Localitățile de început și de sfârșit ale unei călătorii.
class PlaceNames {
  const PlaceNames({this.startPlace, this.endPlace});

  final String? startPlace;
  final String? endPlace;

  bool get isEmpty => startPlace == null && endPlace == null;

  /// Text scurt pentru notificare și detalii.
  String get summary {
    final start = startPlace ?? 'Localitate necunoscută';
    final end = endPlace ?? 'Localitate necunoscută';
    return '$start → $end';
  }
}

/// Geocoding invers, prin Nominatim/OpenStreetMap. Se fac cel mult două
/// cereri per călătorie, cu cache și pauză de o secundă între ele, conform
/// politicii serviciului public.
class PlaceNameService {
  PlaceNameService({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: 'https://nominatim.openstreetmap.org',
                connectTimeout: const Duration(seconds: 8),
                receiveTimeout: const Duration(seconds: 8),
                headers: const {
                  'User-Agent': 'CarTracker/1.0 (com.example.car_tracker_app)',
                  'Accept-Language': 'ro',
                },
              ),
            );

  final Dio _dio;
  final Map<String, String?> _cache = {};
  DateTime? _lastRequestAt;

  Future<PlaceNames> placesForPoints(List<GpsPoint> points) async {
    final valid = points
        .where((point) => point.isValid)
        .toList(growable: false)
      ..sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
    if (valid.isEmpty) {
      return const PlaceNames();
    }

    final start = await placeFor(
      valid.first.latitude,
      valid.first.longitude,
    );
    final end = await placeFor(
      valid.last.latitude,
      valid.last.longitude,
    );
    return PlaceNames(startPlace: start, endPlace: end);
  }

  Future<String?> placeFor(double latitude, double longitude) async {
    final key =
        '${latitude.toStringAsFixed(4)},${longitude.toStringAsFixed(4)}';
    if (_cache.containsKey(key)) {
      return _cache[key];
    }

    await _throttle();
    try {
      final response = await _dio.get<Object>(
        '/reverse',
        queryParameters: {
          'format': 'jsonv2',
          'lat': latitude,
          'lon': longitude,
          'zoom': 14,
          'addressdetails': 1,
        },
      );
      final data = response.data;
      final place = data is Map
          ? parsePlaceName(Map<String, dynamic>.from(data))
          : null;
      _cache[key] = place;
      return place;
    } catch (_) {
      // Fără internet sau răspuns neașteptat: locația rămâne necunoscută.
      return null;
    }
  }

  Future<void> _throttle() async {
    final last = _lastRequestAt;
    if (last != null) {
      final elapsed = DateTime.now().difference(last);
      const minimum = Duration(milliseconds: 1100);
      if (elapsed < minimum) {
        await Future<void>.delayed(minimum - elapsed);
      }
    }
    _lastRequestAt = DateTime.now();
  }
}

/// Extrage localitatea/comuna dintr-un răspuns Nominatim.
String? parsePlaceName(Map<String, dynamic> data) {
  final rawAddress = data['address'];
  if (rawAddress is Map) {
    final address = Map<String, dynamic>.from(rawAddress);
    for (final key in const [
      'village',
      'town',
      'city',
      'municipality',
      'suburb',
      'county',
      'state',
    ]) {
      final value = address[key];
      if (value is String && value.trim().isNotEmpty) {
        return value.trim();
      }
    }
  }

  final displayName = data['display_name'];
  if (displayName is String && displayName.trim().isNotEmpty) {
    return displayName.split(',').first.trim();
  }
  return null;
}
