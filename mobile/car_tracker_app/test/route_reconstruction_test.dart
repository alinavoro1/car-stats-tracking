import 'package:car_tracker_app/models.dart';
import 'package:car_tracker_app/route_reconstruction.dart';
import 'package:car_tracker_app/trip_stats.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

GpsPoint measuredPoint(int sequence, DateTime recordedAt) {
  return GpsPoint(
    id: 'gps-$sequence',
    tripId: 'trip-1',
    latitude: 44.0,
    longitude: 26.0 + sequence * 0.003,
    recordedAt: recordedAt,
    sequenceNumber: sequence,
  );
}

void main() {
  final start = DateTime.utc(2026, 1, 1, 12);

  test('punctele estimate sunt marcate, ordonate și interpolate în timp', () {
    final from = measuredPoint(0, start);
    final to = measuredPoint(1, start.add(const Duration(minutes: 2)));
    final gap = TripGap(from: from, to: to, hasEstimatedRoute: false);
    final path = RoutePath(
      coordinates: const [
        LatLng(44.0, 26.0),
        LatLng(44.0, 26.003),
        LatLng(44.0, 26.006),
      ],
      distanceMeters: 600,
    );

    var counter = 0;
    final points = buildEstimatedPoints(
      tripId: 'trip-1',
      gap: gap,
      path: path,
      startSequence: 10,
      generateId: () => 'estimated-${counter++}',
    );

    expect(points, isNotEmpty);
    expect(points.every((point) => point.isEstimated), isTrue);
    expect(points.every((point) => point.speedMps == null), isTrue);
    expect(
      points.map((point) => point.sequenceNumber),
      List.generate(points.length, (index) => 10 + index),
    );

    for (final point in points) {
      expect(point.recordedAt.isAfter(from.recordedAt), isTrue);
      expect(point.recordedAt.isBefore(to.recordedAt), isTrue);
      expect(point.longitude, inInclusiveRange(26.0, 26.006));
    }
  });

  test('o întrerupere prea scurtă nu produce puncte estimate', () {
    final from = measuredPoint(0, start);
    final to = measuredPoint(1, start.add(const Duration(seconds: 1)));
    final gap = TripGap(from: from, to: to, hasEstimatedRoute: false);

    expect(
      buildEstimatedPoints(
        tripId: 'trip-1',
        gap: gap,
        path: const RoutePath(
          coordinates: [LatLng(44.0, 26.0), LatLng(44.0, 26.003)],
          distanceMeters: 300,
        ),
        startSequence: 0,
      ),
      isEmpty,
    );
  });
}
