// Screenshot tests drive the debug hooks, like the tests under test/ do.
// ignore_for_file: invalid_use_of_visible_for_testing_member

// Renders every screen to PNG for design review.
//
//   flutter test screenshots --update-goldens
//
// Output lands in screenshots/goldens/. Not part of the normal test run:
// the pixels depend on the machine's font rendering.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_ai/app_scope.dart';
import 'package:local_ai/main.dart';
import 'package:local_ai/screens/chat_screen.dart';
import 'package:local_ai/screens/memories_screen.dart';
import 'package:local_ai/screens/models_screen.dart';
import 'package:local_ai/screens/learning_screen.dart';
import 'package:local_ai/screens/onboarding_screen.dart';
import 'package:local_ai/screens/settings_screen.dart';
import 'package:local_ai/services/agent.dart';
import 'package:local_ai/services/assistant.dart';
import 'package:local_ai/services/calculator.dart';
import 'package:local_ai/services/catalog.dart';
import 'package:local_ai/services/chat_controller.dart';
import 'package:local_ai/services/chat_search.dart';
import 'package:local_ai/services/chat_store.dart';
import 'package:local_ai/services/learning.dart';
import 'package:local_ai/services/memory_store.dart';
import 'package:local_ai/services/model_manager.dart';
import 'package:local_ai/services/settings.dart';
import 'package:local_ai/services/voice.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _loadFonts() async {
  final FontLoader inter = FontLoader('Inter');
  for (final String w in <String>['Regular', 'Medium', 'SemiBold', 'Bold']) {
    inter.addFont(rootBundle.load('assets/fonts/Inter-$w.ttf'));
  }
  await inter.load();
  final String sdk =
      Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.path;
  final File icons = File(
    '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  final FontLoader material = FontLoader('MaterialIcons')
    ..addFont(
      Future<ByteData>.value(ByteData.sublistView(icons.readAsBytesSync())),
    );
  await material.load();
  final FontLoader cupertino =
      FontLoader('packages/cupertino_icons/CupertinoIcons')..addFont(
        rootBundle.load('packages/cupertino_icons/assets/CupertinoIcons.ttf'),
      );
  await cupertino.load();
  for (final (String family, String file) in <(String, String)>[
    ('PhosphorRegular', 'Phosphor'),
    ('PhosphorBold', 'Phosphor-Bold'),
    ('PhosphorFill', 'Phosphor-Fill'),
  ]) {
    await (FontLoader(
      family,
    )..addFont(rootBundle.load('assets/fonts/phosphor/$file.ttf'))).load();
  }
}

class _Env {
  late Settings settings;
  late ModelManager models;
  late ChatStore store;
  late Assistant assistant;
  late ChatController chat;
  late MemoryStore memory;
  late ChatSearch search;
  late LearningStore learning;
  late VoiceInput voice;
  final FakeVoice fakeVoice = FakeVoice();

  Widget app({Widget? home}) => AppScope(
    settings: settings,
    models: models,
    assistant: assistant,
    store: store,
    chat: chat,
    memory: memory,
    search: search,
    learning: learning,
    voice: voice,
    deviceRamGb: 7.4,
    child: EchoApp(home: home),
  );
}

Future<_Env> _env(WidgetTester tester, {String appearance = 'light'}) async {
  final _Env e = _Env();
  await tester.runAsync(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'appearance': appearance,
    });
    final Directory tmp = await Directory.systemTemp.createTemp('shots');
    e.settings = Settings(await SharedPreferences.getInstance());
    e.models = await ModelManager.inDirectory('${tmp.path}/models');
    e.store = await ChatStore.inDirectory(Directory('${tmp.path}/chats'));
    e.assistant = Assistant();
    e.memory = await MemoryStore.inFile(File('${tmp.path}/memory.json'));
    e.search = await ChatSearch.inFile(
      File('${tmp.path}/chat_index.json'),
      e.store,
    );
    e.voice = VoiceInput(() => e.fakeVoice);
    e.learning = await LearningStore.inFile(File('${tmp.path}/learning.json'));
    e.chat = ChatController(
      e.store,
      e.assistant,
      e.settings,
      e.memory,
      e.search,
      learning: e.learning,
    );
  });
  return e;
}

