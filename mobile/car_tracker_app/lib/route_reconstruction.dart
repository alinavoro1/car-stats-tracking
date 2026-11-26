import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:latlong2/latlong.dart';
import 'package:uuid/uuid.dart';

import 'config.dart';
import 'models.dart';
import 'trip_stats.dart';

/// TRIP-10: limite pentru reconstrucția rutei. O întrerupere mai lungă de
/// 6 ore este probabil o pauză, nu o pierdere de semnal în mers.
const int maxReconstructableGapSeconds = 6 * 60 * 60;
const double minReconstructableGapMeters = 30.0;
const int maxGapsPerReconstructionRun = 10;
const int maxEstimatedPointsPerGap = 400;
const double estimatedPointSpacingMeters = 100.0;

class RoutePath {
  const RoutePath({
    required this.coordinates,
    required this.distanceMeters,
  });

  final List<LatLng> coordinates;
  final double distanceMeters;
}

/// Eroarea spune dacă merită să reîncercăm (rețea, server) sau nu
/// (OSRM nu are nicio rută între puncte).
class RouteReconstructionException implements Exception {
  const RouteReconstructionException({required this.retryable});

  final bool retryable;

  @override
  String toString() => retryable
      ? 'Serviciul de rutare nu este disponibil.'
      : 'Nu există o rută rutieră între puncte.';
}

/// Client subțire pentru OSRM (Open Source Routing Machine).
class RouteReconstructionService {
  RouteReconstructionService({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: AppConfig.osrmBaseUrl,
                connectTimeout: AppConfig.routeRequestTimeout,
                receiveTimeout: AppConfig.routeRequestTimeout,
              ),
            );

  final Dio _dio;

  Future<RoutePath> fetchRoute({
    required LatLng from,
    required LatLng to,
  }) async {
    if (!_isValidCoordinate(from) || !_isValidCoordinate(to)) {
      throw const RouteReconstructionException(retryable: false);
    }

    try {
      final response = await _dio.get<Object>(
        '/route/v1/driving/'
        '${from.longitude},${from.latitude};'
        '${to.longitude},${to.latitude}',
        queryParameters: const {
          'overview': 'full',
          'geometries': 'geojson',
          'steps': 'false',
        },
      );

      final data = response.data;
      if (data is! Map) {
        throw const RouteReconstructionException(retryable: false);
      }
      if (data['code'] != 'Ok') {
        throw const RouteReconstructionException(retryable: false);
      }
      final routes = data['routes'];
      if (routes is! List || routes.isEmpty) {
        throw const RouteReconstructionException(retryable: false);
      }

      final route = routes.first;
      if (route is! Map) {
        throw const RouteReconstructionException(retryable: false);
      }
      final distance = route['distance'];
      final geometry = route['geometry'];
      final rawCoordinates =
          geometry is Map ? geometry['coordinates'] : null;
      if (distance is! num ||
          !distance.isFinite ||
          distance <= 0 ||
          rawCoordinates is! List) {
        throw const RouteReconstructionException(retryable: false);
      }

      final coordinates = <LatLng>[];
      for (final pair in rawCoordinates) {
        if (pair is List &&
            pair.length >= 2 &&
            pair[0] is num &&
            pair[1] is num) {
          final coordinate = LatLng(
            (pair[1] as num).toDouble(),
            (pair[0] as num).toDouble(),
          );
          if (_isValidCoordinate(coordinate)) {
            coordinates.add(coordinate);
          }
        }
      }
      if (coordinates.length < 2) {
        throw const RouteReconstructionException(retryable: false);
      }

      return RoutePath(
        coordinates: coordinates,
        distanceMeters: distance.toDouble(),
      );
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      final retryable = error.type != DioExceptionType.badResponse ||
          status == 429 ||
          (status != null && status >= 500);
      throw RouteReconstructionException(retryable: retryable);
    }
  }
}

/// Transformă geometria OSRM în puncte GPS estimate, cu timestamps
/// interpolate uniform între capetele întreruperii.
List<GpsPoint> buildEstimatedPoints({
  required String tripId,
  required TripGap gap,
  required RoutePath path,
  required int startSequence,
  String Function()? generateId,
}) {
  final gapMilliseconds =
      gap.to.recordedAt.difference(gap.from.recordedAt).inMilliseconds;
  if (gapMilliseconds <= 2000 ||
      path.distanceMeters <= 0 ||
      path.coordinates.length < 2) {
    return const [];
  }

  final cumulative = <double>[0];
  for (var index = 1; index < path.coordinates.length; index++) {
    final previous = path.coordinates[index - 1];
    final current = path.coordinates[index];
    cumulative.add(
      cumulative.last +
          haversineMeters(
            previous.latitude,
            previous.longitude,
            current.latitude,
            current.longitude,
          ),
    );
  }
  final geometryLength = cumulative.last;
  if (geometryLength <= 0) {
    return const [];
  }

  final desired = (path.distanceMeters / estimatedPointSpacingMeters).ceil();
  final maxByTime = (gapMilliseconds / 1000).floor() - 1;
  final limit = math.min(maxEstimatedPointsPerGap, maxByTime);
  if (limit < 1) {
    return const [];
  }
  final count = math.max(1, math.min(desired, limit));

  final uuid = const Uuid();
  final newId = generateId ?? uuid.v4;
  final points = <GpsPoint>[];

  for (var index = 1; index <= count; index++) {
    final fraction = index / (count + 1);
    final position = _pointAlong(
      path.coordinates,
      cumulative,
      geometryLength * fraction,
    );
    final recordedAt = gap.from.recordedAt.add(
      Duration(milliseconds: (gapMilliseconds * fraction).round()),
    );
    if (!recordedAt.isAfter(gap.from.recordedAt) ||
        !recordedAt.isBefore(gap.to.recordedAt)) {
      continue;
    }

    points.add(
      GpsPoint(
        id: newId(),
        tripId: tripId,
        latitude: position.latitude,
        longitude: position.longitude,
        recordedAt: recordedAt,
        sequenceNumber: startSequence + points.length,
        isEstimated: true,
      ),
    );
  }
  return points;
}

LatLng _pointAlong(
  List<LatLng> coordinates,
  List<double> cumulative,
  double targetMeters,
) {
  for (var index = 1; index < cumulative.length; index++) {
    if (cumulative[index] >= targetMeters) {
      final span = cumulative[index] - cumulative[index - 1];
      final ratio = span <= 0
          ? 0.0
          : (targetMeters - cumulative[index - 1]) / span;
      final from = coordinates[index - 1];
      final to = coordinates[index];
      return LatLng(
        from.latitude + (to.latitude - from.latitude) * ratio,
        from.longitude + (to.longitude - from.longitude) * ratio,
      );
    }
  }
  return coordinates.last;
}

bool _isValidCoordinate(LatLng coordinate) {
  return coordinate.latitude.isFinite &&
      coordinate.longitude.isFinite &&
      coordinate.latitude >= -90 &&
      coordinate.latitude <= 90 &&
      coordinate.longitude >= -180 &&
      coordinate.longitude <= 180;
}
