import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:llamadart/llamadart.dart';
import 'package:local_ai/services/agent.dart';
import 'package:local_ai/services/assistant.dart';
import 'package:local_ai/services/chat_controller.dart';
import 'package:local_ai/services/chat_search.dart';
import 'package:local_ai/services/chat_store.dart';
import 'package:local_ai/services/memory_store.dart';
import 'package:local_ai/services/reply_notifications.dart';
import 'package:local_ai/services/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

LlamaCompletionChunk _chunk(String text) =>
    LlamaCompletionChunk.fromJson(<String, dynamic>{
      'id': 'x',
      'object': 'chat.completion.chunk',
      'created': 0,
      'model': 'fake',
      'choices': <Map<String, dynamic>>[
        <String, dynamic>{
          'index': 0,
          'delta': <String, dynamic>{'content': text},
        },
      ],
    });

/// A model the test feeds piece by piece, like a real one mid-reply.
class SlowAssistant extends Assistant {
  final List<List<LlamaChatMessage>> prompts = <List<LlamaChatMessage>>[];
  StreamController<LlamaCompletionChunk>? live;

  @override
  bool get isReady => true;

  @override
  Stream<LlamaCompletionChunk> reply(
    List<LlamaChatMessage> messages, {
    required int maxTokens,
    required double temperature,
    required bool thinking,
    Map<String, dynamic>? responseFormat,
  }) {
    prompts.add(messages);
    live = StreamController<LlamaCompletionChunk>();
    return live!.stream;
  }

  void say(String text) => live!.add(_chunk(text));
  void finish() => live?.close();

  @override
  void stop() => finish();
}

void main() {
  test('notification text is plain and short', () {
    expect(
      notificationPreview('**Day 1:** Arrive\n\n- Check in\n- `code`'),
      'Day 1: Arrive Check in code',
    );
    expect(notificationPreview('word ' * 100).length, lessThanOrEqualTo(140));
    final LiveState thinking = liveState('Thinking…', '');
    expect(thinking.step, LiveStep.thinking);
    expect(thinking.body, 'Thinking…');
    expect(thinking.chip, 'Thinking');
    expect(thinking.progress, lessThan(100));
    final LiveState writing = liveState('', 'The Moon pulls');
    expect(writing.step, LiveStep.writing);
    expect(writing.body, 'The Moon pulls');
    expect(writing.progress, inInclusiveRange(100, 299));
    // The bar keeps filling as the reply grows, but never reaches the end.
    final LiveState longer = liveState('', 'The Moon pulls ' * 400);
    expect(longer.progress, greaterThan(writing.progress));
    expect(longer.progress, lessThan(300));
    final LiveState ready = readyState('**Done.** Here it is');
    expect(ready.step, LiveStep.ready);
    expect(ready.progress, 300);
    expect(ready.body, 'Done. Here it is');
  });

  test('a continued reply joins cleanly', () {
    expect(joinContinuation('The Moon pulls', 'on the sea.'), ' on the sea.');
    expect(joinContinuation('The Moon pulls ', 'on the sea.'), 'on the sea.');
    expect(
      joinContinuation('The Moon pulls on the', 'pulls on the sea.'),
      ' sea.',
    );
    expect(joinContinuation('A list:\n', '- one'), '- one');
  });

  group('pausing for the background (iPhone)', () {
    late Directory dir;
    late ChatController c;
    late SlowAssistant a;
    late ChatStore store;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('bg');
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final Settings settings = Settings(await SharedPreferences.getInstance())
        ..chatHistoryEnabled = false
        ..memoryEnabled = false
        ..thinking = false;
      store = await ChatStore.inDirectory(Directory('${dir.path}/chats'));
      a = SlowAssistant();
      c = ChatController(
        store,
        a,
        settings,
        await MemoryStore.inFile(File('${dir.path}/m.json')),
        await ChatSearch.inFile(File('${dir.path}/i.json'), store),
      );
    });
    tearDown(() async {
      for (int i = 0; i < 200 && (c.isGenerating || c.isLearning); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await store.idle;
      c.dispose();
      await dir.delete(recursive: true);
    });

    Future<void> until(bool Function() ok) async {
      for (int i = 0; i < 600 && !ok(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(ok(), isTrue);
    }

    test('writing a reply redraws the reply, not the whole chat', () async {
      c.newChat();
      unawaited(c.send('explain how tides work please'));
      await until(() => a.live != null);
      int screen = 0;
      int reply = 0;
      void onScreen() => screen++;
      void onReply() => reply++;
      c.addListener(onScreen);
      c.typed.addListener(onReply);
      for (final String word
          in 'The Moon pulls on the oceans and the water bulges toward it.'
              .split(' ')) {
        a.say('$word ');
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      await until(() => c.messages.last.text.contains('toward it.'));
      c.removeListener(onScreen);
      c.typed.removeListener(onReply);
      expect(reply, greaterThan(5));
      // Only status changes reach the screen while words arrive.
      expect(screen, lessThanOrEqualTo(2));
      a.finish();
    });

    test('the reply carries on from where it stopped', () async {
      const String partial =
          'The Moon pulls on the oceans, so the water on the side facing it '
          'bulges toward it.';
      c.newChat();
      unawaited(c.send('explain how tides work please'));
      await until(() => a.live != null);
      a.say(partial);
      await until(() => c.messages.last.text == partial);
      final Message reply = c.messages.last;

      c.pauseForBackground();
      await until(() => !c.isGenerating);
      expect(c.pausedReply, same(reply));
      expect(reply.text, partial);

      await c.resumePaused();
      expect(c.isGenerating, isTrue);
      expect(a.prompts.last.first.content, contains('You were interrupted'));
      expect(a.prompts.last.first.content, contains(partial));
      a.say('A second bulge forms on the far side.');
      a.finish();
      await until(() => !c.isGenerating);
      expect(reply.text, '$partial A second bulge forms on the far side.');
      expect(
        c.messages.where((Message m) => m.role == Role.assistant),
        hasLength(1),
      );
      expect(c.pausedReply, isNull);
    });

    test('a reply paused before it began starts again', () async {
      c.newChat();
      unawaited(c.send('explain how tides work please'));
      await until(() => a.live != null);
      c.pauseForBackground();
      await until(() => !c.isGenerating);
      expect(c.messages.last.text, ChatController.pausedText);

      final int before = a.prompts.length;
      await c.resumePaused();
      await until(() => a.prompts.length > before);
      expect(a.prompts.last.first.content, isNot(contains('interrupted')));
      a.say('Tides come from the Moon.');
      a.finish();
      await until(() => !c.isGenerating);
      expect(c.messages.last.text, 'Tides come from the Moon.');
      expect(
        c.messages.where((Message m) => m.role == Role.assistant),
        hasLength(1),
      );
    });

    test('nothing to resume when nothing was paused', () async {
      c.newChat();
      await c.resumePaused();
      expect(c.isGenerating, isFalse);
      expect(a.prompts, isEmpty);
    });
  });
}