Future<void> _sampleChats(WidgetTester tester, _Env e) async {
  final DateTime now = DateTime.now();
  final List<(String, int)> titles = <(String, int)>[
    ('Weekend trip to the mountains', 0),
    ('Explain compound interest', 0),
    ('Birthday gift ideas for Sara', 1),
    ('Rewrite my cover letter', 3),
    ('Python list comprehension help', 5),
    ('Healthy breakfast ideas', 12),
    ('Translate a menu to Spanish', 40),
  ];
  await tester.runAsync(() async {
    for (final (String t, int daysAgo) in titles) {
      final Conversation c = e.store.newConversation()..title = t;
      c.messages.add(Message(role: Role.user, text: t));
      await e.store.save(c);
      c.updatedAt = now.subtract(Duration(days: daysAgo, minutes: 5));
    }
  });
}

/// A voice engine that "hears" a fixed sentence, with a lively waveform.
class FakeVoice extends VoiceBackend {
  void Function(double)? onLevel;

  @override
  Future<void> start({
    required void Function(double level) onLevel,
    required void Function(String text) onText,
  }) async => this.onLevel = onLevel;

  @override
  Future<String> finish() async =>
      'Can you plan a 3 day trip to Dubai for next month';

  @override
  Future<void> cancel() async {}
}

Conversation _demoConversation(_Env e) {
  final Conversation c = e.store.newConversation()
    ..title = 'Weekend trip to the mountains';
  c.messages.addAll(<Message>[
    Message(
      role: Role.user,
      text:
          'Plan a relaxed 2-day trip to the mountains. I like hiking and '
          'good food.',
    ),
    Message(
      role: Role.assistant,
      note: 'Remembered: User enjoys hiking and good food.',
      thinking: 'They want relaxed, so short hikes and long meals.',
      text: '''Here's an easygoing plan:

**Day 1: Arrive and unwind**
- Check in before lunch, eat at a local café
- Gentle 5 km lakeside trail in the afternoon
- Dinner with a view: book a table for sunset

**Day 2: One good hike**
- Early start on a 3–4 hour ridge loop
- Picnic at the summit
- Hot drink and cake in town before heading home

> Tip: pack layers. Mountain weather changes fast.''',
    ),
    Message(role: Role.user, text: 'What should I pack?'),
  ]);
  return c;
}

Future<void> _shot(WidgetTester tester, String name) async {
  await tester.pump(const Duration(milliseconds: 600));
  await expectLater(
    find.byType(EchoApp),
    matchesGoldenFile('goldens/$name.png'),
  );
}

