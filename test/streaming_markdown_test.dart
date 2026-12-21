import 'package:flutter_test/flutter_test.dart';
import 'package:local_ai/ui/markdown.dart';

void main() {
  test('finished paragraphs are cut off from the one being written', () {
    const String text = 'First paragraph.\n\nSecond one is still being wri';
    final int cut = stableSplit(text);
    expect(text.substring(0, cut), 'First paragraph.\n\n');
    expect(text.substring(cut), 'Second one is still being wri');
  });

  test('nothing is cut inside a code block', () {
    const String text = 'Here:\n\n```dart\nvoid a() {}\n\nvoid b() {}';
    expect(text.substring(0, stableSplit(text)), 'Here:\n\n');
  });

  test('a code block that ended can be cut after', () {
    const String text = '```\ncode\n```\n\nThen more';
    expect(text.substring(stableSplit(text)), 'Then more');
  });

  test('list items and tables stay with the block above', () {
    // A list may start after a paragraph, but its items stay together.
    expect(stableSplit('Steps:\n\n1. one\n\n2. two'), 'Steps:\n\n'.length);
    expect(stableSplit('- a\n\nAfter the list'), '- a\n\n'.length);
    expect(stableSplit('- a\n\n- b'), 0);
    expect(stableSplit('| a |\n\n| b |'), 0);
  });

  test('no cut before text has started after the gap', () {
    expect(stableSplit('Just one paragraph'), 0);
    expect(stableSplit('Done.\n\n'), 0);
  });
}
