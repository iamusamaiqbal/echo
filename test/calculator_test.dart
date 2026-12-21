import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:llamadart/llamadart.dart';
import 'package:local_ai/services/calculator.dart';
import 'package:local_ai/services/chat_controller.dart';
import 'package:local_ai/services/chat_search.dart';
import 'package:local_ai/services/chat_store.dart';
import 'package:local_ai/services/memory_store.dart';
import 'package:local_ai/services/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'agent_test.dart' show FakeAssistant;

void main() {
  group('evaluate', () {
    test('arithmetic, precedence, brackets and powers', () {
      expect(evaluate('1 + 2 * 3'), 7);
      expect(evaluate('(1 + 2) * 3'), 9);
      expect(evaluate('2 ^ 3 ^ 2'), 512);
      expect(evaluate('-2 ^ 2'), 4);
      expect(evaluate('10 - 4 - 3'), 3);
      expect(evaluate('100 / 4 / 5'), 5);
      expect(evaluate('1 ÷ 0.02'), closeTo(50, 1e-9));
      expect(evaluate('3 × 4 − 2'), 10);
      expect(evaluate('1,250 * 2'), 2500);
      expect(evaluate('2.5e3 + .5'), 2500.5);
    });

    test('percent, names and functions', () {
      expect(evaluate('40 * 25%'), 10);
      expect(evaluate('200 * (1 + 5%) ^ 2'), closeTo(220.5, 1e-9));
      expect(evaluate('solids / 0.02', <String, double>{'solids': 1}), 50);
      expect(evaluate('sqrt(144) + abs(-3)'), 15);
      expect(evaluate('round(2 / 3, 2)'), 0.67);
      expect(evaluate('max(3, 9, 4) - min(3, 9, 4)'), 6);
      expect(evaluate('sin(30)'), closeTo(0.5, 1e-12));
      expect(evaluate('log(1000)'), closeTo(3, 1e-12));
      expect(evaluate('2 * pi'), closeTo(6.283185307, 1e-9));
    });

    test('nothing but arithmetic runs', () {
      for (final String bad in <String>[
        '1 / 0',
        'sqrt(-1)',
        '2 +',
        '(1 + 2',
        'x + 1',
        'print(1)',
        'import dart:io',
        '1; 2',
        '',
      ]) {
        expect(() => evaluate(bad), throwsA(isA<CalcError>()), reason: bad);
      }
    });

    test('results read like people write them', () {
      expect(formatNumber(50), '50');
      expect(formatNumber(1234567), '1,234,567');
      expect(formatNumber(2 / 3), '0.6666666667');
      expect(formatNumber(0.1 + 0.2), '0.3');
      expect(formatNumber(-12345.5), '-12,345.5');
      expect(formatNumber(2020), '2020');
    });
  });

  test('which messages need the calculator', () {
    expect(
      needsCalculation(
        'You have 100 kg of potatoes, and 99% of that weight is water. How '
        'much do the potatoes weigh now?',
      ),
      isTrue,
    );
    expect(needsCalculation('what is 23 * 47'), isTrue);
    expect(needsCalculation('split a 3,400 bill between 4 people'), isTrue);
    expect(needsCalculation('hello'), isFalse);
    expect(needsCalculation('plan a trip to Dubai'), isFalse);
    expect(needsCalculation('tell me about the 1990s'), isFalse);
  });

  test('steps use earlier steps; broken ones are left out', () {
    final List<Calculation> steps = runCalculation('''
{"steps": [
  {"name": "solids", "expr": "100 * 1%", "meaning": "dry weight, kg"},
  {"name": "bad", "expr": "solids / 0", "meaning": "oops"},
  {"name": "uses bad", "expr": "bad + 1", "meaning": ""},
  {"name": "new weight", "expr": "solids / 0.02", "meaning": "kg"}
]}''');
    expect(steps.map((Calculation c) => c.line), <String>[
      'solids = 100 × 1% = 1',
      'new weight = solids ÷ 0.02 = 50',
    ]);
    expect(runCalculation('no json here'), isEmpty);
    expect(
      calculationNotes(steps),
      contains('new weight = solids ÷ 0.02 = 50'),
    );
  });

  test('the potato question is answered from exact results', () async {
    final Directory dir = await Directory.systemTemp.createTemp('calc');
    addTearDown(() => dir.delete(recursive: true));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final Settings settings = Settings(await SharedPreferences.getInstance());
    settings.chatHistoryEnabled = false;
    settings.memoryEnabled = false;
    final ChatStore store = await ChatStore.inDirectory(
      Directory('${dir.path}/chats'),
    );
    final FakeAssistant a = FakeAssistant((List<LlamaChatMessage> p) {
      if (p.first.content == calculationInstruction) {
        return '{"steps": ['
            '{"name": "solids", "expr": "100 * 1%", "meaning": "kg"},'
            '{"name": "new_weight", "expr": "solids / 2%", "meaning": "kg"}'
            ']}';
      }
      return 'The potatoes now weigh 50 kg.';
    });
    final ChatController c = ChatController(
      store,
      a,
      settings,
      await MemoryStore.inFile(File('${dir.path}/m.json')),
      await ChatSearch.inFile(File('${dir.path}/i.json'), store),
    );
    c.newChat();
    await c.send(
      'You have 100 kg of potatoes, and 99% of that weight is water. They '
      'dry out until they are 98% water. How much do they weigh now?',
    );
    for (int i = 0; i < 400 && c.isGenerating; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final Message reply = c.messages.last;
    expect(reply.calculations.last.value, 50);
    // The results sit at the end of the question, not in the system prompt.
    expect(
      a.prompts.last.last.content,
      contains('new weight = solids ÷ 2% = 50'),
    );
    expect(a.prompts.last.first.content, isNot(contains('Calculator')));
    // Kept with the chat.
    await store.idle;
    final Message saved = Message.fromJson(reply.toJson());
    expect(saved.calculations.last.line, reply.calculations.last.line);
  });

  test('grape example in the instruction works out', () {
    final List<Calculation> steps = runCalculation('''
{"plan": "dry part stays", "steps": [
  {"name": "dry_part", "expr": "50 * (100% - 80%)", "meaning": "kg"},
  {"name": "new_weight", "expr": "dry_part / (100% - 20%)", "meaning": "kg"}
]}''');
    expect(steps.last.value, closeTo(12.5, 1e-9));
  });

  test('follow-ups on a calculated reply', () {
    expect(continuesCalculation('continue'), isTrue);
    expect(continuesCalculation('it should be 50 kg'), isTrue);
    expect(continuesCalculation('are you sure?'), isTrue);
    expect(
      continuesCalculation(
        'thanks, now can you write me a long poem about the sea at night',
      ),
      isFalse,
    );
  });

  test('a challenge after a calculated reply sets the problem up again', () async {
    final Directory dir = await Directory.systemTemp.createTemp('calc');
    addTearDown(() => dir.delete(recursive: true));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final Settings settings = Settings(await SharedPreferences.getInstance());
    settings.chatHistoryEnabled = false;
    settings.memoryEnabled = false;
    final ChatStore store = await ChatStore.inDirectory(
      Directory('${dir.path}/chats'),
    );
    int setups = 0;
    final FakeAssistant a = FakeAssistant((List<LlamaChatMessage> p) {
      if (p.first.content == calculationInstruction) {
        setups++;
        // Earlier replies are not shown to the set-up.
        expect(
          p
              .skip(1)
              .every((LlamaChatMessage m) => m.roleEnum == LlamaChatRole.user),
          isTrue,
        );
        return p.last.content.contains('50 kg')
            ? '{"plan": "", "steps": [{"name": "solids", "expr": "100 * 1%", "meaning": "kg"},'
                  '{"name": "new_weight", "expr": "solids / 2%", "meaning": "kg"}]}'
            : '{"plan": "", "steps": [{"name": "w", "expr": "100 - 98", "meaning": "kg"}]}';
      }
      return 'They weigh about 2 kg.';
    });
    final ChatController c = ChatController(
      store,
      a,
      settings,
      await MemoryStore.inFile(File('${dir.path}/m.json')),
      await ChatSearch.inFile(File('${dir.path}/i.json'), store),
    );
    c.newChat();
    Future<void> say(String t) async {
      await c.send(t);
      for (int i = 0; i < 400 && c.isGenerating; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    await say(
      'You have 100 kg of potatoes, and 99% of that weight is water. They '
      'dry out until they are 98% water. How much do they weigh now?',
    );
    final int before = setups;
    expect(before, 2); // two tries agreed, so no third
    await say('it should be 50 kg');
    expect(setups, greaterThan(before));
    expect(c.messages.last.calculations.last.value, 50);
    await store.idle;
  });

  test('the answer most set-ups agree on wins', () {
    List<Calculation> v(double x) => <Calculation>[
      Calculation(name: 'w', expr: '$x', value: x),
    ];
    expect(
      pickConsensus(<List<Calculation>>[v(2), v(50), v(50)]).last.value,
      50,
    );
    expect(
      pickConsensus(<List<Calculation>>[v(50), v(2), v(7)]).last.value,
      50,
    );
    expect(
      pickConsensus(<List<Calculation>>[const <Calculation>[], v(3)])
          .last
          .value,
      3,
    );
    expect(pickConsensus(<List<Calculation>>[]), isEmpty);
  });
}
