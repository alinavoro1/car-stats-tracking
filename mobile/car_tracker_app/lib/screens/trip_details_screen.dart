import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_cancellable_tile_provider/flutter_map_cancellable_tile_provider.dart';
import 'package:latlong2/latlong.dart';

import '../models.dart';
import '../place_name_service.dart';
import '../trip_controller.dart';
import '../trip_stats.dart';
import '../ui_format.dart';
import '../widgets/stat_card.dart';

class TripDetailsScreen extends StatefulWidget {
  const TripDetailsScreen({
    super.key,
    required this.controller,
    required this.trip,
    this.remote = false,
  });

  final TripController controller;
  final Trip trip;

  /// Când este true, punctele se încarcă din endpointul de admin.
  final bool remote;

  @override
  State<TripDetailsScreen> createState() => _TripDetailsScreenState();
}

class _TripDetailsScreenState extends State<TripDetailsScreen> {
  late Future<_DetailsData> _details;

  @override
  void initState() {
    super.initState();
    _details = _load();
  }

  Future<_DetailsData> _load() async {
    final points = widget.remote
        ? await widget.controller.api.fetchAdminTripPoints(widget.trip.id)
        : await widget.controller.loadPoints(widget.trip.id);
    final analysis = analyzeTrip(
      points,
      startedAt: widget.trip.startedAt,
      endedAt: widget.trip.endedAt,
    );

    var startPlace = widget.trip.startPlace;
    var endPlace = widget.trip.endPlace;
    if ((startPlace == null || endPlace == null) &&
        analysis.validPoints.isNotEmpty) {
      final places = await PlaceNameService()
          .placesForPoints(analysis.validPoints);
      startPlace ??= places.startPlace;
      endPlace ??= places.endPlace;
      if (!widget.remote && !places.isEmpty) {
        await widget.controller.updateTripPlaces(
          widget.trip,
          startPlace: places.startPlace,
          endPlace: places.endPlace,
        );
      }
    }

    return _DetailsData(
      points: points,
      analysis: analysis,
      startPlace: startPlace,
      endPlace: endPlace,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final trip = widget.trip;
    return Scaffold(
      appBar: AppBar(title: const Text('Detalii călătorie')),
      body: FutureBuilder<_DetailsData>(
        future: _details,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Detaliile nu au putut fi încărcate.',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            );
          }

          final data = snapshot.data!;
          final analysis = data.analysis;
          final points = analysis.validPoints;

          final width = MediaQuery.sizeOf(context).width;
          final horizontalPadding = width > 860 ? (width - 820) / 2 : 16.0;

          return ListView(
            padding: EdgeInsets.symmetric(
              horizontal: horizontalPadding,
              vertical: 16,
            ),
            children: [
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.schedule),
                  title: Text(formatDateTime(trip.startedAt)),
                  subtitle: Text(
                    trip.endedAt == null
                        ? 'Fără oră de finalizare'
                        : 'Până la ${formatDateTime(trip.endedAt!)}',
                  ),
                ),
              ),
              if (data.startPlace != null || data.endPlace != null) ...[
                const SizedBox(height: 8),
                Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    leading: const Icon(Icons.alt_route),
                    title: Text(
                      'De la: ${data.startPlace ?? 'Localitate necunoscută'}',
                    ),
                    subtitle: Text(
                      'Până la: ${data.endPlace ?? 'Localitate necunoscută'}',
                    ),
                  ),
                ),
              ],
              if (widget.remote && trip.ownerEmail.isNotEmpty) ...[
                const SizedBox(height: 8),
                Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    leading: const Icon(Icons.person_outline),
                    title: const Text('Proprietar'),
                    subtitle: Text(trip.ownerEmail),
                  ),
                ),
              ],
              if (trip.status == TripStatus.cancelled) ...[
                const SizedBox(height: 8),
                Text(
                  'Călătorie anulată – exclusă din statistici.',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ],
              if (trip.syncState == SyncState.failed &&
                  trip.syncError != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Sincronizare eșuată: ${trip.syncError}',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ],
              const SizedBox(height: 16),
              LayoutBuilder(
                builder: (context, constraints) {
                  final columns = constraints.maxWidth >= 680 ? 3 : 2;
                  return GridView(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisExtent: 112,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                    ),
                    children: [
                  StatCard(
                    label: 'Distanță',
                    value: formatDistance(analysis.distanceMeters),
                    icon: Icons.route,
                  ),
                  StatCard(
                    label: 'Durată totală',
                    value: formatDuration(analysis.totalDurationSeconds),
                    icon: Icons.timer_outlined,
                  ),
                  StatCard(
                    label: analysis.estimatedDistanceMeters > 0
                        ? 'Timp de deplasare (măsurat)'
                        : 'Timp de deplasare',
                    value: formatDuration(analysis.movingDurationSeconds),
                    icon: Icons.directions_car,
                  ),
                  StatCard(
                    label: 'Staționare estimată',
                    value: formatDuration(analysis.stationaryDurationSeconds),
                    icon: Icons.pause_circle_outline,
                  ),
                  StatCard(
                    label: analysis.estimatedDistanceMeters > 0
                        ? 'Viteză medie (măsurat)'
                        : 'Viteză medie',
                    value: formatSpeed(analysis.averageSpeedMps),
                    icon: Icons.speed,
                  ),
                  StatCard(
                    label: 'Viteză maximă',
                    value: formatSpeed(analysis.maxSpeedMps),
                    icon: Icons.trending_up,
                  ),
                    ],
                  );
                },
              ),
              if (analysis.estimatedDistanceMeters > 0 ||
                  analysis.unresolvedGapCount > 0) ...[
                const SizedBox(height: 16),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.alt_route,
                              size: 20,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Semnal GPS întrerupt',
                              style: theme.textTheme.titleSmall,
                            ),
                          ],
                        ),
                        if (analysis.estimatedDistanceMeters > 0) ...[
                          const SizedBox(height: 8),
                          Text(
                            '${formatDistance(analysis.estimatedDistanceMeters)} '
                            'din traseu sunt estimați cu ruta rutieră '
                            'reală (OSRM), pentru perioada fără semnal.',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                        if (analysis.estimatedDistanceMeters > 0 &&
                            analysis.estimatedGapSeconds > 0) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Durată fără semnal: '
                            '${formatDuration(analysis.estimatedGapSeconds)} '
                            '• viteză medie estimată: '
                            '${formatSpeed(analysis.estimatedAverageSpeedMps)}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                        if (analysis.unresolvedGapCount > 0) ...[
                          const SizedBox(height: 8),
                          Text(
                            '${analysis.unresolvedGapCount} '
                            'întreruperi nu au putut fi reconstruite. '
                            'Traseul nu este desenat peste ele.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.error,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Text('Traseu', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              if (points.isEmpty)
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'Nu există puncte GPS valide pentru acest traseu.',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                )
              else
                _TripMap(points: points),
              if (analysis.estimatedDistanceMeters > 0) ...[
                const SizedBox(height: 8),
                const _RouteLegend(),
              ],
              const SizedBox(height: 12),
              Text(_pointsSummary(points, data.points.length),
                  style: theme.textTheme.bodySmall),
              const SizedBox(height: 4),
              Text(
                analysis.estimatedDistanceMeters > 0
                    ? 'Viteza medie se calculează doar din porțiunile '
                        'măsurate GPS. Porțiunea estimată are durata și '
                        'viteza ei medie, afișate separat.'
                    : 'Viteza medie este calculată ca distanța parcursă '
                        'împărțită la timpul efectiv de deplasare.',
                style: theme.textTheme.bodySmall,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DetailsData {
  const _DetailsData({
    required this.points,
    required this.analysis,
    required this.startPlace,
    required this.endPlace,
  });

  final List<GpsPoint> points;
  final AnalysisResult analysis;
  final String? startPlace;
  final String? endPlace;
}

String _pointsSummary(List<GpsPoint> validPoints, int storedCount) {
  final estimated = validPoints.where((point) => point.isEstimated).length;
  final measured = validPoints.length - estimated;
  if (estimated == 0) {
    return '${validPoints.length} puncte GPS valide din $storedCount salvate.';
  }
  return '$measured puncte GPS măsurate, $estimated puncte estimate, '
      'din $storedCount salvate.';
}

class _RouteLegend extends StatelessWidget {
  const _RouteLegend();

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    return Wrap(
      spacing: 18,
      runSpacing: 6,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 24,
              height: 4,
              color: Colors.blue.shade700,
            ),
            const SizedBox(width: 6),
            Text('Măsurat', style: style),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var index = 0; index < 3; index++) ...[
              if (index > 0) const SizedBox(width: 3),
              Container(
                width: 6,
                height: 4,
                color: const Color(0xFFEF6C00),
              ),
            ],
            const SizedBox(width: 6),
            Text('Estimat (OSRM)', style: style),
          ],
        ),
      ],
    );
  }
}

