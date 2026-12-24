import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Keeps a long job (the AI building a part) alive when the user leaves the app, and says so when it is over.
///
/// While a job runs Android shows a quiet "construction en cours" notification (a foreground service: it is what stops the system
/// from putting the app to sleep and cutting the connection). When the job ends and the app is not on the screen, a notification
/// with a sound tells the user that the part is ready. Everything is skipped on other platforms and in tests.
class CadBackground {
  static bool get _on => !kIsWeb && Platform.isAndroid && !_testing;
  static bool _testing = false;
  static bool _ready = false;
  static final _notes = FlutterLocalNotificationsPlugin();

  /// For the tests: do nothing.
  static void disableForTests() => _testing = true;

  static Future<void> _init() async {
    if (_ready || !_on) return;
    _ready = true;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'cad_running',
        channelName: 'Construction en cours',
        channelDescription: 'Affichee pendant que l\'IA construit une piece.',
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
    await _notes.initialize(const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher')));
  }

  /// Ask for the right to show notifications (Android 13+), once the first time a job starts.
  static Future<void> _permission() async {
    final p = await FlutterForegroundTask.checkNotificationPermission();
    if (p != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }
  }

  /// A job begins: the service that keeps the app awake.
  static Future<void> start(String what) async {
    if (!_on) return;
    try {
      await _init();
      await _permission();
      if (await FlutterForegroundTask.isRunningService) return;
      await FlutterForegroundTask.startService(
        serviceTypes: [ForegroundServiceTypes.dataSync],
        notificationTitle: 'Construction en cours',
        notificationText: what,
      );
    } catch (_) {
      // without it the job still runs, only the app can be put to sleep
    }
  }

  /// The job is over. [notify]: the app is not on the screen, so tell the user.
  static Future<void> stop(
      {required bool notify, required String title, required String body}) async {
    if (!_on) return;
    try {
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
      }
      if (notify) {
        await _notes.show(
          4242,
          title,
          body,
          const NotificationDetails(
            android: AndroidNotificationDetails(
              'cad_done',
              'Piece terminee',
              channelDescription: 'Previent quand une piece est prete.',
              importance: Importance.high,
              priority: Priority.high,
            ),
          ),
        );
      }
    } catch (_) {}
  }
}