void main() {
  setUpAll(_loadFonts);

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    tester.view.padding = const FakeViewPadding(top: 141, bottom: 102);
    addTearDown(tester.view.reset);
  }

  testWidgets('01 welcome', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester);
    await tester.pumpWidget(e.app(home: const OnboardingScreen()));
    await _shot(tester, '01_welcome');
  });

  testWidgets('02 choose model', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester);
    await tester.pumpWidget(
      e.app(home: const OnboardingScreen(initialStep: OnboardingStep.choose)),
    );
    await _shot(tester, '02_choose');
  });

  testWidgets('03 downloading', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester);
    e.models.debugShowDownload(
      'qwen3.5-2b-q4km',
      812 * 1000 * 1000,
      1300 * 1000 * 1000,
      8.4 * 1000 * 1000,
    );
    await tester.pumpWidget(
      e.app(home: const OnboardingScreen(initialStep: OnboardingStep.download)),
    );
    await _shot(tester, '03_downloading');
  });

  testWidgets('04 chat empty', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester);
    e.models.debugMarkInstalled('qwen3.5-2b-q4km');
    e.settings.activeModelId = 'qwen3.5-2b-q4km';
    e.assistant.debugSetStatus(
      EngineStatus.ready,
      loadedPath: e.models.pathFor(e.settings.activeModelId!),
    );
    await tester.pumpWidget(e.app(home: const ChatScreen()));
    await _shot(tester, '04_chat_empty');
  });

  testWidgets('05 conversation', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester);
    e.models.debugMarkInstalled('qwen3.5-2b-q4km');
    e.settings.activeModelId = 'qwen3.5-2b-q4km';
    e.assistant.debugSetStatus(
      EngineStatus.ready,
      loadedPath: e.models.pathFor(e.settings.activeModelId!),
    );
    e.chat.open(_demoConversation(e));
    await tester.pumpWidget(e.app(home: const ChatScreen()));
    await _shot(tester, '05_conversation');
  });

  testWidgets('06 drawer', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester);
    e.models.debugMarkInstalled('qwen3.5-2b-q4km');
    e.settings.activeModelId = 'qwen3.5-2b-q4km';
    e.assistant.debugSetStatus(
      EngineStatus.ready,
      loadedPath: e.models.pathFor(e.settings.activeModelId!),
    );
    await _sampleChats(tester, e);
    await tester.pumpWidget(e.app(home: const ChatScreen()));
    await tester.tap(find.byTooltip('Chats'));
    await tester.pump(const Duration(milliseconds: 400));
    await _shot(tester, '06_drawer');
  });

  testWidgets('07 model switcher', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester);
    e.models.debugMarkInstalled('qwen3.5-0.8b-q4km');
    e.models.debugMarkInstalled('qwen3.5-2b-q4km');
    e.settings.activeModelId = 'qwen3.5-2b-q4km';
    e.assistant.debugSetStatus(
      EngineStatus.ready,
      loadedPath: e.models.pathFor(e.settings.activeModelId!),
    );
    await tester.pumpWidget(e.app(home: const ChatScreen()));
    await tester.tap(find.text('Auto'));
    await tester.pump(const Duration(milliseconds: 400));
    await _shot(tester, '07_model_switcher');
  });

  testWidgets('08 models', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester);
    e.models.debugMarkInstalled('qwen3.5-0.8b-q4km');
    e.models.debugMarkInstalled('qwen3.5-2b-q4km');
    e.settings.activeModelId = 'qwen3.5-2b-q4km';
    e.models.debugShowDownload(
      'qwen3.5-4b-q4km',
      1100 * 1000 * 1000,
      2800 * 1000 * 1000,
      9.1 * 1000 * 1000,
    );
    await tester.pumpWidget(e.app(home: const ModelsScreen()));
    await _shot(tester, '08_models');
  });

  testWidgets('09 settings', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester);
    await tester.pumpWidget(e.app(home: const SettingsScreen()));
    await _shot(tester, '09_settings');
  });

  testWidgets('10 conversation, dark', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester, appearance: 'dark');
    e.models.debugMarkInstalled('qwen3.5-2b-q4km');
    e.settings.activeModelId = 'qwen3.5-2b-q4km';
    e.assistant.debugSetStatus(
      EngineStatus.ready,
      loadedPath: e.models.pathFor(e.settings.activeModelId!),
    );
    e.chat.open(_demoConversation(e));
    await tester.pumpWidget(e.app(home: const ChatScreen()));
    await _shot(tester, '10_conversation_dark');
  });

  testWidgets('11 memories', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester);
    await tester.runAsync(() async {
      for (final String m in <String>[
        'User\'s name is Sam.',
        'User works as a nurse in Lahore.',
        'User is vegetarian.',
        'User is learning Spanish.',
        'User\'s sister Sara\'s birthday is May 3.',
        'User enjoys hiking and good food.',
      ]) {
        await e.memory.add(m);
      }
    });
    await tester.pumpWidget(e.app(home: const MemoriesScreen()));
    await _shot(tester, '11_memories');
  });

  testWidgets('12 thinking', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester);
    e.models.debugMarkInstalled('qwen3.5-2b-q4km');
    e.settings.activeModelId = 'qwen3.5-2b-q4km';
    e.assistant.debugSetStatus(
      EngineStatus.ready,
      loadedPath: e.models.pathFor(e.settings.activeModelId!),
    );
    final Conversation c = e.store.newConversation()..title = 'Dinner ideas';
    e.chat.debugShowWaiting(
      c,
      'Suggest a quick dinner I can make tonight',
      status: 'Searching your chats…',
    );
    await tester.pumpWidget(e.app(home: const ChatScreen()));
    await _shot(tester, '12_thinking');
  });

  testWidgets('13 warming up', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester);
    e.models.debugMarkInstalled('qwen3.5-2b-q4km');
    e.settings.activeModelId = 'qwen3.5-2b-q4km';
    e.assistant.debugSetStatus(
      EngineStatus.loading,
      loadedPath: e.models.pathFor(e.settings.activeModelId!),
    );
    await tester.pumpWidget(e.app(home: const ChatScreen()));
    await _shot(tester, '13_warming_up');
  });

  testWidgets('14 sources', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester);
    e.models.debugMarkInstalled('qwen3.5-2b-q4km');
    e.settings.activeModelId = 'qwen3.5-2b-q4km';
    e.assistant.debugSetStatus(
      EngineStatus.ready,
      loadedPath: e.models.pathFor(e.settings.activeModelId!),
    );
    final Conversation c = e.store.newConversation()..title = 'Our trip';
    c.messages.addAll(<Message>[
      Message(role: Role.user, text: 'Do you remember the trip we planned?'),
      Message(
        role: Role.assistant,
        text:
            'Yes: your **UAE trip**. We planned Dubai Marina on day 1 and '
            'Abu Dhabi on day 2. Want to pick hotels next?',
        sources: <Source>[
          const Source.memory('User is planning a trip to the UAE.'),
          const Source.chat(
            chatId: 'trip',
            title: 'UAE trip',
            text: 'can you plan trip for uae',
          ),
        ],
      ),
    ]);
    e.chat.open(c);
    await tester.pumpWidget(e.app(home: const ChatScreen()));
    await _shot(tester, '14_sources');
    await tester.tap(find.textContaining('Used 1 memory'));
    await tester.pump(const Duration(milliseconds: 500));
    await _shot(tester, '15_sources_sheet');
  });

  testWidgets('16 temporary chat', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester);
    e.models.debugMarkInstalled('qwen3.5-2b-q4km');
    e.settings.activeModelId = 'qwen3.5-2b-q4km';
    e.assistant.debugSetStatus(
      EngineStatus.ready,
      loadedPath: e.models.pathFor(e.settings.activeModelId!),
    );
    e.chat.newChat(temporary: true);
    await tester.pumpWidget(e.app(home: const ChatScreen()));
    await _shot(tester, '16_temporary_chat');
  });

  testWidgets('17 recording, then edit before sending', (
    WidgetTester tester,
  ) async {
    phone(tester);
    final _Env e = await _env(tester);
    e.models.debugMarkInstalled('qwen3.5-2b-q4km');
    e.settings.activeModelId = 'qwen3.5-2b-q4km';
    e.assistant.debugSetStatus(
      EngineStatus.ready,
      loadedPath: e.models.pathFor(e.settings.activeModelId!),
    );
    e.chat.open(_demoConversation(e));
    await tester.pumpWidget(e.app(home: const ChatScreen()));
    await tester.pump(const Duration(milliseconds: 300));
    // The microphone sits next to send.
    await tester.tap(find.byTooltip('Record a voice message'));
    await tester.pump();
    // Speech: words with short pauses between them, one bar at a time.
    for (int i = 0; i < VoiceInput.bars; i++) {
      final bool pause = i % 17 > 13;
      e.fakeVoice.onLevel!(
        pause
            ? 0.02
            : 0.25 + 0.7 * (math.sin(i * 1.7) * math.sin(i * 0.43)).abs(),
      );
      e.voice.debugPushBar();
    }
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byTooltip('Stop and edit'), findsOneWidget);
    expect(find.byTooltip('Send'), findsOneWidget);
    await _shot(tester, '17_recording');
    await tester.tap(find.byTooltip('Stop and edit'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.text('Can you plan a 3 day trip to Dubai for next month'),
      findsOneWidget,
    );
    expect(find.byTooltip('Send'), findsOneWidget);
    await _shot(tester, '18_voice_text_to_edit');
    e.voice.dispose();
  });

  testWidgets('19 what Echo has learned', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester);
    await tester.runAsync(() async {
      await e.learning.hear('from now on keep your answers short');
      await e.learning.hear('reply in Roman Urdu please');
      await e.learning.needsMore(
        'Explain how compound interest works',
        Effort.heavy,
        because: 'You asked again after Quick answered',
      );
      await e.learning.like(
        'Write a birthday wish for my sister',
        'Happy birthday, Sara! 🎉',
      );
      await e.learning.markReviewed(
        'Merged 2 repeated memories',
        at: DateTime.now().subtract(const Duration(hours: 5)),
      );
    });
    await tester.pumpWidget(e.app(home: const LearningScreen()));
    await _shot(tester, '19_learned');
  });

  testWidgets('20 rating a reply', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester);
    e.models.debugMarkInstalled('qwen3.5-2b-q4km');
    e.settings.activeModelId = 'qwen3.5-2b-q4km';
    e.assistant.debugSetStatus(
      EngineStatus.ready,
      loadedPath: e.models.pathFor(e.settings.activeModelId!),
    );
    e.chat.open(_demoConversation(e));
    await tester.pumpWidget(e.app(home: const ChatScreen()));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('Bad reply').last);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('What was wrong?'), findsOneWidget);
    await _shot(tester, '20_rating');
  });

  testWidgets('21 calculator', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester);
    e.models.debugMarkInstalled('qwen3.5-2b-q4km');
    e.settings.activeModelId = 'qwen3.5-2b-q4km';
    e.assistant.debugSetStatus(
      EngineStatus.ready,
      loadedPath: e.models.pathFor(e.settings.activeModelId!),
    );
    final Conversation c = e.store.newConversation()
      ..title = 'Potato puzzle'
      ..messages.addAll(<Message>[
        Message(
          role: Role.user,
          text:
              'You have 100 kg of potatoes, and 99% of that weight is water. '
              'You leave them out overnight and some of the water '
              'evaporates, so now they are 98% water. How much do the '
              'potatoes weigh now?',
        ),
        Message(
          role: Role.assistant,
          model: 'Balanced',
          calculations: runCalculation(
            '{"steps": ['
            '{"name": "dry_weight", "expr": "100 * 1%", '
            '"meaning": "the part that isn\'t water, kg"},'
            '{"name": "dry_share_now", "expr": "100% - 98%", '
            '"meaning": "share of the new weight that is dry"},'
            '{"name": "new_weight", "expr": "dry_weight / dry_share_now", '
            '"meaning": "weight of the potatoes now, kg"}'
            ']}',
          ),
          text:
              'The potatoes now weigh **50 kg**.\n\n'
              '1. The dry part doesn\'t evaporate: 1% of 100 kg = 1 kg.\n'
              '2. Now that 1 kg is 2% of the total (100% − 98%).\n'
              '3. 1 kg ÷ 0.02 = 50 kg.\n\n'
              'Losing just 1 point of water halves the weight, because the '
              'dry share doubled.',
        ),
      ]);
    e.chat.open(c);
    await tester.pumpWidget(e.app(home: const ChatScreen()));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Calculated 3 steps'));
    await tester.pump(const Duration(milliseconds: 300));
    await _shot(tester, '21_calculator');
  });

  testWidgets('22 waiting for internet', (WidgetTester tester) async {
    phone(tester);
    final _Env e = await _env(tester);
    e.models.debugShowFailure(
      recommendedModel(7.4).id,
      "LlamaException: Failed to download Qwen3.5-0.8B-Q4_K_M.gguf. "
      "(HttpException: SocketException: Failed host lookup: 'huggingface.co' "
      '(OS Error: No address associated with hostname, errno = 7))',
      waiting: true,
    );
    await tester.pumpWidget(
      e.app(home: const OnboardingScreen(initialStep: OnboardingStep.download)),
    );
    expect(find.text('Waiting for internet…'), findsOneWidget);
    await _shot(tester, '22_waiting_for_internet');
  });
}
