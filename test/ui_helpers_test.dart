import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:local_ai/ui/widgets.dart';
import 'package:local_ai/screens/chat_drawer.dart';
import 'package:local_ai/services/catalog.dart';

void main() {
  test('dayGroup buckets chats by age', () {
    final DateTime now = DateTime(2026, 12, 8, 9);
    expect(dayGroup(DateTime(2026, 12, 8, 0, 1), now), 'Today');
    expect(dayGroup(DateTime(2026, 12, 7, 23), now), 'Yesterday');
    expect(dayGroup(DateTime(2026, 12, 3), now), 'Previous 7 days');
    expect(dayGroup(DateTime(2026, 11, 20), now), 'Previous 30 days');
    expect(dayGroup(DateTime(2026, 1, 1), now), 'Older');
  });

  test('marketedRamGb matches the number on the box', () {
    expect(marketedRamGb(7.4), 8);
    expect(marketedRamGb(5.6), 6);
    expect(marketedRamGb(3.6), 4);
    expect(marketedRamGb(11.2), 12);
  });

  test('the logo wave loops without a jump', () {
    const double end = 2 * math.pi * SpherePainter.turns;
    for (double x = -1.05; x <= 1.05; x += 0.15) {
      final (double m0, double h0) = SpherePainter.ribbon(x, 0);
      final (double m1, double h1) = SpherePainter.ribbon(x, end);
      expect(m1, closeTo(m0, 1e-9));
      expect(h1, closeTo(h0, 1e-9));
    }
  });
}
