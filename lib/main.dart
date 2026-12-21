import 'dart:async';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_scope.dart';
import 'screens/chat_screen.dart';
import 'screens/onboarding_screen.dart';
import 'services/agent.dart';
import 'services/assistant.dart';
import 'services/catalog.dart';
import 'services/chat_controller.dart';
import 'services/chat_search.dart';
import 'services/chat_store.dart';
import 'services/learning.dart';
import 'services/memory_store.dart';
import 'services/model_manager.dart';
import 'services/reply_notifications.dart';
import 'services/review_scheduler.dart';
import 'services/settings.dart';
import 'services/voice.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Draw behind the status and navigation bars for a full-bleed look.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  final Settings settings = Settings(await SharedPreferences.getInstance());
  final ModelManager models = await ModelManager.create();
  final ChatStore store = await ChatStore.create();
  // A GPU load that crashed the app last time: back to the CPU.
  if (settings.gpuTrying) {
    settings
      ..gpuTrying = false
      ..useGpu = false;
  }
  final Assistant assistant = Assistant(
    useGpu: () => settings.useGpu,
    onGpuTrial: (bool trying) => settings.gpuTrying = trying,
  );
  final MemoryStore memory = await MemoryStore.create();
  // Clean up example facts an earlier version could save by mistake.
  for (final Memory m in memory.all) {
    if (isLeakedExampleFact(m.text)) await memory.remove(m);
  }
  final Directory support = await getApplicationSupportDirectory();
  final String? searchPath = models.pathFor(searchModel.id);
  final ChatSearch search = await ChatSearch.inFile(
    File('${support.path}${Platform.pathSeparator}chat_index.json'),
    store,
    embedder: searchPath == null ? null : LlamaEmbedder(searchPath),
  );
  final LearningStore learning = await LearningStore.create();
  final ChatController chat = ChatController(
    store,
    assistant,
    settings,
    memory,
    search,
    models: models,
    learning: learning,
  );
  // Tidies memory once a day while the phone charges.
  ReviewScheduler(chat, learning, settings);
  // Replies that finish (Android) or wait (iPhone) in the background.
  unawaited(
    ReplyNotifications(chat, store).start().catchError((Object e) {
      debugPrint('Reply notifications unavailable: $e');
    }),
  );
  final VoiceInput voice = VoiceInput(() => voiceBackend(settings, models));
  // Catch up on chats saved before the search model was installed, once
  // the chat model has loaded and the app has settled: loading both models
  // at once is slow and can run a phone out of memory.
  if (search.semantic && settings.chatHistoryEnabled) {
    bool started = false;
    void later() {
      if (started || assistant.status == EngineStatus.loading) return;
      started = true;
      assistant.removeListener(later);
      Timer(const Duration(seconds: 20), () => unawaited(search.indexAll()));
    }

    assistant.addListener(later);
    // No model to wait for (none installed yet): still wait for the app.
    Timer(const Duration(seconds: 30), later);
  }

  // A model the user deleted (or that failed to finish) can't stay active.
  if (settings.activeModelId != null &&
      !models.isInstalled(settings.activeModelId!)) {
    settings.activeModelId = models.installedModels.isEmpty
        ? null
        : models.installedModels.first.id;
  }

  runApp(
    AppScope(
      settings: settings,
      models: models,
      assistant: assistant,
      store: store,
      chat: chat,
      memory: memory,
      search: search,
      learning: learning,
      voice: voice,
      deviceRamGb: await _deviceRamGb(),
      child: const EchoApp(),
    ),
  );
}

Future<double?> _deviceRamGb() async {
  try {
    final DeviceInfoPlugin info = DeviceInfoPlugin();
    int? mb;
    if (Platform.isAndroid) mb = (await info.androidInfo).physicalRamSize;
    if (Platform.isIOS) mb = (await info.iosInfo).physicalRamSize;
    return (mb == null || mb <= 0) ? null : mb / 1024;
  } on Exception {
    return null;
  }
}

class EchoApp extends StatelessWidget {
  const EchoApp({super.key, this.home});

  /// Overrides the first screen (used by screenshot tests).
  final Widget? home;

  @override
  Widget build(BuildContext context) {
    final AppScope app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app.settings,
      builder: (BuildContext context, _) {
        final Brightness? b = app.settings.brightness;
        return MaterialApp(
          title: 'Echo',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          darkTheme: buildTheme(Brightness.dark),
          themeMode: switch (b) {
            Brightness.dark => ThemeMode.dark,
            Brightness.light => ThemeMode.light,
            null => ThemeMode.system,
          },
          builder: (BuildContext context, Widget? child) {
            final bool dark = Theme.of(context).brightness == Brightness.dark;
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value:
                  (dark
                          ? SystemUiOverlayStyle.light
                          : SystemUiOverlayStyle.dark)
                      .copyWith(
                        statusBarColor: Colors.transparent,
                        systemNavigationBarColor: Colors.transparent,
                      ),
              child: child!,
            );
          },
          home:
              home ??
              (app.settings.activeModelId == null
                  ? const OnboardingScreen()
                  : const ChatScreen()),
        );
      },
    );
  }
}
