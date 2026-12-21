import 'dart:async';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';

import 'chat_controller.dart';
import 'learning.dart';
import 'settings.dart';

/// Starts the daily self-review when the phone is charging and Echo has
/// been idle for a minute, at most once every 20 hours. It only runs while
/// the app is open: the model lives in the app, and nothing leaves the
/// phone. A message from the user cancels a review in progress.
class ReviewScheduler {
  ReviewScheduler(
    this._chat,
    this._learning,
    this._settings, {
    Future<bool> Function()? isCharging,
    Duration idle = const Duration(minutes: 1),
    Duration checkEvery = const Duration(seconds: 30),
  }) : _isCharging = isCharging ?? _batteryCharging,
       // ignore: prefer_initializing_formals
       _idle = idle {
    _chat.addListener(_activity);
    _chat.typed.addListener(_activity);
    _timer = Timer.periodic(checkEvery, (_) => unawaited(check()));
  }

  final ChatController _chat;
  final LearningStore _learning;
  final Settings _settings;
  final Future<bool> Function() _isCharging;
  final Duration _idle;
  late final Timer _timer;
  DateTime _lastActivity = DateTime.now();
  bool _running = false;

  void _activity() {
    if (_chat.isGenerating) _lastActivity = DateTime.now();
  }

  static Future<bool> _batteryCharging() async {
    try {
      final BatteryState s = await Battery().batteryState;
      return s == BatteryState.charging || s == BatteryState.full;
    } on Exception {
      return false;
    }
  }

  /// Runs the review if everything allows it. Returns its summary, or null.
  Future<String?> check({DateTime? now}) async {
    final DateTime t = now ?? DateTime.now();
    if (_running ||
        !_settings.learningEnabled ||
        _chat.isGenerating ||
        _chat.isLearning ||
        !reviewDue(_learning, now: t) ||
        t.difference(_lastActivity) < _idle ||
        !await _isCharging()) {
      return null;
    }
    _running = true;
    try {
      final String? summary = await _chat.reviewNow();
      if (summary != null) debugPrint('Daily review: $summary');
      return summary;
    } finally {
      _running = false;
    }
  }

  void dispose() {
    _timer.cancel();
    _chat.removeListener(_activity);
  }
}
