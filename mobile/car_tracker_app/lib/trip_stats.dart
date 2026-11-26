import 'dart:math' as math;

import 'models.dart';

/// Raza medie a Pământului, folosită în formula Haversine.
const double earthRadiusMeters = 6371000.0;

/// GPS-07: reguli de filtrare, documentate în documentation/decisions.md.
const double maxGpsAccuracyMeters = 50.0;
const double maxPlausibleSpeedMps = 100.0; // ~360 km/h
const double minMovingDistanceMeters = 5.0;

/// STAT-04: un segment este „în deplasare” dacă viteza implicită este de
/// cel puțin 1 m/s (~3.6 km/h) și distanța depășește zgomotul GPS.
const double movingSpeedThresholdMps = 1.0;

/// Întreruperile de semnal mai lungi nu sunt considerate staționare.
const int maxSegmentGapSeconds = 60;

/// GPS-11: viteza curentă este media deplasării pe ultimele 10 secunde.
/// Astfel nu depinde de `Position.speed`, care poate lipsi sau varia.
const int currentSpeedWindowSeconds = 10;

/// Distanța în metri dintre două coordonate, prin formula Haversine.
double haversineMeters(
  double lat1,
  double lon1,
  double lat2,
  double lon2,
) {
  if (!_isCoordinateValid(lat1, lon1) || !_isCoordinateValid(lat2, lon2)) {
    throw ArgumentError('Coordonate GPS invalide.');
  }

  final dLat = _toRadians(lat2 - lat1);
  final dLon = _toRadians(lon2 - lon1);
  final a = math.pow(math.sin(dLat / 2), 2) +
      math.cos(_toRadians(lat1)) *
          math.cos(_toRadians(lat2)) *
          math.pow(math.sin(dLon / 2), 2);
  return 2 * earthRadiusMeters * math.asin(math.sqrt(a));
}

/// O întrerupere de semnal dintre două puncte GPS măsurate.
class TripGap {
  const TripGap({
    required this.from,
    required this.to,
    required this.hasEstimatedRoute,
  });

  final GpsPoint from;
  final GpsPoint to;
  final bool hasEstimatedRoute;

  int get durationSeconds =>
      to.recordedAt.difference(from.recordedAt).inSeconds;

  /// Distanța în linie dreaptă; folosită doar pentru diagnostic, niciodată
  /// ca distanță parcursă.
  double get directDistanceMeters => haversineMeters(
        from.latitude,
        from.longitude,
        to.latitude,
        to.longitude,
      );
}

/// Un segment de hartă desenat continuu. Segmentele estimate provin din
/// rutarea OSRM, nu din măsurători GPS.
class RouteSegment {
  const RouteSegment({required this.points, required this.isEstimated});

  final List<GpsPoint> points;
  final bool isEstimated;
}

class AnalysisResult {
  const AnalysisResult({
    required this.validPoints,
    required this.invalidPointIds,
    required this.distanceMeters,
    required this.measuredDistanceMeters,
    required this.estimatedDistanceMeters,
    required this.gaps,
    required this.maxSpeedMps,
    required this.movingDurationSeconds,
    required this.stationaryDurationSeconds,
    required this.totalDurationSeconds,
    required this.averageSpeedMps,
    required this.currentSpeedMps,
  });

  final List<GpsPoint> validPoints;
  final List<String> invalidPointIds;
  final double distanceMeters;
  final double measuredDistanceMeters;
  final double estimatedDistanceMeters;
  final List<TripGap> gaps;
  final double maxSpeedMps;
  final int movingDurationSeconds;
  final int stationaryDurationSeconds;
  final int totalDurationSeconds;
  final double averageSpeedMps;

  int get unresolvedGapCount =>
      gaps.where((gap) => !gap.hasEstimatedRoute).length;

  int get unresolvedGapSeconds => gaps
      .where((gap) => !gap.hasEstimatedRoute)
      .fold(0, (total, gap) => total + gap.durationSeconds);

  int get estimatedGapSeconds => gaps
      .where((gap) => gap.hasEstimatedRoute)
      .fold(0, (total, gap) => total + gap.durationSeconds);

  /// Viteza medie doar pe porțiunea reconstruită: distanța estimată
  /// împărțită la timpul cât semnalul a lipsit.
  double get estimatedAverageSpeedMps {
    final seconds = estimatedGapSeconds;
    return seconds > 0 ? estimatedDistanceMeters / seconds : 0;
  }

  /// Viteza pentru afișarea live, din ultimele secunde de deplasare.
  final double currentSpeedMps;
}

