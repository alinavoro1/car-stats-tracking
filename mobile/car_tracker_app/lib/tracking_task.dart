import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'api_client.dart';
import 'app_notifications.dart';
import 'database.dart';
import 'location_service.dart';
import 'place_name_service.dart';
import 'token_storage.dart';
import 'trip_controller.dart';
import 'ui_format.dart';

/// Callback-ul executat în isolate-ul serviciului de fundal.
@pragma('vm:entry-point')
void trackingTaskCallback() {
  DartPluginRegistrant.ensureInitialized();
  FlutterForegroundTask.setTaskHandler(TrackingTaskHandler());
}

class TrackingTaskHandler extends TaskHandler {
  static const String _iconMetaData =
      'com.example.car_tracker_app.TRACKING_ICON';
  static const List<NotificationButton> _buttons = [
    NotificationButton(id: 'stop', text: 'Oprește'),
  ];

  AppDatabase? _db;
  TripController? _controller;
  String? _tripId;
  String? _ownerEmail;
  bool _finishing = false;
  DateTime? _lastMainEventAt;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    final rawArgs = await FlutterForegroundTask.getData<String>(
      key: 'tracking_args',
    );
    if (rawArgs == null || rawArgs.isEmpty) {
      await _stopEverything();
      return;
    }

    Map<String, dynamic> args;
    try {
      args = Map<String, dynamic>.from(jsonDecode(rawArgs) as Map);
    } catch (_) {
      await _stopEverything();
      return;
    }

    _tripId = args['tripId'] as String?;
    _ownerEmail = args['ownerEmail'] as String?;
    if (_tripId == null || _ownerEmail == null) {
      await _stopEverything();
      return;
    }

    final db = await AppDatabase.open();
    _db = db;

    final api = ApiClient();
    try {
      final token = await TokenStorage().read();
      if (token != null) {
        api.setToken(token);
      }
    } catch (_) {
      // Fără token, datele rămân local și se sincronizează când aplicația
      // este deschisă.
    }

    final controller = TripController(
      db: db,
      api: api,
      ownerEmail: _ownerEmail!,
      background: true,
      locationService: LocationService(useForegroundNotification: false),
    );
    _controller = controller;
    await controller.initialize();

    final active = controller.activeTrip;
    if (active == null || active.id != _tripId) {
      await _stopEverything();
      return;
    }

    controller.addListener(_onControllerChanged);
    await AppNotifications.initialize(readLaunchDetails: false);
    if (!controller.isTracking) {
      await controller.resumeTracking();
    }
    await _updateNotification('Se pregătește tracking-ul...');
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    final controller = _controller;
    final active = controller?.activeTrip;
    if (controller == null || active == null || _finishing) {
      return;
    }

    final analysis = controller.liveAnalysis;
    final distance = analysis?.distanceMeters ?? 0;
    final speed = analysis?.currentSpeedMps ?? 0;
    final elapsed = DateTime.now().difference(active.startedAt);
    final text = controller.gpsError != null
        ? controller.gpsError!
        : '${formatDistance(distance)} • ${formatSpeed(speed)} • '
            '${formatClock(elapsed)}';

    unawaited(_updateNotification(text));
    FlutterForegroundTask.sendDataToMain({
      'event': 'state',
      'tripId': active.id,
      'distanceMeters': distance,
      'pointCount': controller.activePoints.length,
      'tracking': controller.isTracking,
    });
  }

  @override
  void onNotificationButtonPressed(String id) {
    if (id == 'stop') {
      unawaited(_finishTrip());
    }
  }

  @override
  void onReceiveData(Object data) {
    if (data is! Map) {
      return;
    }
    final command = data['command'];
    if (command == 'stop') {
      unawaited(_finishTrip());
    } else if (command == 'cancel') {
      unawaited(_cancelTrip());
    }
  }

  void _onControllerChanged() {
    final active = _controller?.activeTrip;
    if (active == null) {
      return;
    }
    final now = DateTime.now();
    final last = _lastMainEventAt;
    if (last != null && now.difference(last) < const Duration(seconds: 1)) {
      return;
    }
    _lastMainEventAt = now;
    FlutterForegroundTask.sendDataToMain({
      'event': 'point',
      'tripId': active.id,
      'pointCount': _controller?.activePoints.length ?? 0,
    });
  }

  Future<void> _finishTrip() async {
    if (_finishing) {
      return;
    }
    _finishing = true;
    final controller = _controller;
    final tripId = _tripId;
    final db = _db;

    try {
      await _updateNotification('Se finalizează călătoria...');

      final error = controller == null
          ? 'Serviciul de tracking nu este disponibil.'
          : await controller.stopTrip(waitForRoute: true);
      if (error != null) {
        FlutterForegroundTask.sendDataToMain({
          'event': 'error',
          'message': error,
        });
        await _updateNotification(error);
        return;
      }

      if (db == null || tripId == null) {
        return;
      }
      var trip = await db.getTrip(tripId);
      if (trip == null) {
        return;
      }

      final points = await db.getPoints(tripId);
      final places = await PlaceNameService().placesForPoints(points);
      if (!places.isEmpty) {
        trip = await controller!.updateTripPlaces(
          trip,
          startPlace: places.startPlace,
          endPlace: places.endPlace,
        );
      }

      final distance = formatDistance(trip.distanceMeters);
      final body = places.isEmpty
          ? '$distance • Localități indisponibile'
          : '$distance • ${places.summary}';

      await AppNotifications.showTripFinished(
        tripId: trip.id,
        body: body,
      );
      FlutterForegroundTask.sendDataToMain({
        'event': 'finished',
        'tripId': trip.id,
      });
    } catch (_) {
      FlutterForegroundTask.sendDataToMain({
        'event': 'error',
        'message': 'Călătoria nu a putut fi finalizată.',
      });
      await _updateNotification(
        'Călătoria nu a putut fi finalizată. Deschide aplicația.',
      );
    } finally {
      await _stopEverything();
    }
  }

  Future<void> _cancelTrip() async {
    if (_finishing) {
      return;
    }
    _finishing = true;
    try {
      await _controller?.cancelTrip();
      FlutterForegroundTask.sendDataToMain({
        'event': 'cancelled',
        'tripId': _tripId,
      });
    } finally {
      await _stopEverything();
    }
  }

  Future<void> _updateNotification(String text) async {
    try {
      await FlutterForegroundTask.updateService(
        notificationTitle: 'Călătorie în curs',
        notificationText: text,
        notificationIcon: const NotificationIcon(
          metaDataName: _iconMetaData,
        ),
        notificationButtons: _buttons,
      );
    } catch (_) {
      // Notificarea se actualizează la următorul ciclu.
    }
  }

  Future<void> _stopEverything() async {
    final controller = _controller;
    if (controller != null) {
      controller.removeListener(_onControllerChanged);
      controller.dispose();
      _controller = null;
    }
    final db = _db;
    _db = null;
    if (db != null) {
      await db.close();
    }
    await FlutterForegroundTask.stopService();
    await FlutterForegroundTask.clearAllData();
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    final controller = _controller;
    if (controller != null) {
      controller.removeListener(_onControllerChanged);
      controller.dispose();
      _controller = null;
    }
    final db = _db;
    _db = null;
    if (db != null) {
      await db.close();
    }
  }
}
