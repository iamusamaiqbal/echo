import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:llamadart/llamadart.dart';
import 'package:local_ai/services/agent.dart';
import 'package:local_ai/services/chat_controller.dart';
import 'package:local_ai/services/chat_search.dart';
import 'package:local_ai/services/chat_store.dart';
import 'package:local_ai/services/learning.dart';
import 'package:local_ai/services/memory_store.dart';
import 'package:local_ai/services/review_scheduler.dart';
import 'package:local_ai/services/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'agent_test.dart' show FakeAssistant, FakeShelf;

Memory _mem(String text, int day) =>
    Memory(id: text, text: text, createdAt: DateTime(2026, 1, day));

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('learn'));
  tearDown(() => dir.delete(recursive: true));

  Future<LearningStore> store() =>
      LearningStore.inFile(File('${dir.path}/learning.json'));

  group('hearing preferences', () {
    test('what counts as a preference', () {
      expect(preferencesIn('keep it shorter please'), isNotEmpty);
      expect(preferencesIn('what is the capital of France'), isEmpty);
      expect(preferencesIn('reply in roman urdu')..single, isNotEmpty);
      expect(preferencesIn('no emojis').single.explicit, isTrue);
    });

    test('once is a hint, twice or "always" is a lesson', () async {
      final LearningStore s = await store();
      expect(await s.hear('too long, make it shorter'), isEmpty);
      expect(s.lessons, isEmpty);
      expect(await s.hear('shorter please'), hasLength(1));
      expect(s.lessons.single.kind, LessonKind.length);

      final LearningStore t = await LearningStore.inFile(
        File('${dir.path}/other.json'),
      );
      expect(await t.hear('from now on keep answers shorter'), hasLength(1));
      // Saved and read back.
      await s.saved;
      expect((await store()).lessons.single.text, s.lessons.single.text);
    });

    test('Roman Urdu is recognised, English is not', () {
      expect(looksRomanUrdu('mujhe kal ka plan batao yaar'), isTrue);
      expect(looksRomanUrdu('tell me the plan for tomorrow'), isFalse);
    });
  });

  group('model choices and liked replies', () {
    test('a retried question raises the floor for similar ones', () async {
      final LearningStore s = await store();
      expect(s.effortFloor('explain recursion in python'), Effort.light);
      await s.needsMore(
        'explain recursion in python',
        Effort.heavy,
        because: 'retried',
      );
      expect(s.effortFloor('explain recursion in python simply'), Effort.heavy);
      expect(s.effortFloor('hello there'), Effort.light);
      // The same question again merges instead of adding.
      await s.needsMore(
        'explain recursion in python',
        Effort.heavy,
        because: 'retried',
      );
      expect(s.modelChoices, hasLength(1));
    });

    test('a liked reply is the example for a similar question', () async {
      final LearningStore s = await store();
      await s.like('write a birthday wish for my sister', 'Happy birthday!');
      expect(
        s.exampleFor('write a birthday wish for my brother')?.answer,
        'Happy birthday!',
      );
      expect(s.exampleFor('how do magnets work'), isNull);
      await s.unlike('write a birthday wish for my sister');
      expect(s.likedAnswers, isEmpty);
    });

    test('pruning drops old choices', () async {
      final LearningStore s = await store();
      await s.needsMore(
        'explain recursion in python',
        Effort.heavy,
        because: 'retried',
      );
      expect(
        await s.prune(now: DateTime.now().add(const Duration(days: 90))),
        isNotEmpty,
      );
      expect(s.modelChoices, isEmpty);
    });
  });

  group('memory review', () {
    test('near duplicates keep the newer wording', () {
      final List<Memory> drop = nearDuplicates(<Memory>[
        _mem('User lives in Lahore.', 1),
        _mem('User lives in Lahore, Pakistan.', 2),
        _mem('User has a dog named Max.', 3),
      ]);
      expect(drop.single.text, 'User lives in Lahore.');
    });

    test('the model\'s suggestions are checked before deleting', () {
      final List<Memory> all = <Memory>[
        _mem('User lives in Lahore.', 1),
        _mem('User has a dog named Max.', 2),
        _mem('User likes tea.', 3),
        _mem('User moved and now lives in Karachi.', 4),
        _mem('User works as a nurse.', 5),
        _mem('User is learning Spanish.', 6),
      ];
      // Lahore → Karachi is supported; "dog" has no newer memory about it.
      expect(
        memoriesToDrop(
          '{"duplicates": [], "outdated": [1, 2]}',
          all,
        ).map((Memory m) => m.text),
        <String>['User lives in Lahore.'],
      );
      // Unrelated "duplicates" and out-of-range numbers are ignored.
      expect(
        memoriesToDrop('{"duplicates": [[2, 3], [9, 1]], "outdated": []}', all),
        isEmpty,
      );
      expect(memoriesToDrop('not json', all), isEmpty);
      // Never more than a third, however much the model asks for.
      expect(
        memoriesToDrop(
          '{"duplicates": [], "outdated": [1, 2, 3, 4, 5, 6]}',
          <Memory>[
            for (int i = 1; i <= 6; i++) _mem('User lives in city $i.', i),
          ],
        ).length,
        lessThanOrEqualTo(2),
      );
    });

    test('due once a day', () async {
      final LearningStore s = await store();
      expect(reviewDue(s), isTrue);
      await s.markReviewed('ok');
      expect(reviewDue(s), isFalse);
      expect(
        reviewDue(s, now: DateTime.now().add(const Duration(hours: 21))),
        isTrue,
      );
    });
  });

  group('the controller learns', () {
    late Settings settings;
    late ChatStore chats;
    late MemoryStore memory;
    late ChatSearch search;
    late LearningStore learning;
    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      settings = Settings(await SharedPreferences.getInstance());
      settings.chatHistoryEnabled = false;
      chats = await ChatStore.inDirectory(Directory('${dir.path}/chats'));
      memory = await MemoryStore.inFile(File('${dir.path}/memory.json'));
      search = await ChatSearch.inFile(File('${dir.path}/i.json'), chats);
      learning = await store();
    });

    Future<void> settle(ChatController c) async {
      for (int i = 0; i < 400 && (c.isGenerating || c.isLearning); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await chats.idle;
    }

    String system(List<LlamaChatMessage> p) => p.first.content;

    test('a firm preference shapes every later reply', () async {
      final FakeAssistant a = FakeAssistant(
        (List<LlamaChatMessage> p) =>
            system(p).startsWith('You maintain') ? '{"facts": []}' : 'Sure.',
      );
      final ChatController c = ChatController(
        chats,
        a,
        settings,
        memory,
        search,
        learning: learning,
      );
      c.newChat();
      await c.send('from now on keep your answers short');
      await settle(c);
      expect(c.messages.last.note, startsWith('Learned:'));
      await c.send('what is a black hole');
      await settle(c);
      final String prompt = system(
        a.prompts.lastWhere(
          (List<LlamaChatMessage> p) => system(p).startsWith('You are'),
        ),
      );
      expect(prompt, contains('How this user likes replies'));
      expect(prompt, contains(learning.lessons.single.text));

      // Turned off, nothing learned is used.
      settings.learningEnabled = false;
      await c.send('what is a star');
      await settle(c);
      expect(system(a.prompts.last), isNot(contains('How this user likes')));
    });

    test('👍 becomes the example; 👎 and retry teach routing', () async {
      final FakeAssistant a = FakeAssistant(
        (List<LlamaChatMessage> p) =>
            system(p).startsWith('You maintain') ? '{"facts": []}' : 'Answer.',
      );
      settings.memoryEnabled = false;
      settings.activeModelId = 'qwen3.5-0.8b-q4km';
      a.loaded = '/models/qwen3.5-0.8b-q4km';
      final ChatController c = ChatController(
        chats,
        a,
        settings,
        memory,
        search,
        models: FakeShelf(<String>['qwen3.5-0.8b-q4km', 'qwen3.5-4b-q4km']),
        learning: learning,
      );
      c.newChat();
      await c.send('write a short poem about the rain');
      await settle(c);
      expect(await c.rate(c.messages.last, 1), isNotNull);
      expect(c.messages.last.rating, 1);
      await c.send('write a short poem about the snow');
      await settle(c);
      expect(system(a.prompts.last), contains('A reply this user liked'));

      await c.send('who won the 1987 cricket world cup');
      await settle(c);
      final Message wrong = c.messages.last;
      final String? said = await c.rate(wrong, -1, why: Complaint.madeUp);
      expect(said, isNotNull);
      expect(
        learning.lessons.map((Lesson l) => l.kind),
        contains(LessonKind.accuracy),
      );
      expect(
        learning.effortFloor('who won the 1987 cricket world cup'),
        isNot(Effort.light),
      );

      await c.send('summarise the plot of hamlet');
      await settle(c);
      await c.regenerate();
      await settle(c);
      expect(learning.modelChoices, hasLength(2));
    });

    test('the review tidies memory and is cancelled by a message', () async {
      final FakeAssistant a = FakeAssistant(
        (List<LlamaChatMessage> p) => system(p) == memoryReviewInstruction
            ? '{"duplicates": [], "outdated": [1]}'
            : system(p).startsWith('You maintain')
            ? '{"facts": []}'
            : 'ok',
      );
      // Written directly: adding them one by one would merge them already.
      final File f = File('${dir.path}/review.json');
      await f.writeAsString(
        jsonEncode(<Memory>[
          _mem('User lives in Lahore.', 1),
          _mem('User has a dog named Max.', 2),
          _mem('User has a dog named Max, a beagle.', 3),
          _mem('User moved and now lives in Karachi.', 4),
          _mem('User works as a nurse.', 5),
          _mem('User is learning Spanish.', 6),
        ]),
      );
      memory = await MemoryStore.inFile(f);
      final ChatController c = ChatController(
        chats,
        a,
        settings,
        memory,
        search,
        learning: learning,
      );
      final String? summary = await c.reviewNow();
      expect(summary, contains('Merged 1'));
      expect(summary, contains('Removed 1'));
      expect(
        memory.all.map((Memory m) => m.text),
        isNot(contains('User lives in Lahore.')),
      );
      expect(learning.lastReview, isNotNull);

      settings.learningEnabled = false;
      expect(await c.reviewNow(), isNull);
    });

    test('the scheduler waits for charging and idle', () async {
      final FakeAssistant a = FakeAssistant(
        (_) => '{"duplicates": [], "outdated": []}',
      );
      bool charging = false;
      final ChatController c = ChatController(
        chats,
        a,
        settings,
        memory,
        search,
        learning: learning,
      );
      final ReviewScheduler r = ReviewScheduler(
        c,
        learning,
        settings,
        isCharging: () async => charging,
        idle: Duration.zero,
        checkEvery: const Duration(hours: 1),
      );
      addTearDown(r.dispose);
      expect(await r.check(), isNull);
      charging = true;
      expect(await r.check(), isNotNull);
      // Once a day.
      expect(await r.check(), isNull);
    });
  });
}
