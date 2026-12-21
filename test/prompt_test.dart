import 'package:flutter_test/flutter_test.dart';
import 'package:llamadart/llamadart.dart';
import 'package:local_ai/services/catalog.dart';
import 'package:local_ai/services/chat_controller.dart';
import 'package:local_ai/services/chat_store.dart';

Message user(String t) => Message(role: Role.user, text: t);
Message bot(String t) => Message(role: Role.assistant, text: t);

void main() {
  group('buildPrompt', () {
    test('puts the system prompt first and keeps order', () {
      final List<LlamaChatMessage> p = buildPrompt(
        systemPrompt: 'sys',
        history: <Message>[user('a'), bot('b'), user('c')],
        tokenBudget: 1000,
      );
      expect(p.map((LlamaChatMessage m) => m.roleEnum), <LlamaChatRole>[
        LlamaChatRole.system,
        LlamaChatRole.user,
        LlamaChatRole.assistant,
        LlamaChatRole.user,
      ]);
    });

    test('drops the oldest messages when over budget', () {
      final String long = 'x' * 300;
      final List<LlamaChatMessage> p = buildPrompt(
        systemPrompt: '',
        history: <Message>[
          user(long),
          bot(long),
          user(long),
          bot(long),
          user('q'),
        ],
        // 250 tokens * 3 chars = 750 chars: room for 'q' and two long ones.
        tokenBudget: 250,
      );
      expect(p.length, 1 + 3);
      expect(p[1].roleEnum, LlamaChatRole.user);
      expect(p.last.content, 'q');
    });

    test('never starts the history with an assistant turn', () {
      final String long = 'x' * 300;
      final List<LlamaChatMessage> p = buildPrompt(
        systemPrompt: '',
        history: <Message>[user(long), bot(long), user('q')],
        // ~402 chars: fits 'q' and the reply before it, but not the question
        // that reply answered, so the orphaned reply is dropped as well.
        tokenBudget: 134,
      );
      expect(p.length, 2);
      expect(p.last.content, 'q');
    });

    test('always keeps the newest message, even if huge', () {
      final List<LlamaChatMessage> p = buildPrompt(
        systemPrompt: 'sys',
        history: <Message>[user('x' * 100000)],
        tokenBudget: 100,
      );
      expect(p.length, 2);
    });

    test('skips empty messages', () {
      final List<LlamaChatMessage> p = buildPrompt(
        systemPrompt: 'sys',
        history: <Message>[user('a'), bot(''), user('b')],
        tokenBudget: 1000,
      );
      expect(p.length, 3);
    });
  });

  group('recommendedModel', () {
    test('unknown RAM picks the smallest model', () {
      expect(recommendedModel(null).id, modelCatalog.first.id);
    });
    test('small phones get the small model', () {
      expect(recommendedModel(2.8).id, 'qwen3.5-0.8b-q4km');
    });
    test('6 GB phones get the balanced model', () {
      expect(recommendedModel(5.6).id, 'qwen3.5-2b-q4km');
    });
    test('8 GB phones (reporting ~7.4 GB) get the smart model', () {
      expect(recommendedModel(7.4).id, 'qwen3.5-4b-q4km');
      // Expert is never picked for people; they choose it.
      expect(recommendedModel(15.2).id, 'qwen3.5-4b-q4km');
    });

    test('every model says how accurate it is', () {
      for (final ModelInfo m in modelCatalog) {
        expect(m.accuracy, isNotEmpty, reason: m.name);
      }
    });
  });

  test('chat JSON round-trips', () {
    final Conversation c = Conversation(
      id: '1',
      title: 'Hi',
      updatedAt: DateTime(2026),
      messages: <Message>[
        user('hello'),
        Message(role: Role.assistant, text: 'hey', thinking: 'hmm'),
      ],
    );
    final Conversation back = Conversation.fromJson(c.toJson());
    expect(back.title, 'Hi');
    expect(back.messages[1].thinking, 'hmm');
    expect(back.messages[0].role, Role.user);
  });
}