/// Calculează distanța și statisticile dintr-o listă de puncte GPS.
/// Punctele invalide sunt raportate separat și nu contribuie la calcule.
AnalysisResult analyzeTrip(
  List<GpsPoint> points, {
  required DateTime startedAt,
  DateTime? endedAt,
}) {
  final ordered = [...points]
    ..sort((a, b) {
      final byTime = a.recordedAt.compareTo(b.recordedAt);
      return byTime != 0
          ? byTime
          : a.sequenceNumber.compareTo(b.sequenceNumber);
    });

  final valid = <GpsPoint>[];
  final invalidIds = <String>[];
  var distanceMeters = 0.0;
  var measuredDistanceMeters = 0.0;
  var estimatedDistanceMeters = 0.0;
  var maxSpeedMps = 0.0;
  var movingSeconds = 0;
  var stationarySeconds = 0;
  GpsPoint? previous;

  for (final point in ordered) {
    if (!_isPointAcceptable(point)) {
      invalidIds.add(point.id);
      continue;
    }

    if (previous != null) {
      final seconds = point.recordedAt
              .difference(previous.recordedAt)
              .inMilliseconds /
          1000.0;
      if (seconds <= 0) {
        // Timestamp duplicat sau ordine cronologică invalidă.
        invalidIds.add(point.id);
        continue;
      }

      final segmentMeters = haversineMeters(
        previous.latitude,
        previous.longitude,
        point.latitude,
        point.longitude,
      );
      final impliedSpeedMps = segmentMeters / seconds;
      if (impliedSpeedMps > maxPlausibleSpeedMps) {
        // Salt GPS nerealist: punctul este exclus.
        invalidIds.add(point.id);
        continue;
      }

      final estimatedSegment =
          previous.isEstimated || point.isEstimated;
      if (!estimatedSegment && seconds > maxSegmentGapSeconds) {
        // TRIP-09: semnalul s-a pierdut și nu există rută reconstruită.
        // Nu adăugăm distanță și nu inventăm timp de deplasare.
        // Întreruperea este raportată în `gaps`.
      } else {
        distanceMeters += segmentMeters;
        if (estimatedSegment) {
          // Distanța estimată intră în total, dar timpul ei NU se amestecă
          // cu timpul măsurat: viteza medie normală rămâne calculată doar
          // din porțiunile GPS, iar golul are viteza lui separată.
          estimatedDistanceMeters += segmentMeters;
        } else if (impliedSpeedMps >= movingSpeedThresholdMps &&
            segmentMeters >= minMovingDistanceMeters) {
          measuredDistanceMeters += segmentMeters;
          movingSeconds += seconds.round();
        } else {
          measuredDistanceMeters += segmentMeters;
          stationarySeconds += seconds.round();
        }
      }
    }

    valid.add(point);
    if (!point.isEstimated) {
      final gpsSpeed = point.speedMps;
      if (gpsSpeed != null && gpsSpeed > maxSpeedMps) {
        maxSpeedMps = gpsSpeed;
      }
    }
    previous = point;
  }

  final gaps = _findGaps(valid);

  final end = endedAt ??
      (valid.isEmpty ? startedAt : valid.last.recordedAt);
  final rawTotalSeconds = end.difference(startedAt).inSeconds;
  final totalSeconds = rawTotalSeconds > 0 ? rawTotalSeconds : 0;
  // Viteza medie se calculează doar din porțiunile măsurate GPS.
  final averageSpeedMps = movingSeconds > 0
      ? measuredDistanceMeters / movingSeconds
      : 0.0;

  return AnalysisResult(
    validPoints: valid,
    invalidPointIds: invalidIds,
    distanceMeters: distanceMeters,
    measuredDistanceMeters: measuredDistanceMeters,
    estimatedDistanceMeters: estimatedDistanceMeters,
    gaps: List.unmodifiable(gaps),
    maxSpeedMps: maxSpeedMps,
    movingDurationSeconds: movingSeconds,
    stationaryDurationSeconds: stationarySeconds,
    totalDurationSeconds: totalSeconds,
    averageSpeedMps: averageSpeedMps,
    currentSpeedMps: _currentSpeedMps(valid),
  );
}

