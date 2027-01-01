import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the chat runs ask the alert layer to do.
///
/// [ReplyNotifier] is the real implementation (local notifications); tests
/// pass a recording fake so the decision logic in [ChatRuns] stays testable
/// without a notification plugin.
abstract class ReplyAlerts implements Listenable {
  bool get enabled;
  bool get foreground;

  /// A reply started for [threadId] — used to put up the ongoing "generating"
  /// notice when the app is in the background.
  void runStarted(String threadId, String title);

  /// A reply ended and nothing else is running for that chat.
  void runFinished({
    required String threadId,
    required String title,
    required String preview,
    required bool failed,
    required bool stopped,
  });

  /// Drops the ongoing "generating" notice (app is back in front, or idle).
  void clearRunning();
}

/// Local alerts for replies that finish while the app is in the background.
///
/// Modelled on Hermex's run alerts: when a run ends and the user isn't looking
/// at the app, a notification carries the chat title + a slice of the reply;
/// tapping it opens that chat. While a reply is generating in the background
/// Android shows a silent ongoing notice (the closest local equivalent of
/// Hermex's Live Activity) which also nudges the OS to keep the stream alive.
class ReplyNotifier extends ChangeNotifier with WidgetsBindingObserver implements ReplyAlerts {
  static const kEnabledKey = 'unsloth.alerts.reply';
  static const _runningId = 0x554E01;
  static const _channelDone = 'unsloth_replies';
  static const _channelRunning = 'unsloth_running';

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  static const _bgChannel = MethodChannel('unsloth/background');
  bool _ready = false;
  bool _enabled = true;
  bool _fg = true;
  String? _coldThreadId;

  @override
  bool get enabled => _enabled;

  @override
  bool get foreground => _fg;

  /// True once the plugin initialised (false on platforms without support).
  bool get ready => _ready;

