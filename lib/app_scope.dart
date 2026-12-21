import 'package:flutter/widgets.dart';

import 'services/assistant.dart';
import 'services/chat_controller.dart';
import 'services/chat_search.dart';
import 'services/chat_store.dart';
import 'services/learning.dart';
import 'services/memory_store.dart';
import 'services/model_manager.dart';
import 'services/settings.dart';
import 'services/voice.dart';

/// Hands the app-wide services to every screen. Widgets listen to the one
/// they need with `ListenableBuilder`.
class AppScope extends InheritedWidget {
  const AppScope({
    super.key,
    required this.settings,
    required this.models,
    required this.assistant,
    required this.store,
    required this.chat,
    required this.memory,
    required this.search,
    required this.learning,
    required this.voice,
    required this.deviceRamGb,
    required super.child,
  });

  final Settings settings;
  final ModelManager models;
  final Assistant assistant;
  final ChatStore store;
  final ChatController chat;
  final MemoryStore memory;
  final ChatSearch search;
  final LearningStore learning;
  final VoiceInput voice;

  /// Total device RAM in GB, or null if the platform didn't report it.
  final double? deviceRamGb;

  static AppScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!;

  @override
  bool updateShouldNotify(AppScope oldWidget) => false;
}