class _TripMap extends StatefulWidget {
  const _TripMap({required this.points});

  final List<GpsPoint> points;

  @override
  State<_TripMap> createState() => _TripMapState();
}

class _TripMapState extends State<_TripMap> {
  final CancellableNetworkTileProvider _tileProvider =
      CancellableNetworkTileProvider(silenceExceptions: true);

  @override
  Widget build(BuildContext context) {
    final points = widget.points;
    final coordinates = points
        .map((point) => LatLng(point.latitude, point.longitude))
        .toList(growable: false);
    final segments = buildRouteSegments(points);

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        height: 300,
        child: FlutterMap(
          options: MapOptions(
            initialCameraFit: CameraFit.coordinates(
              coordinates: coordinates,
              padding: const EdgeInsets.all(36),
              maxZoom: 16,
            ),
            interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
            ),
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.example.car_tracker_app',
              tileProvider: _tileProvider,
            ),
            if (segments.isNotEmpty)
              PolylineLayer(
                polylines: segments
                    .map(
                      (segment) => Polyline(
                        points: segment.points
                            .map(
                              (point) => LatLng(
                                point.latitude,
                                point.longitude,
                              ),
                            )
                            .toList(growable: false),
                        strokeWidth: 4,
                        color: segment.isEstimated
                            ? const Color(0xFFEF6C00)
                            : Colors.blue.shade700,
                        pattern: segment.isEstimated
                            ? StrokePattern.dashed(segments: const [10, 6])
                            : const StrokePattern.solid(),
                      ),
                    )
                    .toList(growable: false),
              ),
            MarkerLayer(
              markers: [
                Marker(
                  point: coordinates.first,
                  width: 36,
                  height: 36,
                  child: const Icon(
                    Icons.trip_origin,
                    color: Colors.green,
                    size: 30,
                    semanticLabel: 'Start',
                  ),
                ),
                if (coordinates.length > 1)
                  Marker(
                    point: coordinates.last,
                    width: 36,
                    height: 36,
                    child: const Icon(
                      Icons.location_on,
                      color: Colors.red,
                      size: 32,
                      semanticLabel: 'Sosire',
                    ),
                  ),
              ],
            ),
            const SimpleAttributionWidget(
              source: Text('OpenStreetMap contributors'),
            ),
          ],
        ),
      ),
    );
  }
}
