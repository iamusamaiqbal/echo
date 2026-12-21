import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    hide Message;

import 'chat_controller.dart';
import 'chat_store.dart';

// When Echo goes to the background while it's writing a reply:
//
// - Android: the reply keeps going. A foreground service keeps Echo alive,
//   with one live notification that moves through three steps: Thinking
//   (sparkle), Writing (the bar fills as words arrive), Ready (full bar,
//   green tick, the reply's first lines). Android 16 shows it as a Live
//   Update with a chip in the status bar. Tapping it opens the chat.
// - iPhone: a Live Activity on the Lock Screen and in the Dynamic Island
//   follows the reply (Thinking, Writing, Paused). iOS doesn't let a
//   background app use the GPU, which runs the model, so the reply pauses
//   where it is and a notification says it's waiting. Tapping it, or just coming back, finishes it from where it
//   stopped.

/// Plain text for a notification: no Markdown, one paragraph, short.
String notificationPreview(String markdown, {int max = 140}) {
  String t = markdown
      .replaceAll(RegExp(r'```[\s\S]*?```'), ' ')
      .replaceAll(RegExp(r'[*_`#>]+'), '')
      .replaceAll(RegExp(r'^\s*[-+•]\s+', multiLine: true), '')
      .replaceAll(RegExp(r'\[([^\]]*)\]\([^)]*\)'), r'$1')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (t.length > max) t = '${t.substring(0, max - 1).trimRight()}…';
  return t;
}

/// The three steps the live notification moves through.
enum LiveStep { thinking, writing, ready }

/// What the live notification shows at one moment.
class LiveState {
  const LiveState(this.step, this.body, this.chip, this.progress);

  final LiveStep step;
  final String body;

  /// The short text in the status-bar chip (Android 16 Live Updates).
  final String chip;

  /// Position on the 0–300 bar: thinking 0–100, writing 100–300 (stops
  /// short of the end), ready 300.
  final int progress;
}

/// The live notification's state while a reply is on its way.
LiveState liveState(String status, String replySoFar) {
  final String soFar = replySoFar.trim();
  if (soFar.isEmpty) {
    final String s = status.isEmpty ? 'Thinking…' : status;
    return LiveState(LiveStep.thinking, s, 'Thinking', 50);
  }
  // Fills quickly at first and slows down, never reaching the end until the
  // reply is really done.
  final int n = soFar.length;
  final int writing = (190 * n / (n + 800)).round();
  return LiveState(
    LiveStep.writing,
    notificationPreview(soFar, max: 90),
    'Writing',
    100 + writing,
  );
}

/// The live notification's state once the reply is done.
LiveState readyState(String reply) =>
    LiveState(LiveStep.ready, notificationPreview(reply), 'Ready', 300);

class ReplyNotifications {
  ReplyNotifications(this._chat, this._store);

  final ChatController _chat;
  final ChatStore _store;
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  // One notification that changes in place: Thinking → Writing → Ready.
  static const int _liveId = 7101;
  // iPhone only: "Your reply is waiting".
  static const int _waitingId = 7102;
  static const String _channel = 'echo_replies';

  AppLifecycleListener? _lifecycle;
  bool _inBackground = false;
  bool _serviceRunning = false;
  DateTime _lastUpdate = DateTime.fromMillisecondsSinceEpoch(0);
  String? _backgroundChatId;
  bool _askedPermission = false;

  // iPhone: the Live Activity (Lock Screen and Dynamic Island) for the reply
  // being written. Started while Echo is open, since iOS only lets an app
  // start one from the foreground.
  static const MethodChannel _activity = MethodChannel('echo/live_activity');
  String? _activityChatId;
  DateTime _lastActivityUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  bool get _android => !kIsWeb && Platform.isAndroid;
  bool get _ios => !kIsWeb && Platform.isIOS;

