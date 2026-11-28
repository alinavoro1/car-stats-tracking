import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Notificarea finală de călătorie. Tap-ul pe ea deschide detaliile.
class AppNotifications {
  AppNotifications._();

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static const String channelId = 'trip_summary';
  static const String channelName = 'Rezumat călătorie';
  static const String channelDescription =
      'Notificare la finalul unei călătorii, cu distanța și localitățile.';

  static bool _initialized = false;
  static String? _pendingTripId;

  /// Setat de ecranul principal când aplicația este pregătită să navigheze.
  static void Function(String tripId)? onTripTap;

  static Future<void> initialize({bool readLaunchDetails = true}) async {
    if (_initialized) {
      return;
    }
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('ic_stat_car'),
    );
    await _plugin.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: _handleResponse,
    );
    _initialized = true;

    if (readLaunchDetails) {
      final details = await _plugin.getNotificationAppLaunchDetails();
      if (details?.didNotificationLaunchApp == true) {
        _dispatch(details?.notificationResponse?.payload);
      }
    }
  }

  static Future<void> showTripFinished({
    required String tripId,
    required String body,
  }) async {
    await initialize(readLaunchDetails: false);
    await _plugin.show(
      id: tripId.hashCode & 0x7fffffff,
      title: 'Călătorie încheiată',
      body: body,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          channelName,
          channelDescription: channelDescription,
          icon: 'ic_stat_car',
          importance: Importance.high,
          priority: Priority.high,
          playSound: true,
          autoCancel: true,
        ),
      ),
      payload: tripId,
    );
  }

  static String? takePendingTripId() {
    final id = _pendingTripId;
    _pendingTripId = null;
    return id;
  }

  static void _handleResponse(NotificationResponse response) {
    _dispatch(response.payload);
  }

  static void _dispatch(String? tripId) {
    if (tripId == null || tripId.isEmpty) {
      return;
    }
    final handler = onTripTap;
    if (handler != null) {
      handler(tripId);
    } else {
      _pendingTripId = tripId;
    }
  }
}
