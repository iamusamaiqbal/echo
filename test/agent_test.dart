import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart'
    show CustomPaint, Directionality, SizedBox, TextDirection;
import 'package:flutter_test/flutter_test.dart';
import 'package:local_ai/ui/widgets.dart';
import 'package:local_ai/screens/chat_screen.dart';
import 'package:llamadart/llamadart.dart';
import 'package:local_ai/services/agent.dart';
import 'package:local_ai/services/assistant.dart';
import 'package:local_ai/services/catalog.dart';
import 'package:local_ai/services/chat_controller.dart';
import 'package:local_ai/services/chat_search.dart';
import 'package:local_ai/services/chat_store.dart';
import 'package:local_ai/services/memory_store.dart';
import 'package:local_ai/services/settings.dart';
import 'package:local_ai/services/voice.dart';
import 'package:shared_preferences/shared_preferences.dart';

Memory _m(String text) =>
    Memory(id: text, text: text, createdAt: DateTime(2026));

final DateTime _now = DateTime(2026, 12, 8, 19, 5);

Conversation _chat(
  String id,
  String title,
  List<String> turns, {
  int daysAgo = 1,
}) => Conversation(
  id: id,
  title: title,
  updatedAt: _now.subtract(Duration(days: daysAgo)),
  messages: <Message>[
    for (int i = 0; i < turns.length; i++)
      Message(role: i.isEven ? Role.user : Role.assistant, text: turns[i]),
  ],
);

/// A stand-in for the search model: maps words to dimensions, with a few
/// synonyms, so tests can check the search logic without a 146 MB model.
class FakeEmbedder implements TextEmbedder {
  static const Map<String, String> synonyms = <String, String>{
    'travel': 'trip',
    'journey': 'trip',
    'vacation': 'trip',
    'holiday': 'trip',
    'dubai': 'uae',
    'emirate': 'uae',
    'abu': 'uae',
  };
  int calls = 0;

  @override
  Future<List<double>> embed(String text, {required bool query}) async {
    calls++;
    final List<double> v = List<double>.filled(indexDimensions, 0);
    for (final String w in contentWords(text)) {
      final String k = synonyms[w] ?? w;
      v[k.hashCode % indexDimensions] += 1;
    }
    return v;
  }
}

/// Downloaded models, for the agent to choose from.
class FakeShelf implements ModelShelf {
  FakeShelf(this.ids);
  final List<String> ids;
  @override
  List<ModelInfo> get installedModels =>
      modelCatalog.where((ModelInfo m) => ids.contains(m.id)).toList();
  @override
  String? pathFor(String id) => ids.contains(id) ? '/models/$id' : null;
}

/// A model that answers from a script, recording every prompt it gets.
class FakeAssistant extends Assistant {
  FakeAssistant(this.answer, {this.onlyThinksWhenThinking = false});
  final String Function(List<LlamaChatMessage> prompt) answer;

  /// Mimics a small model that thinks until it runs out of room.
  final bool onlyThinksWhenThinking;
  final List<bool> thinkingCalls = <bool>[];
  final List<List<LlamaChatMessage>> prompts = <List<LlamaChatMessage>>[];

  final List<String> loads = <String>[];
  String? loaded;

  @override
  bool get isReady => true;

  @override
  Future<void> load(String path) async {
    loads.add(path);
    loaded = path;
  }

  @override
  bool isLoaded(String path) => loaded == path;

  @override
  Stream<LlamaCompletionChunk> reply(
    List<LlamaChatMessage> messages, {
    required int maxTokens,
    required double temperature,
    required bool thinking,
    Map<String, dynamic>? responseFormat,
  }) {
    prompts.add(messages);
    thinkingCalls.add(thinking);
    final bool thinkOnly = onlyThinksWhenThinking && thinking;
    return Stream<LlamaCompletionChunk>.value(
      LlamaCompletionChunk.fromJson(<String, dynamic>{
        'id': 'x',
        'object': 'chat.completion.chunk',
        'created': 0,
        'model': 'fake',
        'choices': <Map<String, dynamic>>[
          <String, dynamic>{
            'index': 0,
            'delta': thinkOnly
                ? <String, dynamic>{'thinking': 'Hmm, wait, let me think…'}
                : <String, dynamic>{'content': answer(messages)},
          },
        ],
      }),
    );
  }
}

