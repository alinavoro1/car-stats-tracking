import 'dart:async';
import 'dart:math' as math;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:uuid/uuid.dart';

import 'api_client.dart';
import 'database.dart';
import 'location_service.dart';
import 'models.dart';
import 'route_reconstruction.dart';
import 'tracking_service.dart';
import 'trip_stats.dart';

class TripStartError {
  const TripStartError(
    this.message, {
    this.openLocationSettings = false,
    this.openAppSettings = false,
  });

  final String message;
  final bool openLocationSettings;
  final bool openAppSettings;
}

/// Starea aplicației și ciclul de viață al călătoriei active.
class TripController extends ChangeNotifier {
  TripController({
    required this.db,
    required this.api,
    required this.ownerEmail,
    this.background = false,
    LocationService? locationService,
    RouteReconstructionService? routeService,
  })  : locationService = locationService ??
            LocationService(
              useForegroundNotification: !background,
            ),
        routeService = routeService ?? RouteReconstructionService() {
    _connectivitySubscription =
        Connectivity().onConnectivityChanged.listen((results) {
      final online = results.any((result) => result != ConnectivityResult.none);
      if (online) {
        unawaited(_retryRoutesAndSync());
      }
    });
  }

  final AppDatabase db;
  final ApiClient api;
  final String ownerEmail;
  final bool background;
  final LocationService locationService;
  final RouteReconstructionService routeService;

  final _uuid = const Uuid();
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  StreamSubscription<Position>? _positionSub;
  Future<void> _writeQueue = Future.value();
  Timer? _pollTimer;
  bool _pollingBusy = false;
  int _serviceCheckFailures = 0;

  Trip? _activeTrip;
  List<GpsPoint> _activePoints = [];
  AnalysisResult? _liveAnalysis;
  List<Trip> _history = [];
  List<Trip> _completedTrips = [];
  int _nextSequence = 0;

  bool _tracking = false;
  bool _starting = false;
  bool _finishing = false;
  bool _syncAllInProgress = false;
  bool _reconstructing = false;
  bool _disposed = false;
  final Set<String> _syncingTripIds = {};

  String? _gpsError;
  Position? _lastGpsSample;

  Trip? get activeTrip => _activeTrip;
  List<GpsPoint> get activePoints => List.unmodifiable(_activePoints);
  AnalysisResult? get liveAnalysis => _liveAnalysis;
  List<Trip> get historyTrips => List.unmodifiable(_history);
  List<Trip> get completedTrips => List.unmodifiable(_completedTrips);
  bool get isTracking => _tracking;
  String? get gpsError => _gpsError;
  Position? get lastGpsSample => _lastGpsSample;

  double get totalDistanceMeters => _completedTrips.fold(
        0,
        (total, trip) => total + trip.distanceMeters,
      );

  Trip? get lastTrip =>
      _completedTrips.isEmpty ? null : _completedTrips.first;

  List<Trip> get unsyncedTrips => _completedTrips
      .where((trip) => trip.syncState != SyncState.synced)
      .toList();

  Future<void> initialize() async {
    // Călătoriile create înainte de autentificare aparțin primului cont.
    await db.claimUnownedTrips(ownerEmail);
    final active = await db.getActiveTrip(ownerEmail);
    if (active != null) {
      _activeTrip = active;
      _activePoints = await db.getPoints(active.id);
      _nextSequence =
          _activePoints.isEmpty ? 0 : _activePoints.last.sequenceNumber + 1;
      _liveAnalysis = analyzeTrip(_activePoints, startedAt: active.startedAt);
    }

    if (background) {
      await refreshHistory();
      if (_activeTrip != null) {
        final problem = await resumeTracking();
        if (problem != null) {
          _gpsError = problem.message;
          _notify();
        }
      }
      return;
    }

    final serviceRunning = await TrackingService.isRunning;
    if (_activeTrip != null && serviceRunning) {
      // Tracking-ul rulează în serviciul de fundal; UI-ul doar observă.
      _tracking = true;
      _startPolling();
    } else if (_activeTrip == null && serviceRunning) {
      // Serviciu rămas fără călătorie activă.
      await TrackingService.stop();
    }
    await refreshHistory();
    unawaited(_retryRoutesAndSync());
  }

