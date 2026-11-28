import 'package:geolocator/geolocator.dart';

import 'config.dart';

/// Accesul la geolocator este izolat aici, ca restul aplicației să nu
/// depindă direct de API-ul pluginului.
class LocationService {
  LocationService({this.useForegroundNotification = true});

  /// În serviciul de background, notificarea este gestionată de
  /// FlutterForegroundTask, nu de geolocator.
  final bool useForegroundNotification;

  AndroidSettings get _streamSettings => AndroidSettings(
        // bestForNavigation folosește și senzorii, pentru un traseu mai
        // stabil în oraș, unde semnalul GPS singur este zgomotos.
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: AppConfig.locationDistanceFilterMeters,
        intervalDuration: AppConfig.locationInterval,
        foregroundNotificationConfig: useForegroundNotification
            ? const ForegroundNotificationConfig(
                notificationTitle: 'Car Tracker',
                notificationText: 'Înregistrare călătorie activă',
                notificationChannelName: 'Tracking călătorie',
                setOngoing: true,
              )
            : null,
      );

  Future<bool> isLocationServiceEnabled() =>
      Geolocator.isLocationServiceEnabled();

  Future<LocationPermission> checkPermission() => Geolocator.checkPermission();

  Future<LocationPermission> requestPermission() =>
      Geolocator.requestPermission();

  Future<Position?> getCurrentPosition() async {
    try {
      return await Geolocator.getCurrentPosition(
        locationSettings: AndroidSettings(
          accuracy: LocationAccuracy.bestForNavigation,
          timeLimit: const Duration(seconds: 20),
        ),
      );
    } catch (_) {
      return null;
    }
  }

  Stream<Position> positionStream() =>
      Geolocator.getPositionStream(locationSettings: _streamSettings);

  Future<bool> openAppSettings() => Geolocator.openAppSettings();

  Future<bool> openLocationSettings() => Geolocator.openLocationSettings();
}