String _system(List<LlamaChatMessage> p) => p.first.content;

void main() {
  test('LaTeX from small models reads as plain text', () {
    const String reply = r'''Initial state:
- Total weight = $100 \text{ kg}$
- Water percentage = $99\%$ ($99 \text{ kg}$)
- The solids are still **$1 \text{ kg}$**.

$$ \frac{1 \text{ kg}}{0.02} = 50 \text{ kg} $$
That is $2 \times 25$.''';
    expect(plainMath(reply), '''Initial state:
- Total weight = 100 kg
- Water percentage = 99% (99 kg)
- The solids are still **1 kg**.

(1 kg)/0.02 = 50 kg

That is 2 × 25.''');
    // Prices and code are left alone.
    expect(plainMath(r'It costs $5 or $10.'), r'It costs $5 or $10.');
    const String code = '```bash\necho \$HOME \\n\n```';
    expect(plainMath(code), code);
  });

  group('memory commands', () {
    test('remember and forget', () {
      final MemoryCommand? r = parseMemoryCommand(
        "Remember that my sister's birthday is May 3",
      );
      expect(r, isA<RememberCommand>());
      expect(r!.subject, "my sister's birthday is May 3");
      final MemoryCommand? f = parseMemoryCommand('Forget my address');
      expect(f, isA<ForgetCommand>());
      expect(f!.subject, 'my address');
    });

    test('questions are not commands', () {
      expect(parseMemoryCommand('Do you remember my name?'), isNull);
      expect(parseMemoryCommand('remember my name?'), isNull);
      expect(parseMemoryCommand('What is the capital of France'), isNull);
    });

    test('first person becomes a fact about the user', () {
      expect(
        toUserFact("my sister's birthday is May 3"),
        "User's sister's birthday is May 3.",
      );
      expect(toUserFact('I live in Lahore'), 'User lives in Lahore.');
      expect(toUserFact("I'm vegetarian"), 'User is vegetarian.');
    });
  });

  test('parseFacts tolerates stray text', () {
    expect(parseFacts('Sure! {"facts": ["User is a nurse."]} Done.'), <String>[
      'User is a nurse.',
    ]);
    expect(parseFacts('{"facts": []}'), isEmpty);
    expect(parseFacts('no json here'), isEmpty);
  });

  test('typewriter speeds up when behind and never stalls', () {
    expect(typewriterStep(0), 0);
    expect(typewriterStep(3), 1);
    expect(typewriterStep(240), 20);
  });

  group('MemoryStore', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('mem'));
    tearDown(() => dir.delete(recursive: true));

    test('dedupes, updates, forgets and persists', () async {
      final File f = File('${dir.path}/memory.json');
      final MemoryStore s = await MemoryStore.inFile(f);
      expect(await s.add('User lives in Lahore.'), isNotNull);
      expect(await s.add('User lives in Lahore'), isNull);
      expect(await s.add("User's dog is called Max."), isNotNull);
      expect(s.length, 2);

      final MemoryStore reloaded = await MemoryStore.inFile(f);
      expect(
        reloaded.all.map((Memory m) => m.text),
        contains("User's dog is called Max."),
      );

      expect(await reloaded.forget('my dog'), 1);
      expect(reloaded.length, 1);
      await reloaded.clear();
      expect(reloaded.isEmpty, isTrue);
    });

    test('relevant picks matching memories when there are many', () async {
      final MemoryStore s = await MemoryStore.inFile(
        File('${dir.path}/m.json'),
      );
      const List<String> others = <String>[
        'User lives in Lahore.',
        'User works as a nurse.',
        "User's dog is called Max.",
        'User is learning Spanish.',
        'User prefers metric units.',
        'User plays cricket on Sundays.',
        "User's sister is named Sara.",
        'User drives a blue Corolla.',
        'User is training for a marathon.',
        'User loves Italian food.',
        'User reads science fiction.',
        'User wakes up at six.',
        'User has two kids.',
        'User studies part-time for an MBA.',
      ];
      for (final String o in others) {
        await s.add(o);
      }
      await s.add('User is allergic to peanuts.');
      final List<Memory> r = s.relevant('any snacks with peanuts?', limit: 3);
      expect(r.first.text, 'User is allergic to peanuts.');
    });
  });

  group('commands, relevance and tidy replies', () {
    test('memory removal and corrections', () {
      expect(
        parseMemoryCommand(
          'could you please update your memory and remove this dog memory',
        )?.subject,
        'dog',
      );
      expect(
        parseMemoryCommand("there's is no dog named max"),
        isA<ForgetCommand>(),
      );
      expect(parseMemoryCommand("I don't have a dog")?.subject, 'dog');
      expect(parseMemoryCommand('remove this from your memory'), isNull);
    });

    test('leaked example facts are recognised in any wording', () {
      expect(isLeakedExampleFact("User's dog is called Max."), isTrue);
      expect(isLeakedExampleFact('User has a dog named Max.'), isTrue);
      expect(
        isLeakedExampleFact('User plans to travel to Japan in May.'),
        isTrue,
      );
      expect(isLeakedExampleFact('User lives in Lahore.'), isFalse);
    });

    test('renaming the assistant', () {
      final MemoryCommand? r = parseMemoryCommand(
        'Echo looks good. your name is echo from now on',
      );
      expect(r, isA<RenameCommand>());
      expect(r!.subject, 'Echo');
      expect(parseMemoryCommand('I will call you Nova'), isA<RenameCommand>());
      expect(parseMemoryCommand('your name is weird'), isNull);
      expect(parseMemoryCommand("what's your name?"), isNull);
    });

    test('only messages about the user are learned from', () {
      expect(worthLearningFrom('my sister Sara lives in Karachi'), isTrue);
      expect(worthLearningFrom("I'm a nurse in Lahore"), isTrue);
      expect(worthLearningFrom('can you plan a trip to Dubai'), isFalse);
      expect(
        worthLearningFrom("leave the trip i don't want that nooww"),
        isFalse,
      );
      expect(worthLearningFrom('Echo looks good. your name is echo'), isFalse);
    });

    test('a dangling bullet is removed', () {
      expect(
        tidyReply('Here are 5 gift ideas:\n\n*'),
        startsWith('Here are 5 gift ideas:\n\n_I stopped'),
      );
      expect(tidyReply('Done.\n- '), 'Done.');
      expect(tidyReply('* one\n* two'), '* one\n* two');
    });

    test('questions about the user get every memory', () async {
      final Directory d = await Directory.systemTemp.createTemp('rel');
      final MemoryStore s = await MemoryStore.inFile(File('${d.path}/m.json'));
      await s.add("User's dog is called Max.");
      await s.add('User lives in Lahore.');
      expect(s.relevant('Give me gift ideas for a friend'), isEmpty);
      expect(s.relevant('what do you know about me?'), hasLength(2));
      expect(
        s.relevant('what should I feed my dog?').single.text,
        contains('dog'),
      );
      await d.delete(recursive: true);
    });
  });

  group('planReply (one prompt, the model reads the conversation)', () {
    test('notes come first, rules after, and only a few of them', () {
      final AgentPlan plan = planReply(
        profile: const UserProfile(name: 'Sam', tone: 'direct'),
        memories: <Memory>[for (int i = 0; i < 20; i++) _m('Fact number $i.')],
        pastChats: <PastChat>[
          for (int i = 0; i < 6; i++)
            PastChat(
              chatId: 'c$i',
              title: 'Chat $i',
              when: _now.subtract(const Duration(days: 1)),
              userText: 'plan a trip to the UAE',
              replyText: 'Day 1: Dubai Marina.',
            ),
        ],
        chatSummary: 'User is choosing hotels in Dubai.',
        now: _now,
        creativity: 0.7,
      );
      final String s = plan.systemPrompt;
      expect('Fact number'.allMatches(s).length, maxMemoriesInPrompt);
      expect(
        'plan a trip to the UAE'.allMatches(s).length,
        maxPastChatsInPrompt,
      );
      expect(s, contains('Yesterday, in "Chat 0"'));
      expect(s, contains('Earlier in this chat (summary): User is choosing'));
      expect(s.indexOf('Fact number'), lessThan(s.indexOf('Work out what')));
      expect(s, contains('Never invent'));
      expect(
        plan.sources,
        hasLength(maxMemoriesInPrompt + maxPastChatsInPrompt),
      );
      expect(plan.sources.last.chatId, 'c2');
      expect(plan.temperature, 0.7);
    });

    test('no keyword routing: same rules whatever the message', () {
      final AgentPlan a = planReply(
        profile: const UserProfile(),
        memories: const <Memory>[],
        now: _now,
        creativity: 0.7,
      );
      expect(a.systemPrompt, isNot(contains('casual conversation')));
      expect(a.systemPrompt, contains('a short follow-up continues'));
    });

    test('temporary chats say so and carry no notes', () {
      final AgentPlan t = planReply(
        profile: const UserProfile(),
        memories: const <Memory>[],
        temporary: true,
        now: _now,
        creativity: 0.7,
      );
      expect(t.systemPrompt, contains('temporary chat'));
      expect(t.sources, isEmpty);
    });
  });

  group('query rewriting helpers', () {
    test('cleanQuery strips labels and quotes', () {
      expect(
        cleanQuery('Query: "hotels for UAE trip"\nmore'),
        'hotels for UAE trip',
      );
      expect(cleanQuery(''), isNull);
    });
    test('fallbackQuery adds the previous user message', () {
      expect(
        fallbackQuery('what about hotels?', <String>['plan a uae trip']),
        'what about hotels? plan a uae trip',
      );
      expect(fallbackQuery('hi', const <String>[]), 'hi');
    });
  });

  test('keyword fallback finds the trip chat even when titled hello', () {
    final List<PastChat> r = recallFromChats(
      query: 'do you remember the trip we planned',
      chats: <Conversation>[
        _chat('a', 'hello', <String>[
          'hello',
          'Hi!',
          'can you plan trip for uae',
          'Day 1: Dubai Marina.',
        ]),
        _chat('b', 'Pasta', <String>['how do I make carbonara', 'Eggs…']),
      ],
    );
    expect(r, hasLength(1));
    expect(r.first.userText, 'can you plan trip for uae');
    expect(r.first.replyText, contains('Dubai Marina'));
  });

  test('greeting titles are replaced by the first real request', () {
    expect(shouldRetitle('hello', 'can you plan trip for uae'), isTrue);
    expect(shouldRetitle('hello', 'thanks'), isFalse);
    expect(shouldRetitle('UAE trip ideas', 'what about Oman?'), isFalse);
  });

  group('ChatSearch (reference chat history)', () {
    late Directory dir;
    late ChatStore store;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('search');
      store = await ChatStore.inDirectory(Directory('${dir.path}/chats'));
      await store.save(
        _chat('trip', 'hello', <String>[
          'hello',
          'Hi! How can I help?',
          'can you plan a vacation in Dubai',
          'Day 1: Dubai Marina. Day 2: Abu Dhabi.',
        ]),
      );
      await store.save(
        _chat('food', 'Pasta', <String>[
          'how do I make carbonara',
          'Eggs, pecorino, guanciale.',
        ]),
      );
    });
    tearDown(() => dir.delete(recursive: true));

    test('finds by meaning, not shared words', () async {
      final ChatSearch s = await ChatSearch.inFile(
        File('${dir.path}/index.json'),
        store,
        embedder: FakeEmbedder(),
        minScore:
            0.3, // The word-count stand-in scores lower than a real model.
      );
      await s.indexAll();
      expect(s.indexedCount, 3);
      // "journey" and "emirates" appear nowhere in the trip chat.
      final List<PastChat> r = await s.find('my journey to the emirates');
      expect(r.map((PastChat c) => c.chatId), <String>['trip']);
      expect(r.first.replyText, contains('Dubai Marina'));
      expect(
        await s.find('my journey to the emirates', exclude: 'trip'),
        isEmpty,
      );
    });

    test(
      'index persists, skips unchanged chats and forgets deleted ones',
      () async {
        final FakeEmbedder e = FakeEmbedder();
        final ChatSearch s = await ChatSearch.inFile(
          File('${dir.path}/index.json'),
          store,
          embedder: e,
        );
        await s.indexAll();
        final int first = e.calls;
        final ChatSearch again = await ChatSearch.inFile(
          File('${dir.path}/index.json'),
          store,
          embedder: e,
        );
        await again.indexAll();
        expect(e.calls, first); // nothing re-embedded
        await store.delete(
          store.conversations.firstWhere((Conversation c) => c.id == 'trip'),
        );
        expect(again.indexedCount, 1);
        await again.saved;
        await s.saved;
      },
    );

    test('without the search model it falls back to keywords', () async {
      final ChatSearch s = await ChatSearch.inFile(
        File('${dir.path}/i.json'),
        store,
      );
      expect(s.semantic, isFalse);
      expect((await s.find('carbonara recipe')).single.chatId, 'food');
    });
  });

  group('ChatController', () {
    late Directory dir;
    late ChatStore store;
    late MemoryStore memory;
    late Settings settings;
    late ChatSearch search;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('ctl');
      SharedPreferences.setMockInitialValues(<String, Object>{});
      settings = Settings(await SharedPreferences.getInstance());
      store = await ChatStore.inDirectory(Directory('${dir.path}/chats'));
      memory = await MemoryStore.inFile(File('${dir.path}/memory.json'));
      search = await ChatSearch.inFile(
        File('${dir.path}/index.json'),
        store,
        embedder: FakeEmbedder(),
        minScore: 0.3,
      );
      await store.save(
        _chat('trip', 'hello', <String>[
          'hello',
          'Hi!',
          'can you plan a vacation in Dubai',
          'Day 1: Dubai Marina.',
        ]),
      );
      await search.indexAll();
    });
    tearDown(() => dir.delete(recursive: true));

    Future<void> settle(ChatController c) async {
      for (int i = 0; i < 400 && (c.isGenerating || c.isLearning); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await store.idle;
      await search.saved;
    }

    test(
      'a follow-up is rewritten, then searched, and sources are shown',
      () async {
        final FakeAssistant a = FakeAssistant((List<LlamaChatMessage> p) {
          final String sys = _system(p);
          if (sys == queryRewriteInstruction) return 'emirates journey hotels';
          if (sys.startsWith('You maintain')) return '{"facts": []}';
          return 'Here are some hotels.';
        });
        final ChatController c = ChatController(
          store,
          a,
          settings,
          memory,
          search,
        );
        c.newChat();
        await c.send('I want to go back to the emirates');
        await settle(c);
        await c.send('what about hotels?');
        await settle(c);
        final List<LlamaChatMessage> rewrite = a.prompts.lastWhere(
          (List<LlamaChatMessage> p) => _system(p) == queryRewriteInstruction,
        );
        // The rewrite sees the conversation, so it can resolve "what about".
        expect(rewrite.last.content, contains('emirates'));
        expect(rewrite.last.content, contains('what about hotels?'));
        final List<LlamaChatMessage> answer = a.prompts.lastWhere(
          (List<LlamaChatMessage> p) => _system(p).startsWith('You are Echo'),
        );
        expect(_system(answer), contains('can you plan a vacation in Dubai'));
        final Message reply = c.messages.last;
        expect(reply.text, 'Here are some hotels.');
        expect(reply.sources.single.chatId, 'trip');
      },
    );

    test('renaming the assistant and removing a wrong memory', () async {
      final FakeAssistant a = FakeAssistant((List<LlamaChatMessage> p) {
        if (_system(p).startsWith('You maintain')) {
          return '{"facts": ["User\'s name is Echo."]}';
        }
        return 'Hi!';
      });
      settings.chatHistoryEnabled = false;
      await memory.add("User's dog is called Max.");
      await memory.add("User's name is Echo.");
      final ChatController c = ChatController(
        store,
        a,
        settings,
        memory,
        search,
      );
      c.newChat();
      await c.send('Echo looks good. your name is echo from now on');
      await settle(c);
      expect(settings.assistantName, 'Echo');
      expect(c.messages.last.note, 'Name changed to Echo');
      await c.send("there's is no dog named max");
      await settle(c);
      expect(memory.all, isEmpty);
      await c.send('what is your name');
      await settle(c);
      expect(_system(a.prompts.last), startsWith('You are Echo'));
      // Nothing about the assistant's name was saved as a fact about the user.
      expect(memory.all, isEmpty);
    });

    test(
      'a reply that only thought is answered again without thinking',
      () async {
        final FakeAssistant a = FakeAssistant(
          (List<LlamaChatMessage> p) => _system(p).startsWith('You maintain')
              ? '{"facts": []}'
              : 'Hello!',
          onlyThinksWhenThinking: true,
        );
        settings.thinking = true;
        settings.chatHistoryEnabled = false;
        final ChatController c = ChatController(
          store,
          a,
          settings,
          memory,
          search,
        );
        c.newChat();
        // A greeting is answered without thinking at all.
        await c.send('hellos');
        await settle(c);
        expect(c.messages.last.text, 'Hello!');
        expect(a.thinkingCalls, <bool>[false]);
        // A hard question thinks; when that leaves no answer, it answers
        // again without thinking.
        await c.send('explain why the sky is blue');
        await settle(c);
        expect(c.messages.last.text, 'Hello!');
        expect(a.thinkingCalls.sublist(1), <bool>[true, false]);
        // Quick never thinks.
        settings.activeModelId = 'qwen3.5-0.8b-q4km';
        final int before = a.thinkingCalls.length;
        await c.send('explain why the sea is blue');
        await settle(c);
        expect(a.thinkingCalls.sublist(before), <bool>[false]);
      },
    );

    test('the agent hands each message to the right model', () async {
      final FakeAssistant a = FakeAssistant(
        (List<LlamaChatMessage> p) =>
            _system(p).startsWith('You maintain') ? '{"facts": []}' : 'ok',
      );
      settings.chatHistoryEnabled = false;
      settings.memoryEnabled = false;
      settings.activeModelId = 'qwen3.5-0.8b-q4km';
      a.loaded = '/models/qwen3.5-0.8b-q4km';
      final ChatController c = ChatController(
        store,
        a,
        settings,
        memory,
        search,
        models: FakeShelf(<String>[
          'qwen3.5-0.8b-q4km',
          'qwen3.5-2b-q4km',
          'qwen3.5-4b-q4km',
        ]),
      );
      c.newChat();
      await c.send('hello');
      await settle(c);
      expect(a.loads, isEmpty, reason: 'Quick handles small talk');
      expect(c.messages.last.model, 'Quick');

      await c.send('explain why my code throws a null error in a loop');
      await settle(c);
      expect(a.loads.last, '/models/qwen3.5-4b-q4km');
      expect(c.messages.last.model, 'Smart');
      expect(a.thinkingCalls.last, isTrue);

      // A follow-up stays on Smart: no reload for every message, and the
      // whole chat is in the prompt whichever model reads it.
      await c.send('make it shorter please');
      await settle(c);
      expect(a.loads, hasLength(1));
      expect(
        a.prompts.last.map((LlamaChatMessage m) => m.content).join(),
        contains('null error'),
      );

      // Small talk goes back to the fast model.
      await c.send('thanks!');
      await settle(c);
      expect(a.loads.last, '/models/qwen3.5-0.8b-q4km');
      expect(settings.activeModelId, 'qwen3.5-0.8b-q4km');

      // Picking a model by hand turns routing off.
      settings.autoModel = false;
      await c.send('explain why the sky is blue');
      await settle(c);
      expect(a.loads.last, '/models/qwen3.5-0.8b-q4km');
      expect(c.messages.last.model, isEmpty);
    });

    test('when to think, and which model answers', () {
      expect(judgeEffort('hello'), Effort.light);
      expect(judgeEffort('hellos'), Effort.light);
      expect(judgeEffort("what's your name"), Effort.light);
      expect(judgeEffort('thanks!', followUp: true), Effort.light);
      expect(judgeEffort('make it 5 days', followUp: true), Effort.normal);
      expect(judgeEffort('give me 5 gift ideas for a friend'), Effort.normal);
      expect(judgeEffort('what is 23 * 47'), Effort.heavy);
      expect(judgeEffort('plan a 3 day trip to Dubai'), Effort.heavy);
      expect(thinkingRunaway('Let me see. The user said hi.'), isFalse);
      expect(thinkingRunaway('Wait, ' * 6), isTrue);
      expect(thinkingRunaway('x' * (maxThinkingChars + 1)), isTrue);

      const Map<String, int> all = <String, int>{'q': 0, 'b': 1, 's': 2};
      String? pick(Map<String, int> m, String loaded, Effort e) =>
          chooseModel(installed: m, loaded: loaded, effort: e);
      expect(pick(all, 'q', Effort.light), 'q');
      expect(pick(all, 'q', Effort.normal), 'b');
      expect(pick(all, 'q', Effort.heavy), 's');
      // Close enough: no reload.
      expect(pick(all, 'b', Effort.light), 'b');
      expect(pick(all, 's', Effort.normal), 's');
      // Far stronger than needed: back to the fast one.
      expect(pick(all, 's', Effort.light), 'q');
      // Only Quick and Smart: everyday questions go to Smart.
      const Map<String, int> two = <String, int>{'q': 0, 's': 2};
      expect(pick(two, 'q', Effort.normal), 's');
      expect(pick(two, 's', Effort.light), 'q');
      // Only small models: the strongest there is.
      expect(pick(const <String, int>{'q': 0, 'b': 1}, 'q', Effort.heavy), 'b');
      // With Expert: hard questions go to it; everyday ones don't.
      const Map<String, int> withExpert = <String, int>{
        'q': 0,
        'b': 1,
        's': 2,
        'x': 3,
      };
      expect(pick(withExpert, 's', Effort.heavy), 'x');
      expect(pick(withExpert, 'q', Effort.normal), 'b');
      expect(pick(withExpert, 'x', Effort.light), 'q');
    });

    test('unrelated memories stay out of the prompt', () async {
      final FakeAssistant a = FakeAssistant(
        (List<LlamaChatMessage> p) =>
            _system(p).startsWith('You maintain') ? '{"facts": []}' : 'ok',
      );
      settings.chatHistoryEnabled = false;
      await memory.add('User is planning a trip to Dubai.');
      await memory.add('User is allergic to peanuts.');
      final ChatController c = ChatController(
        store,
        a,
        settings,
        memory,
        search,
      );
      c.newChat();
      await c.send('Give me 5 thoughtful birthday gift ideas for a friend');
      await settle(c);
      expect(_system(a.prompts.last), isNot(contains('Dubai')));
      expect(c.messages.last.sources, isEmpty);
      await c.send('what hotels are good on my Dubai trip?');
      await settle(c);
      final String sys = _system(
        a.prompts.lastWhere(
          (List<LlamaChatMessage> p) => _system(p).startsWith('You are'),
        ),
      );
      expect(sys, contains('trip to Dubai'));
      expect(sys, isNot(contains('peanuts')));
    });

    test('long chats are summarized, not cut off', () async {
      final FakeAssistant a = FakeAssistant((List<LlamaChatMessage> p) {
        if (_system(p) == compactionInstruction) {
          return 'User is planning a UAE trip in May.';
        }
        if (_system(p).startsWith('You maintain')) return '{"facts": []}';
        return 'ok';
      });
      settings.chatHistoryEnabled = false;
      settings.memoryEnabled = false;
      final ChatController c = ChatController(
        store,
        a,
        settings,
        memory,
        search,
      );
      final Conversation conv = _chat('long', 'UAE', <String>[
        for (int i = 0; i < 24; i++) '${'word ' * 120}$i',
      ]);
      c.open(conv);
      await c.send('and the budget?');
      await settle(c);
      expect(conv.summary, 'User is planning a UAE trip in May.');
      expect(conv.summarizedCount, greaterThan(0));
      final List<LlamaChatMessage> answer = a.prompts.last;
      expect(_system(answer), contains('Earlier in this chat (summary)'));
      expect(answer.last.content, 'and the budget?');
    });

    test(
      'temporary chats are not saved, searched, learned from or indexed',
      () async {
        final FakeAssistant a = FakeAssistant((_) => 'Sure.');
        final ChatController c = ChatController(
          store,
          a,
          settings,
          memory,
          search,
        );
        await memory.add('User lives in Lahore.');
        c.newChat(temporary: true);
        expect(c.isTemporary, isTrue);
        await c.send('I just moved to Karachi and I love it here');
        await settle(c);
        expect(
          a.prompts,
          hasLength(1),
        ); // only the reply: no search, no learning
        expect(_system(a.prompts.single), isNot(contains('Lahore')));
        expect(store.conversations.map((Conversation x) => x.id), <String>[
          'trip',
        ]);
        expect(c.messages.last.sources, isEmpty);
      },
    );
  });

  group('voice input', () {
    test('records, shows levels and hands back the words', () async {
      final _Voice b = _Voice('  plan my trip  ');
      final VoiceInput v = VoiceInput(() => b);
      expect(await v.start(), isTrue);
      expect(v.state, VoiceState.recording);
      // Many readings between bars become one bar: the loudest.
      b.level!(0.3);
      b.level!(0.8);
      b.level!(0.5);
      v.debugPushBar();
      expect(v.levels.last, 0.8);
      // No readings: the last bar fades instead of jumping.
      v.debugPushBar();
      expect(v.levels.last, 0.4);
      // Background noise shows as a dot.
      b.level!(0.03);
      v.debugPushBar();
      expect(v.levels.last, 0);
      expect(v.levels, hasLength(VoiceInput.bars));
      expect(await v.finish(), 'plan my trip');
      expect(v.state, VoiceState.idle);
      v.dispose();
    });

    testWidgets('the recording wave moves, and swells with the voice', (
      WidgetTester tester,
    ) async {
      final _Voice b = _Voice('hi');
      final VoiceInput v = VoiceInput(() => b);
      await tester.runAsync(v.start);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(width: 300, child: VoiceWave(voice: v)),
        ),
      );
      VoiceRibbonPainter painter() =>
          tester
                  .widget<CustomPaint>(
                    find.descendant(
                      of: find.byType(VoiceWave),
                      matching: find.byType(CustomPaint),
                    ),
                  )
                  .painter!
              as VoiceRibbonPainter;
      await tester.pump(const Duration(milliseconds: 16));
      final double t0 = painter().t;
      await tester.pump(const Duration(milliseconds: 500));
      expect(painter().t, greaterThan(t0));
      expect(painter().level, 0);
      b.level!(0.9);
      v.debugPushBar();
      await tester.pump(const Duration(milliseconds: 300));
      expect(painter().level, greaterThan(0.5));
      await tester.runAsync(v.cancel);
      await tester.pumpWidget(const SizedBox());
      v.dispose();
    });

    test('silence just returns; a denied microphone explains itself', () async {
      final VoiceInput quiet = VoiceInput(() => _Voice(''));
      await quiet.start();
      expect(await quiet.finish(), isNull);
      expect(quiet.error, isNull);
      final VoiceInput denied = VoiceInput(() => _Voice('x', deny: true));
      expect(await denied.start(), isFalse);
      expect(denied.error, contains('microphone'));
      quiet.dispose();
      denied.dispose();
    });

    test('long recordings are cut into clips the model handles well', () {
      // 61 s of 16 kHz mono 16-bit audio.
      final Uint8List wav = wavBytes(
        Uint8List(16000 * 2 * 61),
        sampleRate: 16000,
      );
      final List<Uint8List> clips = splitWav(wav, 25);
      expect(clips, hasLength(3));
      final List<int> seconds = <int>[
        for (final Uint8List c in clips) readWavInfo(c)!.dataLength ~/ 32000,
      ];
      expect(seconds, <int>[25, 25, 11]);
      expect(
        splitWav(wavBytes(Uint8List(32000), sampleRate: 16000), 25),
        hasLength(1),
      );
      expect(splitWav(Uint8List.fromList(<int>[1, 2, 3]), 25), hasLength(1));
    });
  });

  group('memories only hold what the user said', () {
    const String msg = 'can you plan a trip to Dubai for me';
    test('the facts from the real chat', () {
      expect(groundedIn('User is planning a trip to Dubai.', msg), isTrue);
      expect(
        groundedIn('User is planning a trip to Dubai for May.', msg),
        isFalse,
      );
      expect(groundedIn("User's dog is called Max.", msg), isFalse);
    });
    test('ordinary facts still get through', () {
      expect(
        groundedIn(
          "User's sister Sara lives in Karachi.",
          'my sister Sara lives in Karachi',
        ),
        isTrue,
      );
      expect(
        groundedIn('User works as a nurse in Lahore.', "I'm a nurse in Lahore"),
        isTrue,
      );
      expect(
        groundedIn(
          'User enjoys hiking and good food.',
          'I love hiking and good food',
        ),
        isTrue,
      );
      expect(groundedIn('User is 34 years old.', 'I turned 34 today'), isTrue);
      expect(groundedIn('User is 35 years old.', 'I turned 34 today'), isFalse);
    });
    test('the extraction prompt has no sample facts to copy', () {
      final String p = memoryExtractionPrompt(const <Memory>[]);
      expect(p, isNot(contains('Max')));
      expect(p, isNot(contains('Japan')));
      expect(isLeakedExampleFact("User's dog is called Max."), isTrue);
    });
  });
}

class _Voice extends VoiceBackend {
  _Voice(this.text, {this.deny = false});
  final String text;
  final bool deny;
  void Function(double)? level;

  @override
  Future<void> start({
    required void Function(double level) onLevel,
    required void Function(String text) onText,
  }) async {
    if (deny) throw const VoicePermissionException();
    level = onLevel;
  }

  @override
  Future<String> finish() async => text;

  @override
  Future<void> cancel() async {}
}