  Future<void> refreshHistory() async {
    final trips = await db.getTrips(ownerEmail);
    _history = trips
        .where((trip) => trip.status != TripStatus.active)
        .toList(growable: false);
    _completedTrips = trips
        .where((trip) => trip.status == TripStatus.completed)
        .toList(growable: false);
    _notify();
  }

  Future<TripStartError?> startTrip() async {
    if (background) {
      return const TripStartError(
        'Pornirea călătoriei se face din aplicație.',
      );
    }
    if (_starting || _activeTrip != null) {
      return const TripStartError('Există deja o călătorie activă.');
    }
    _starting = true;
    try {
      final problem = await _checkTrackingReady();
      if (problem != null) {
        return problem;
      }
      if (!await _requestNotificationPermission()) {
        return const TripStartError(
          'Permite notificările: ele sunt necesare pentru tracking-ul '
          'din fundal și pentru butonul de oprire.',
          openAppSettings: true,
        );
      }
      await TrackingService.ensureBatteryOptimization();

      final trip = Trip(
        id: _uuid.v4(),
        startedAt: DateTime.now().toUtc(),
        ownerEmail: ownerEmail,
        status: TripStatus.active,
      );
      await db.insertTrip(trip);

      final started = await TrackingService.start(trip);
      if (!started) {
        await db.deleteTrip(trip.id);
        return const TripStartError(
          'Serviciul de tracking nu a pornit. Încearcă din nou.',
        );
      }

      _activeTrip = trip;
      _activePoints = [];
      _nextSequence = 0;
      _gpsError = null;
      _liveAnalysis = analyzeTrip(const [], startedAt: trip.startedAt);
      _tracking = true;
      _startPolling();
      _notify();
      return null;
    } finally {
      _starting = false;
    }
  }

  /// Continuă o călătorie rămasă activă după închiderea aplicației.
  Future<TripStartError?> resumeTracking() async {
    if (_activeTrip == null) {
      return const TripStartError('Nu există o călătorie activă.');
    }

    if (background) {
      if (_positionSub != null) {
        return null;
      }
      _gpsError = null;
      _startStream();
      _notify();
      return null;
    }

    if (await TrackingService.isRunning) {
      _gpsError = null;
      _tracking = true;
      _startPolling();
      _notify();
      return null;
    }

    final problem = await _checkTrackingReady();
    if (problem != null) {
      return problem;
    }
    if (!await _requestNotificationPermission()) {
      return const TripStartError(
        'Permite notificările pentru a putea continua tracking-ul '
        'din fundal.',
        openAppSettings: true,
      );
    }
    await TrackingService.ensureBatteryOptimization();

    final started = await TrackingService.start(_activeTrip!);
    if (!started) {
      return const TripStartError(
        'Serviciul de tracking nu a pornit. Încearcă din nou.',
      );
    }

    _gpsError = null;
    _tracking = true;
    _startPolling();
    _notify();
    return null;
  }

