import 'dart:convert';

import 'package:flutter/material.dart' show Color;
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'models.dart';
import 'tracking_task.dart';

/// Pornește și controlează serviciul de tracking din prim-plan (FGT).
class TrackingService {
  TrackingService._();

  static const int serviceId = 4101;
  static const String iconMetaData =
      'com.example.car_tracker_app.TRACKING_ICON';
  static const String argsKey = 'tracking_args';
  static const String notificationTitle = 'Călătorie în curs';

  static const List<NotificationButton> notificationButtons = [
    NotificationButton(id: 'stop', text: 'Oprește'),
  ];

  static void initialize() {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'tracking_channel',
        channelName: 'Tracking călătorie',
        channelDescription:
            'Notificare persistentă cât timp se înregistrează o călătorie.',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(5000),
        autoRunOnBoot: false,
        autoRunOnMyPackageReplaced: true,
        allowWakeLock: true,
        allowWifiLock: false,
        allowAutoRestart: true,
        stopWithTask: false,
      ),
    );
    FlutterForegroundTask.initCommunicationPort();
  }

  static Future<bool> get isRunning =>
      FlutterForegroundTask.isRunningService;

  static Future<bool> get isIgnoringBatteryOptimizations =>
      FlutterForegroundTask.isIgnoringBatteryOptimizations;

  /// Pe unii producători (Huawei/Honor, Xiaomi etc.) serviciul poate fi
  /// înghețat după swipe dacă aplicația nu este exceptată de la optimizarea
  /// bateriei. Dialogul sistemului este singura cale standard.
  static Future<void> ensureBatteryOptimization() async {
    try {
      if (!await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
        await FlutterForegroundTask.requestIgnoreBatteryOptimization();
      }
    } catch (_) {
      // Utilizatorul poate refuza; tracking-ul pornește în continuare.
    }
  }

  static Future<bool> start(Trip trip) async {
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }

    await FlutterForegroundTask.saveData(
      key: argsKey,
      value: jsonEncode({
        'tripId': trip.id,
        'ownerEmail': trip.ownerEmail,
        'startedAt': trip.startedAt.toUtc().toIso8601String(),
      }),
    );

    final result = await FlutterForegroundTask.startService(
      serviceId: serviceId,
      serviceTypes: const [ForegroundServiceTypes.location],
      notificationTitle: notificationTitle,
      notificationText: 'Se înregistrează poziția GPS...',
      notificationIcon: const NotificationIcon(
        metaDataName: iconMetaData,
        backgroundColor: Color(0xFF2F6B3F),
      ),
      notificationButtons: notificationButtons,
      callback: trackingTaskCallback,
    );
    return result is ServiceRequestSuccess;
  }

  static void sendCommand(String command) {
    FlutterForegroundTask.sendDataToTask({'command': command});
  }

  static Future<void> updateNotification(String text) async {
    await FlutterForegroundTask.updateService(
      notificationTitle: notificationTitle,
      notificationText: text,
      notificationButtons: notificationButtons,
    );
  }

  static Future<void> stop({bool clearData = true}) async {
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
    if (clearData) {
      await FlutterForegroundTask.clearAllData();
    }
  }
}