  /// Called when the user taps a reply alert. Wire this to the navigator so
  /// the chat that finished opens.
  void Function(String threadId)? onOpenThread;

  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(kEnabledKey) ?? true;
    } catch (_) {}
    try {
      const settings = InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        // Permission is asked from the Settings toggle, never at launch.
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      );
      await _plugin.initialize(
        settings: settings,
        onDidReceiveNotificationResponse: (r) {
          final id = r.payload;
          if (id != null && id.isNotEmpty) onOpenThread?.call(id);
        },
      );
      _ready = true;
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        _coldThreadId = launch?.notificationResponse?.payload;
      }
      WidgetsBinding.instance.addObserver(this);
      final st = WidgetsBinding.instance.lifecycleState;
      _fg = st == null || st == AppLifecycleState.resumed;
    } catch (_) {
      _ready = false;
    }
    notifyListeners();
  }

  /// Thread id from a tap that launched the app cold (consumed once).
  String? takeColdThread() {
    final id = _coldThreadId;
    _coldThreadId = null;
    return id;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    if (fg == _fg) return;
    _fg = fg;
    if (fg) {
      unawaited(_cancelRunning());
      unawaited(_iosBackground(false));
    }
    notifyListeners();
  }

  /// Whether the OS currently lets this app post notifications.
  Future<bool> permissionGranted() async {
    if (!_ready) return false;
    try {
      if (Platform.isAndroid) {
        return await _plugin
                .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
                ?.areNotificationsEnabled() ??
            false;
      }
      if (Platform.isIOS) {
        final s = await _plugin
            .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
            ?.checkPermissions();
        return s?.isEnabled ?? false;
      }
    } catch (_) {}
    return false;
  }

  /// Asks the OS for permission (Android 13+ runtime prompt / iOS alert).
  Future<bool> requestPermission() async {
    if (!_ready) return false;
    try {
      if (Platform.isAndroid) {
        return await _plugin
                .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
                ?.requestNotificationsPermission() ??
            false;
      }
      if (Platform.isIOS) {
        return await _plugin
                .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
                ?.requestPermissions(alert: true, badge: true, sound: true) ??
            false;
      }
    } catch (_) {}
    return false;
  }

  Future<void> setEnabled(bool v) async {
    _enabled = v;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(kEnabledKey, v);
    } catch (_) {}
    if (!v) {
      await _cancelRunning();
      try {
        await _plugin.cancelAll();
      } catch (_) {}
    }
    notifyListeners();
  }

  @override
  void runStarted(String threadId, String title) {
    // iOS: ask the native side for background execution time so the stream can
    // finish (and the alert below can fire) after the app is backgrounded.
    if (Platform.isIOS && _enabled) unawaited(_iosBackground(true));
    if (!_ready || !_enabled || _fg || !Platform.isAndroid) return;
    unawaited(_showRunning(title));
  }

  Future<void> _iosBackground(bool begin) async {
    if (!Platform.isIOS) return;
    try {
      await _bgChannel.invokeMethod(begin ? 'begin' : 'end');
    } catch (_) {}
  }

  @override
  void clearRunning() {
    unawaited(_cancelRunning());
    unawaited(_iosBackground(false));
  }

  @override
  void runFinished({
    required String threadId,
    required String title,
    required String preview,
    required bool failed,
    required bool stopped,
  }) {
    unawaited(_cancelRunning());
    unawaited(_iosBackground(false));
    // Only alert when the user is away: in-app the reply is already on screen,
    // and a run the user stopped does not need an announcement.
    if (!_ready || !_enabled || _fg || stopped) return;
    unawaited(_showDone(threadId: threadId, title: title, preview: preview, failed: failed));
  }

  /// Posts a sample alert so the user can check permissions from Settings.
  ///
  /// Resolves true only when the OS actually accepted it: on iOS/Android the
  /// alert must appear in the active-notifications list (or permission must
  /// read granted when the OS keeps the list empty).
  Future<bool> showTest() async {
    if (!_ready) return false;
    try {
      await _showDone(
        threadId: '__test__',
        title: 'Unsloth Studio',
        preview: 'Test alert — reply notifications are working.',
        failed: false,
      );
    } catch (_) {
      return false;
    }
    try {
      await Future<void>.delayed(const Duration(milliseconds: 450));
      final active = await _plugin.getActiveNotifications();
      if (active.any((a) => a.id == _idFor('__test__'))) return true;
    } catch (_) {
      // Some platforms do not report active notifications; fall through.
    }
    return permissionGranted();
  }

  Future<void> _showRunning(String title) async {
    try {
      final short = title.trim().isEmpty ? 'Unsloth Studio' : title.trim();
      await _plugin.show(
        id: _runningId,
        title: 'Generating reply…',
        body: short.length > 60 ? '${short.substring(0, 59)}…' : short,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            _channelRunning,
            'Reply in progress',
            channelDescription: 'Shown while a reply is being generated in the background',
            importance: Importance.low,
            priority: Priority.low,
            ongoing: true,
            autoCancel: false,
            onlyAlertOnce: true,
            showProgress: true,
            indeterminate: true,
            silent: true,
          ),
        ),
      );
    } catch (_) {}
  }

  Future<void> _cancelRunning() async {
    if (!_ready || !Platform.isAndroid) return;
    try {
      await _plugin.cancel(id: _runningId);
    } catch (_) {}
  }

  /// Stable notification id for a thread (same chat replaces its old alert).
  int _idFor(String threadId) => (threadId.hashCode & 0x3FFFFF) + 1;

  Future<void> _showDone({
    required String threadId,
    required String title,
    required String preview,
    required bool failed,
  }) async {
    final clean = preview.replaceAll(RegExp(r'\s+'), ' ').trim();
    final String body;
    if (failed) {
      body = clean.isEmpty ? 'The run failed — tap to look.' : 'Run failed — $clean';
    } else if (clean.isEmpty) {
      body = 'Reply ready — tap to open.';
    } else {
      body = clean.length > 180 ? '${clean.substring(0, 179)}…' : clean;
    }
    final t = title.trim().isEmpty ? (failed ? 'Reply failed' : 'Reply ready') : title.trim();
    final id = _idFor(threadId);
    await _plugin.show(
      id: id,
      title: t,
      body: body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _channelDone,
          'Reply alerts',
          channelDescription: 'Alerts when a reply finishes while the app is in the background',
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.message,
          styleInformation: BigTextStyleInformation(body),
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBanner: true,
          presentList: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      payload: threadId,
    );
  }
}