/// Întreruperile dintre punctele măsurate. O întrerupere este considerată
/// reconstruită dacă între capete există puncte estimate acceptate.
List<TripGap> _findGaps(List<GpsPoint> validPoints) {
  final gaps = <TripGap>[];
  final measured =
      validPoints.where((point) => !point.isEstimated).toList(growable: false);

  for (var index = 1; index < measured.length; index++) {
    final from = measured[index - 1];
    final to = measured[index];
    final seconds =
        to.recordedAt.difference(from.recordedAt).inMilliseconds / 1000.0;
    if (seconds <= maxSegmentGapSeconds) {
      continue;
    }
    final hasEstimatedRoute = validPoints.any(
      (point) =>
          point.isEstimated &&
          point.recordedAt.isAfter(from.recordedAt) &&
          point.recordedAt.isBefore(to.recordedAt),
    );
    gaps.add(
      TripGap(from: from, to: to, hasEstimatedRoute: hasEstimatedRoute),
    );
  }
  return gaps;
}

/// Împarte punctele în segmente desenabile. Nu se desenează nicio linie
/// peste o întrerupere rămasă fără rută; segmentele estimate sunt separate
/// pentru a putea fi desenate punctat.
List<RouteSegment> buildRouteSegments(List<GpsPoint> points) {
  final ordered = [...points]
    ..sort((a, b) {
      final byTime = a.recordedAt.compareTo(b.recordedAt);
      return byTime != 0
          ? byTime
          : a.sequenceNumber.compareTo(b.sequenceNumber);
    });

  final segments = <RouteSegment>[];
  var current = <GpsPoint>[];
  var currentEstimated = false;

  void flush() {
    if (current.length >= 2) {
      segments.add(
        RouteSegment(
          points: List.unmodifiable(current),
          isEstimated: currentEstimated,
        ),
      );
    }
    current = [];
  }

  for (final point in ordered) {
    if (current.isEmpty) {
      current.add(point);
      currentEstimated = point.isEstimated;
      continue;
    }

    final previous = current.last;
    final seconds = point.recordedAt
            .difference(previous.recordedAt)
            .inMilliseconds /
        1000.0;
    final unresolvedGap =
        seconds > maxSegmentGapSeconds &&
        !previous.isEstimated &&
        !point.isEstimated;

    if (unresolvedGap) {
      flush();
      current.add(point);
      currentEstimated = point.isEstimated;
    } else if (point.isEstimated != currentEstimated) {
      flush();
      current.add(previous);
      current.add(point);
      currentEstimated = point.isEstimated;
    } else {
      current.add(point);
    }
  }
  flush();
  return segments;
}

double _currentSpeedMps(List<GpsPoint> validPoints) {
  if (validPoints.isEmpty) {
    return 0;
  }

  final last = validPoints.last;
  if (validPoints.length == 1) {
    final reported = last.speedMps;
    if (reported != null && reported.isFinite && reported >= 0) {
      return reported;
    }
    return 0;
  }

  final windowStart = last.recordedAt
      .subtract(const Duration(seconds: currentSpeedWindowSeconds));
  var start = validPoints.length - 2;
  while (start > 0 &&
      validPoints[start - 1].recordedAt.isAfter(windowStart)) {
    start -= 1;
  }

  var distance = 0.0;
  for (var index = start + 1; index < validPoints.length; index++) {
    distance += haversineMeters(
      validPoints[index - 1].latitude,
      validPoints[index - 1].longitude,
      validPoints[index].latitude,
      validPoints[index].longitude,
    );
  }

  final seconds = last.recordedAt
          .difference(validPoints[start].recordedAt)
          .inMilliseconds /
      1000.0;
  if (seconds <= 0) {
    final reported = last.speedMps;
    if (reported != null && reported.isFinite && reported >= 0) {
      return reported;
    }
    return 0;
  }

  final speed = distance / seconds;
  return speed.isFinite && speed >= 0 ? speed : 0;
}

bool _isPointAcceptable(GpsPoint point) {
  if (!_isCoordinateValid(point.latitude, point.longitude)) {
    return false;
  }
  final accuracy = point.accuracyMeters;
  if (accuracy != null &&
      (!accuracy.isFinite || accuracy < 0 || accuracy > maxGpsAccuracyMeters)) {
    return false;
  }
  final speed = point.speedMps;
  if (speed != null &&
      (!speed.isFinite || speed < 0 || speed > maxPlausibleSpeedMps)) {
    return false;
  }
  return true;
}

bool _isCoordinateValid(double latitude, double longitude) {
  return latitude.isFinite &&
      longitude.isFinite &&
      latitude >= -90 &&
      latitude <= 90 &&
      longitude >= -180 &&
      longitude <= 180;
}

double _toRadians(double degrees) => degrees * math.pi / 180.0;