  Future<TripStartError?> _checkTrackingReady() async {
    if (!await locationService.isLocationServiceEnabled()) {
      return const TripStartError(
        'Serviciul de localizare este oprit. Activează GPS-ul telefonului.',
        openLocationSettings: true,
      );
    }

    var permission = await locationService.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await locationService.requestPermission();
    }
    if (permission == LocationPermission.deniedForever) {
      return const TripStartError(
        'Permisiunea de localizare este refuzată permanent. '
        'Permite accesul din setările aplicației.',
        openAppSettings: true,
      );
    }
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      return const TripStartError(
        'Permisiunea de localizare este necesară pentru înregistrare.',
      );
    }
    return null;
  }

  Future<bool> _requestNotificationPermission() async {
    try {
      final status = await Permission.notification.request();
      return status.isGranted;
    } catch (_) {
      // Platformele mai vechi nu au permisiune separată de notificări.
      return true;
    }
  }

  void _startStream() {
    if (_positionSub != null) {
      return;
    }
    _tracking = true;
    _positionSub = locationService.positionStream().listen(
      _onPosition,
      onError: (Object error) {
        _positionSub = null;
        _tracking = false;
        _gpsError =
            'Fluxul GPS s-a oprit. Verifică permisiunile și serviciul de localizare.';
        _notify();
      },
      onDone: () {
        _positionSub = null;
        _tracking = false;
        _notify();
      },
    );
  }

  void _onPosition(Position position) {
    final trip = _activeTrip;
    if (trip == null) {
      return;
    }

    final point = GpsPoint(
      id: _uuid.v4(),
      tripId: trip.id,
      latitude: position.latitude,
      longitude: position.longitude,
      speedMps: position.hasSpeed &&
              position.speed.isFinite &&
              position.speed >= 0
          ? position.speed
          : null,
      accuracyMeters: position.hasAccuracy &&
              position.accuracy.isFinite &&
              position.accuracy >= 0
          ? position.accuracy
          : null,
      altitudeMeters:
          position.hasAltitude && position.altitude.isFinite
              ? position.altitude
              : null,
      recordedAt: position.timestamp.toUtc(),
      sequenceNumber: _nextSequence,
    );
    _nextSequence += 1;
    _activePoints = [..._activePoints, point];
    _liveAnalysis = analyzeTrip(_activePoints, startedAt: trip.startedAt);
    _notify();

    // Scrierea imediată în SQLite (OFF-03), serializată pentru a evita
    // două inserări simultane cu aceeași secvență.
    _writeQueue = _writeQueue.then((_) async {
      try {
        await db.insertPoint(point);
      } catch (_) {
        _gpsError = 'Punctul GPS nu a putut fi salvat local.';
        _notify();
      }
    });
  }

  Future<String?> stopTrip({bool waitForRoute = false}) async {
    if (_finishing) {
      return null;
    }
    final trip = _activeTrip;
    if (trip == null) {
      return 'Nu există o călătorie activă.';
    }

    if (!background && await TrackingService.isRunning) {
      return _stopBackgroundTrip(trip);
    }

    _finishing = true;
    try {
      await _endStream();
      await _writeQueue;

      final points = await db.getPoints(trip.id);
      final endedAt = DateTime.now().toUtc();
      final analysis = analyzeTrip(
        points,
        startedAt: trip.startedAt,
        endedAt: endedAt,
      );
      await db.markPointsInvalid(analysis.invalidPointIds);

      final completed = trip.complete(
        endedAt: endedAt,
        distanceMeters: analysis.distanceMeters,
        averageSpeedMps: analysis.averageSpeedMps,
        maxSpeedMps: analysis.maxSpeedMps,
        movingDurationSeconds: analysis.movingDurationSeconds,
        totalDurationSeconds: analysis.totalDurationSeconds,
        routePending: analysis.gaps.any(_isReconstructableGap),
      );
      await db.updateTrip(completed);

      await _clearActiveState();
      if (waitForRoute) {
        await _reconstructAndSync(completed);
      } else {
        unawaited(_reconstructAndSync(completed));
      }
      return null;
    } finally {
      _finishing = false;
    }
  }

  /// Oprirea din UI când tracking-ul rulează în serviciul de fundal.
  Future<String?> _stopBackgroundTrip(Trip trip) async {
    _finishing = true;
    try {
      TrackingService.sendCommand('stop');
      final completed = await _waitForTripEnd(trip.id);
      if (completed == null) {
        return 'Călătoria nu s-a putut finaliza. Deschide aplicația și '
            'încearcă din nou.';
      }
      await _clearActiveState();
      return null;
    } finally {
      _finishing = false;
    }
  }

  Future<Trip?> _waitForTripEnd(String tripId) async {
    for (var attempt = 0; attempt < 240; attempt++) {
      final trip = await db.getTrip(tripId);
      if (trip == null) {
        return null;
      }
      if (trip.status != TripStatus.active) {
        return trip;
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    return null;
  }

  bool _isReconstructableGap(TripGap gap) {
    return gap.durationSeconds > maxSegmentGapSeconds &&
        gap.durationSeconds <= maxReconstructableGapSeconds &&
        gap.directDistanceMeters >= minReconstructableGapMeters;
  }

  Future<void> _reconstructAndSync(Trip trip) async {
    final updated = await _reconstructTripGaps(trip);
    await _syncTrip(updated ?? trip);
  }

  /// Înlocuiește golurile de semnal cu ruta rutieră reală. Eșecurile de
  /// rețea lasă `routePending = true` pentru o reîncercare ulterioară;
  /// lipsa unei rute nu blochează sincronizarea măsurătorilor.
  Future<Trip?> _reconstructTripGaps(Trip trip) async {
    if (_reconstructing) {
      return null;
    }
    _reconstructing = true;
    try {
      final points = await db.getPoints(trip.id);
      final analysis = analyzeTrip(
        points,
        startedAt: trip.startedAt,
        endedAt: trip.endedAt,
      );
      final pendingGaps = analysis.gaps
          .where(
            (gap) => !gap.hasEstimatedRoute && _isReconstructableGap(gap),
          )
          .toList(growable: false);

      if (pendingGaps.isEmpty) {
        if (!trip.routePending) {
          return null;
        }
        return await _storeReconstructedTrip(
          trip,
          analysis,
          routePending: false,
        );
      }

      final gapsToTry = pendingGaps
          .take(maxGapsPerReconstructionRun)
          .toList(growable: false);
      var nextSequence = points.isEmpty
          ? 0
          : points
                  .map((point) => point.sequenceNumber)
                  .reduce(math.max) +
              1;
      var inserted = false;
      var retryableFailure = false;

      for (final gap in gapsToTry) {
        try {
          final path = await routeService.fetchRoute(
            from: LatLng(gap.from.latitude, gap.from.longitude),
            to: LatLng(gap.to.latitude, gap.to.longitude),
          );
          // O rută care ar implica peste 360 km/h nu este credibilă pentru
          // o mașină; o lăsăm ca gol, fără puncte care ar fi respinse.
          final routeSpeed =
              path.distanceMeters / gap.durationSeconds;
          if (routeSpeed > maxPlausibleSpeedMps) {
            continue;
          }
          final estimated = buildEstimatedPoints(
            tripId: trip.id,
            gap: gap,
            path: path,
            startSequence: nextSequence,
          );
          if (estimated.isEmpty) {
            continue;
          }
          await db.insertPoints(estimated);
          nextSequence += estimated.length;
          inserted = true;
        } on RouteReconstructionException catch (error) {
          if (error.retryable) {
            retryableFailure = true;
          }
        } catch (_) {
          retryableFailure = true;
        }
      }

      final refreshedPoints = inserted ? await db.getPoints(trip.id) : points;
      final refreshed = analyzeTrip(
        refreshedPoints,
        startedAt: trip.startedAt,
        endedAt: trip.endedAt,
      );
      final keepPending =
          retryableFailure || pendingGaps.length > gapsToTry.length;

      return await _storeReconstructedTrip(
        trip,
        refreshed,
        routePending: keepPending,
      );
    } finally {
      _reconstructing = false;
    }
  }

  /// OFF-09: reîncearcă rutele rămase în așteptare, apoi trimite la
  /// server călătoriile modificate și celelalte sincronizări restante.
  Future<void> _retryRoutesAndSync() async {
    // Cât timp serviciul de fundal rulează, el se ocupă de sync.
    if (!background && await TrackingService.isRunning) {
      return;
    }
    await _reconstructPendingRoutes();
    await syncPendingTrips();
  }

  Future<void> _reconstructPendingRoutes() async {
    final trips = await db.getTripsPendingRoute(ownerEmail);
    for (final trip in trips) {
      if (_disposed) {
        return;
      }
      await _reconstructTripGaps(trip);
    }
  }

  Future<Trip> _storeReconstructedTrip(
    Trip trip,
    AnalysisResult analysis, {
    required bool routePending,
  }) async {
    final updated = trip.withReconstructedStats(
      distanceMeters: analysis.distanceMeters,
      averageSpeedMps: analysis.averageSpeedMps,
      maxSpeedMps: analysis.maxSpeedMps,
      movingDurationSeconds: analysis.movingDurationSeconds,
      totalDurationSeconds: analysis.totalDurationSeconds,
      routePending: routePending,
    );
    await db.updateTrip(updated);
    _replaceHistoryTrip(updated);
    _notify();
    return updated;
  }

  Future<String?> cancelTrip() async {
    if (_finishing) {
      return null;
    }
    final trip = _activeTrip;
    if (trip == null) {
      return 'Nu există o călătorie activă.';
    }

    if (!background && await TrackingService.isRunning) {
      _finishing = true;
      try {
        TrackingService.sendCommand('cancel');
        final ended = await _waitForTripEnd(trip.id);
        if (ended == null) {
          return 'Călătoria nu a putut fi anulată.';
        }
        await _clearActiveState();
        return null;
      } finally {
        _finishing = false;
      }
    }

    _finishing = true;
    try {
      await _endStream();
      await _writeQueue;
      await db.updateTrip(
        trip.withStatus(TripStatus.cancelled, endedAt: DateTime.now().toUtc()),
      );
      await _clearActiveState();
      return null;
    } finally {
      _finishing = false;
    }
  }

  Future<void> _endStream() async {
    final subscription = _positionSub;
    _positionSub = null;
    _tracking = false;
    await subscription?.cancel();
  }

  void _startPolling() {
    if (background) {
      return;
    }
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      unawaited(_refreshActiveFromDb());
    });
  }

  /// UI-ul citește punctele scrise de serviciul de fundal.
  Future<void> _refreshActiveFromDb() async {
    if (_pollingBusy || _disposed) {
      return;
    }
    _pollingBusy = true;
    try {
      final active = await db.getActiveTrip(ownerEmail);
      if (active == null) {
        if (_activeTrip != null || _tracking) {
          await _clearActiveState();
        }
        return;
      }

      if (!await TrackingService.isRunning) {
        _serviceCheckFailures++;
        // La pornire serviciul poate fi încă în tranziție; așteptăm 3 cicluri.
        if (_serviceCheckFailures < 3) {
          return;
        }
        _tracking = false;
        _pollTimer?.cancel();
        _pollTimer = null;
        _gpsError =
            'Tracking-ul de fundal s-a oprit. Poți relua înregistrarea.';
        _notify();
        return;
      }
      _serviceCheckFailures = 0;

      _activeTrip = active;
      _activePoints = await db.getPoints(active.id);
      _liveAnalysis = analyzeTrip(_activePoints, startedAt: active.startedAt);
      _tracking = true;
      _notify();
    } finally {
      _pollingBusy = false;
    }
  }

  Future<void> _clearActiveState() async {
    _pollTimer?.cancel();
    _pollTimer = null;
    _activeTrip = null;
    _activePoints = [];
    _liveAnalysis = null;
    _tracking = false;
    _gpsError = null;
    _notify();
    await refreshHistory();
  }

  Future<List<GpsPoint>> loadPoints(String tripId) => db.getPoints(tripId);

  Future<Trip?> loadTrip(String tripId) async {
    final trip = await db.getTrip(tripId);
    if (trip == null || trip.ownerEmail != ownerEmail) {
      return null;
    }
    return trip;
  }

  Future<Trip> updateTripPlaces(
    Trip trip, {
    String? startPlace,
    String? endPlace,
  }) async {
    final updated = trip.withPlaces(
      startPlace: startPlace,
      endPlace: endPlace,
    );
    await db.updateTrip(updated);
    _replaceHistoryTrip(updated);
    _notify();
    return updated;
  }

  Future<String?> syncTrip(Trip trip) async {
    if (trip.status != TripStatus.completed) {
      return 'Doar călătoriile finalizate pot fi sincronizate.';
    }
    return _syncTrip(trip);
  }

  Future<String?> _syncTrip(Trip trip) async {
    if (_syncingTripIds.contains(trip.id)) {
      return null;
    }
    _syncingTripIds.add(trip.id);
    try {
      final points = await db.getPoints(trip.id);
      final validPoints =
          points.where((point) => point.isValid).toList(growable: false);

      await db.updateSyncState(trip.id, SyncState.syncing);
      _replaceHistoryTrip(trip.withSyncState(SyncState.syncing));
      _notify();

      await api.syncTrip(trip, validPoints);

      await db.updateSyncState(trip.id, SyncState.synced);
      _replaceHistoryTrip(trip.withSyncState(SyncState.synced));
      _notify();
      return null;
    } on ApiException catch (error) {
      await _markSyncFailed(trip, error.message);
      return error.message;
    } catch (_) {
      await _markSyncFailed(trip, 'Sincronizarea a eșuat.');
      return 'Sincronizarea a eșuat.';
    } finally {
      _syncingTripIds.remove(trip.id);
    }
  }

  Future<void> _markSyncFailed(Trip trip, String message) async {
    await db.updateSyncState(trip.id, SyncState.failed, error: message);
    _replaceHistoryTrip(trip.withSyncState(SyncState.failed, error: message));
    _notify();
  }

  Future<String?> syncPendingTrips() async {
    if (_syncAllInProgress) {
      return null;
    }
    final pending = await db.getPendingSyncTrips(ownerEmail);
    if (pending.isEmpty) {
      return null;
    }

    _syncAllInProgress = true;
    String? lastError;
    try {
      for (final trip in pending) {
        final error = await _syncTrip(trip);
        if (error != null) {
          lastError = error;
        }
      }
    } finally {
      _syncAllInProgress = false;
    }
    return lastError;
  }

  void _replaceHistoryTrip(Trip updated) {
    _history = _history
        .map((trip) => trip.id == updated.id ? updated : trip)
        .toList(growable: false);
    _completedTrips = _completedTrips
        .map((trip) => trip.id == updated.id ? updated : trip)
        .toList(growable: false);
  }

  Future<String?> checkBackend() async {
    try {
      await api.checkHealth();
      return null;
    } on ApiException catch (error) {
      return error.message;
    }
  }

  /// GPS-03: verifică o singură poziție, pentru diagnostic.
  Future<String?> checkGps() async {
    if (!await locationService.isLocationServiceEnabled()) {
      return 'Serviciul de localizare este oprit.';
    }
    var permission = await locationService.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await locationService.requestPermission();
    }
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      return 'Permisiunea de localizare nu este acordată.';
    }

    final position = await locationService.getCurrentPosition();
    if (position == null) {
      return 'Poziția curentă nu a putut fi obținută.';
    }
    _lastGpsSample = position;
    _notify();
    return null;
  }

  Future<bool> openAppSettings() => locationService.openAppSettings();

  Future<bool> openLocationSettings() =>
      locationService.openLocationSettings();

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _pollTimer?.cancel();
    _pollTimer = null;
    final connectivity = _connectivitySubscription;
    final position = _positionSub;
    _connectivitySubscription = null;
    _positionSub = null;
    if (connectivity != null) {
      unawaited(connectivity.cancel());
    }
    if (position != null) {
      unawaited(position.cancel());
    }
    super.dispose();
  }
}
