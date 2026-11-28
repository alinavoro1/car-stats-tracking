import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_animations/flutter_map_animations.dart';
import 'package:flutter_map_cancellable_tile_provider/flutter_map_cancellable_tile_provider.dart';
import 'package:latlong2/latlong.dart';

import '../models.dart';
import '../trip_stats.dart';

/// Harta traseului în timpul călătoriei active.
class LiveTripMap extends StatefulWidget {
  const LiveTripMap({
    super.key,
    required this.points,
    this.height = 280,
  });

  final List<GpsPoint> points;
  final double height;

  @override
  State<LiveTripMap> createState() => _LiveTripMapState();
}

class _LiveTripMapState extends State<LiveTripMap>
    with TickerProviderStateMixin {
  late final AnimatedMapController _animatedMap = AnimatedMapController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
    curve: Curves.easeInOut,
    cancelPreviousAnimations: true,
  );
  final CancellableNetworkTileProvider _tileProvider =
      CancellableNetworkTileProvider(silenceExceptions: true);
  bool _ready = false;

  @override
  void didUpdateWidget(covariant LiveTripMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_ready || widget.points.isEmpty) {
      return;
    }
    final lastId = widget.points.last.id;
    final previousId =
        oldWidget.points.isEmpty ? null : oldWidget.points.last.id;
    if (lastId == previousId) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_ready) {
        return;
      }
      final last = widget.points.last;
      _animatedMap.centerOnPoint(
        LatLng(last.latitude, last.longitude),
        zoom: _animatedMap.mapController.camera.zoom,
      );
    });
  }

  void _centerOnLast() {
    if (!_ready || widget.points.isEmpty) {
      return;
    }
    final last = widget.points.last;
    _animatedMap.centerOnPoint(
      LatLng(last.latitude, last.longitude),
      zoom: 16,
    );
  }

  @override
  void dispose() {
    _animatedMap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.points.isEmpty) {
      return Container(
        height: widget.height,
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withValues(
            alpha: 0.4,
          ),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.gps_off,
                size: 36,
                color: theme.colorScheme.outline,
              ),
              const SizedBox(height: 8),
              Text(
                'Se așteaptă poziția GPS...',
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ),
        ),
      );
    }

    final coordinates = widget.points
        .map((point) => LatLng(point.latitude, point.longitude))
        .toList(growable: false);
    final segments = buildRouteSegments(widget.points);

    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: SizedBox(
        height: widget.height,
        child: Stack(
          children: [
            Positioned.fill(
              child: FlutterMap(
                mapController: _animatedMap.mapController,
                options: MapOptions(
                  initialCenter: coordinates.last,
                  initialZoom: 16,
                  onMapReady: () => _ready = true,
                  interactionOptions: const InteractionOptions(
                    flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                  ),
                ),
                children: [
                  TileLayer(
                    urlTemplate:
                        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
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
                              strokeWidth: 5,
                              color: segment.isEstimated
                                  ? const Color(0xFFEF6C00)
                                  : theme.colorScheme.primary,
                              pattern: segment.isEstimated
                                  ? StrokePattern.dashed(
                                      segments: const [10, 6],
                                    )
                                  : const StrokePattern.solid(),
                            ),
                          )
                          .toList(growable: false),
                    ),
                  MarkerLayer(
                    markers: [
                      if (coordinates.length > 1)
                        Marker(
                          point: coordinates.first,
                          width: 40,
                          height: 40,
                          child: const _StartMarker(),
                        ),
                      Marker(
                        point: coordinates.last,
                        width: 44,
                        height: 44,
                        child: _CurrentPositionMarker(
                          color: theme.colorScheme.primary,
                          onColor: theme.colorScheme.onPrimary,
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
            Positioned(
              top: 12,
              right: 12,
              child: Material(
                color: theme.colorScheme.surface,
                shape: const CircleBorder(),
                elevation: 2,
                child: IconButton(
                  tooltip: 'Centrează poziția',
                  onPressed: _centerOnLast,
                  icon: Icon(
                    Icons.my_location,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StartMarker extends StatelessWidget {
  const _StartMarker();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Start',
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF2E7D32),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 3),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.2),
              blurRadius: 8,
            ),
          ],
        ),
        child: const Icon(Icons.flag_rounded, color: Colors.white, size: 18),
      ),
    );
  }
}

class _CurrentPositionMarker extends StatelessWidget {
  const _CurrentPositionMarker({
    required this.color,
    required this.onColor,
  });

  final Color color;
  final Color onColor;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Poziția curentă',
      child: Container(
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 3),
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: 0.35),
              blurRadius: 12,
              spreadRadius: 2,
            ),
          ],
        ),
        child: Icon(Icons.navigation_rounded, color: onColor, size: 20),
      ),
    );
  }
}
