import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Keeps a long job alive when the user leaves the app (the AI building a part, a print being followed), and says when it is over.
///
/// While a job runs Android shows a quiet notification (a foreground service: it is what stops the system from putting the app
/// to sleep and cutting the connection). Several jobs share the one service: the notification shows the print if there is one.
/// When a job ends, a notification with a sound tells the user. Everything is skipped on other platforms and in tests.
class CadBackground {
  static bool get _on => !kIsWeb && Platform.isAndroid && !_testing;
  static bool _testing = false;
  static bool _ready = false;
  static final _notes = FlutterLocalNotificationsPlugin();

  /// The jobs holding the service: key -> (title, text).
  static final Map<String, (String, String)> _jobs = {};
  static (String, String)? _shown;

  /// For the tests: do nothing.
  static void disableForTests() => _testing = true;

  static Future<void> _init() async {
    if (_ready || !_on) return;
    _ready = true;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'cad_running',
        channelName: 'Travail en cours',
        channelDescription:
            'Affichee pendant que l\'IA construit une piece ou qu\'une impression avance.',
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

  /// Starts the job [key], or changes what its notification says (nothing is done when the text is the same).
  static Future<void> hold(String key, String title, String text) async {
    if (!_on) return;
    _jobs[key] = (title, text);
    final show = _jobs['print'] ?? _jobs.values.last;
    if (show == _shown) return;
    try {
      await _init();
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.updateService(
            notificationTitle: show.$1, notificationText: show.$2);
      } else {
        await _permission();
        await FlutterForegroundTask.startService(
          // "connected device": a print is followed for hours, past the daily limit of the "data sync" type
          serviceTypes: [
            ForegroundServiceTypes.dataSync,
            ForegroundServiceTypes.connectedDevice
          ],
          notificationTitle: show.$1,
          notificationText: show.$2,
        );
      }
      _shown = show;
    } catch (_) {
      // without it the job still runs, only the app can be put to sleep
    }
  }

  /// The job [key] is over: the service stops when no other job needs it.
  static Future<void> release(String key) async {
    if (!_on || _jobs.remove(key) == null) return;
    try {
      if (_jobs.isEmpty) {
        _shown = null;
        if (await FlutterForegroundTask.isRunningService) {
          await FlutterForegroundTask.stopService();
        }
      } else {
        final show = _jobs['print'] ?? _jobs.values.last;
        await FlutterForegroundTask.updateService(
            notificationTitle: show.$1, notificationText: show.$2);
        _shown = show;
      }
    } catch (_) {}
  }

  /// A notification with a sound.
  static Future<void> announce(int id, String channel, String channelName,
      String channelText, String title, String body) async {
    if (!_on) return;
    try {
      await _init();
      await _notes.show(
        id,
        title,
        body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            channel,
            channelName,
            channelDescription: channelText,
            importance: Importance.high,
            priority: Priority.high,
          ),
        ),
      );
    } catch (_) {}
  }

  /// A part begins to be built.
  static Future<void> start(String what) =>
      hold('cad', 'Construction en cours', what);

  /// The part is built. [notify]: the app is not on the screen, so tell the user.
  static Future<void> stop(
      {required bool notify,
      required String title,
      required String body}) async {
    await release('cad');
    if (notify) {
      await announce(4242, 'cad_done', 'Piece terminee',
          'Previent quand une piece est prete.', title, body);
    }
  }
}