  Future<void> start() async {
    if (!_android && !_ios) return;
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/ic_stat_echo'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (NotificationResponse r) =>
          _openChat(r.payload),
    );
    // Opened by tapping a notification while Echo was closed.
    final NotificationAppLaunchDetails? launch = await _plugin
        .getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) {
      _openChat(launch!.notificationResponse?.payload);
    }
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
    _chat.addListener(_onChat);
    _chat.typed.addListener(_onChat);
  }

  /// Asks once to show notifications, the first time a reply starts with
  /// Echo open, so a later "Reply ready" can be shown.
  Future<void> _askOnce() async {
    if (_askedPermission) return;
    _askedPermission = true;
    try {
      if (_android) {
        await _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()
            ?.requestNotificationsPermission();
      } else if (_ios) {
        await _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, sound: true);
      }
    } on Exception catch (e) {
      debugPrint('Notification permission: $e');
    }
  }

  void _openChat(String? id) {
    if (id == null || id.isEmpty) return;
    for (final Conversation c in _store.conversations) {
      if (c.id == id) {
        if (!identical(_chat.current, c)) _chat.open(c);
        break;
      }
    }
    unawaited(_chat.resumePaused());
  }

  void _onLifecycle(AppLifecycleState s) {
    final bool background =
        s == AppLifecycleState.hidden || s == AppLifecycleState.paused;
    // Android 12+ refuses to start a foreground service once an app is in
    // the background, and the refusal can crash the app. So it starts as
    // Echo begins to leave (inactive), while it still counts as in front.
    // If Echo comes straight back (the notification shade, say), it stops.
    if (_android && s == AppLifecycleState.inactive && !_inBackground) {
      final Conversation? c = _chat.replyingIn;
      if (c != null && !_serviceRunning && _starting == null) {
        _backgroundChatId = c.id;
        _startedEarly = true;
        unawaited(_startWorking(c));
      }
      return;
    }
    if (_android &&
        s == AppLifecycleState.resumed &&
        !_inBackground &&
        _startedEarly) {
      _startedEarly = false;
      _backgroundChatId = null;
      unawaited(_stopWorking());
      return;
    }
    if (background && !_inBackground) {
      _startedEarly = false;
      _inBackground = true;
      _wentToBackground();
    } else if (s == AppLifecycleState.resumed && _inBackground) {
      _inBackground = false;
      unawaited(_cameBack());
    }
  }

  void _wentToBackground() {
    final Conversation? c = _chat.replyingIn;
    if (c == null) return;
    _backgroundChatId = c.id;
    if (_ios) {
      final LiveState was = liveState(
        _chat.status,
        _chat.replyInProgress?.text ?? '',
      );
      _chat.pauseForBackground();
      unawaited(
        _activityCall('update', <String, Object>{
          'step': 'paused',
          'body': 'Paused. Tap to finish',
          'progress': was.progress / 300,
        }),
      );
      unawaited(
        _show(
          _waitingId,
          'Your reply is waiting',
          'Tap to finish: ${notificationPreview(c.title, max: 60)}',
          payload: c.id,
        ),
      );
    } else if (_android) {
      // Normally already started as Echo was leaving.
      if (!_serviceRunning && _starting == null) unawaited(_startWorking(c));
      unawaited(
        _updateWorking(_chat.status, _chat.replyInProgress?.text ?? ''),
      );
    }
  }

  Future<void> _cameBack() async {
    await _stopWorking();
    await _plugin.cancel(id: _waitingId);
    _backgroundChatId = null;
    await _chat.resumePaused();
    if (_ios) _onChatActivity();
  }

  void _onChat() {
    if (!_inBackground) {
      if (_chat.isGenerating) unawaited(_askOnce());
      if (_ios) _onChatActivity();
      return;
    }
    if (!_android || _backgroundChatId == null) return;
    final Message? reply = _chat.replyInProgress;
    if (reply != null) {
      // Live progress, at most about once a second.
      final DateTime now = DateTime.now();
      if (now.difference(_lastUpdate) < const Duration(seconds: 1)) return;
      _lastUpdate = now;
      unawaited(_updateWorking(_chat.status, reply.text));
      return;
    }
    // Done while in the background.
    final String id = _backgroundChatId!;
    _backgroundChatId = null;
    unawaited(_finished(id));
  }

  static const Color _brand = Color(0xFF2F8CFF);
  static const Color _brandLight = Color(0xFF5AC8FA);
  static const Color _green = Color(0xFF34C759);

  /// Android's look for each step: a three-part bar (thinking, writing,
  /// ready) with an icon riding on it.
  /// Keeps the iPhone Live Activity in step with the reply while Echo is
  /// open: started with the reply, updated about once a second, ended when
  /// it's done.
  void _onChatActivity() {
    final Conversation? c = _chat.replyingIn;
    if (c == null) {
      if (_activityChatId != null && _chat.pausedReply == null) {
        _activityChatId = null;
        unawaited(_activityCall('end', const <String, Object>{}));
      }
      return;
    }
    final LiveState s = liveState(
      _chat.status,
      _chat.replyInProgress?.text ?? '',
    );
    final Map<String, Object> state = <String, Object>{
      'step': s.step.name,
      'body': s.body,
      'progress': s.progress / 300,
    };
    if (_activityChatId != c.id) {
      _activityChatId = c.id;
      unawaited(
        _activityCall('start', <String, Object>{
          ...state,
          'chatId': c.id,
          'title': _titleOf(c),
        }),
      );
      return;
    }
    final DateTime now = DateTime.now();
    if (now.difference(_lastActivityUpdate) < const Duration(seconds: 1)) {
      return;
    }
    _lastActivityUpdate = now;
    unawaited(_activityCall('update', state));
  }

  Future<void> _activityCall(String method, Map<String, Object> args) async {
    try {
      await _activity.invokeMethod<Object?>(method, args);
    } on PlatformException catch (e) {
      debugPrint('Live Activity $method: $e');
    } on MissingPluginException {
      // Not set up on this build.
    }
  }

  AndroidNotificationDetails _liveDetails(LiveState s) {
    final bool ready = s.step == LiveStep.ready;
    final AndroidIcon<Object> tracker = DrawableResourceAndroidIcon(
      switch (s.step) {
        LiveStep.thinking => 'ic_np_thinking',
        LiveStep.writing => 'ic_np_writing',
        LiveStep.ready => 'ic_np_ready',
      },
    );
    final ProgressStyleInformation bar = ProgressStyleInformation(
      const <ProgressStyleSegment>[
        ProgressStyleSegment(100, color: _brandLight),
        ProgressStyleSegment(100, color: _brand),
        ProgressStyleSegment(100, color: _green),
      ],
      points: const <ProgressStylePoint>[
        ProgressStylePoint(100, color: _brand),
        ProgressStylePoint(200, color: _brand),
      ],
      progress: s.progress,
      progressTrackerIcon: ready ? null : tracker,
      progressEndIcon: ready
          ? const DrawableResourceAndroidIcon('ic_np_ready')
          : null,
    );
    return AndroidNotificationDetails(
      // Ready uses a louder channel so it can pop up; the steps before it
      // update quietly.
      ready ? 'echo_ready' : _channel,
      ready ? 'Reply ready' : 'Replies',
      channelDescription: ready
          ? 'When a reply finishes in the background'
          : 'Progress of replies written in the background',
      importance: ready ? Importance.high : Importance.low,
      priority: ready ? Priority.high : Priority.low,
      ongoing: !ready,
      autoCancel: ready,
      onlyAlertOnce: !ready,
      silent: !ready,
      showWhen: ready,
      color: ready ? _green : _brand,
      largeIcon: const DrawableResourceAndroidBitmap('ic_large_echo'),
      // Android 16 shows this as a Live Update, with a chip in the status
      // bar.
      requestPromotedOngoing: !ready,
      shortCriticalText: s.chip,
      styleInformation: bar,
    );
  }

  static String _titleOf(Conversation? c) =>
      (c == null || c.title.isEmpty) ? 'Echo' : c.title;

  /// Keeps the CPU awake while the reply is written with the screen off
  /// (see MainActivity). Released when it ends, and after 15 minutes at
  /// most.
  static const MethodChannel _wakeLock = MethodChannel('echo/wake_lock');

  Future<void> _holdCpu(bool hold) async {
    try {
      await _wakeLock.invokeMethod<bool>(
        hold ? 'acquire' : 'release',
        hold ? <String, Object>{'minutes': 15} : null,
      );
    } on Exception catch (e) {
      debugPrint('Wake lock unavailable: $e');
    }
  }

  /// The service start under way, so a quick return to Echo can wait for
  /// it before stopping it.
  Future<void>? _starting;
  bool _startedEarly = false;

  Future<void> _startWorking(Conversation c) {
    final Future<void> f = _startService(c);
    _starting = f;
    return f.whenComplete(() {
      if (identical(_starting, f)) _starting = null;
    });
  }

  Future<void> _startService(Conversation c) async {
    unawaited(_holdCpu(true));
    final LiveState s = liveState(
      _chat.status,
      _chat.replyInProgress?.text ?? '',
    );
    try {
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.startForegroundService(
            id: _liveId,
            title: _titleOf(c),
            body: s.body,
            payload: c.id,
            notificationDetails: _liveDetails(s),
            startType: AndroidServiceStartType.startNotSticky,
            foregroundServiceTypes: <AndroidServiceForegroundType>{
              AndroidServiceForegroundType.foregroundServiceTypeSpecialUse,
            },
          );
      _serviceRunning = true;
    } on Exception catch (e) {
      // Without the service Android may still let the reply finish; the
      // ready step works either way.
      debugPrint('Foreground service not started: $e');
    }
  }

  Future<void> _updateWorking(String status, String soFar) async {
    final String? id = _backgroundChatId;
    if (id == null) return;
    final LiveState s = liveState(status, soFar);
    await _plugin.show(
      id: _liveId,
      title: _titleOf(_chat.replyingIn),
      body: s.body,
      notificationDetails: NotificationDetails(android: _liveDetails(s)),
      payload: id,
    );
  }

  Future<void> _stopWorking({bool keepNotification = false}) async {
    await _starting;
    if (!_ios) unawaited(_holdCpu(false));
    if (_serviceRunning) {
      _serviceRunning = false;
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.stopForegroundService();
    }
    if (!keepNotification) await _plugin.cancel(id: _liveId);
  }

  Future<void> _finished(String chatId) async {
    await _stopWorking(keepNotification: true);
    Conversation? c;
    for (final Conversation o in _store.conversations) {
      if (o.id == chatId) c = o;
    }
    c ??= _chat.current;
    final Message? last = c?.messages.lastOrNull;
    if (c == null || last == null || last.role != Role.assistant) {
      await _plugin.cancel(id: _liveId);
      return;
    }
    // The same notification turns into "Reply ready": full bar, green tick.
    final LiveState s = readyState(last.text);
    await _plugin.show(
      id: _liveId,
      title: 'Reply ready · ${_titleOf(c)}',
      body: s.body,
      payload: c.id,
      notificationDetails: NotificationDetails(android: _liveDetails(s)),
    );
  }

  Future<void> _show(
    int id,
    String title,
    String body, {
    required String payload,
  }) => _plugin.show(
    id: id,
    title: title,
    body: body,
    payload: payload,
    notificationDetails: const NotificationDetails(
      android: AndroidNotificationDetails(
        'echo_ready',
        'Reply ready',
        channelDescription: 'When a reply finishes in the background',
        importance: Importance.high,
        priority: Priority.high,
      ),
      iOS: DarwinNotificationDetails(presentAlert: true, presentSound: true),
    ),
  );

  void dispose() {
    _lifecycle?.dispose();
    _chat.removeListener(_onChat);
  }
}
