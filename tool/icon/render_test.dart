// Renders the sphere artwork that the app icon, splash and notification
// picture are made from. Run: flutter test tool/icon --update-goldens
// then python3 tool/icon/make_icons.py.
import 'dart:math' as math;

import 'package:local_ai/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// The frame of the wave used for still images.
const double still = 0.5;

/// One colour, for Android themed icons and the iOS tinted icon: the rim
/// and the ribbon's lines.
class _MonoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final double r = size.shortestSide / 2;
    final Offset c = size.center(Offset.zero);
    final double t = still * 2 * math.pi;
    canvas.drawCircle(
      c,
      r * 0.97,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.06
        ..color = Colors.white,
    );
    canvas.save();
    canvas.clipPath(
      Path()..addOval(Rect.fromCircle(center: c, radius: r * 0.9)),
    );
    for (int j = 0; j < 9; j++) {
      final double s = j / 8 * 2 - 1;
      final Path line = Path();
      for (int i = 0; i <= 60; i++) {
        final double x = -1.05 + 2.1 * i / 60;
        final (double mid, double half) = SpherePainter.ribbon(x, t);
        final Offset p = c + Offset(x * r, (mid + s * half) * r);
        i == 0 ? line.moveTo(p.dx, p.dy) : line.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(
        line,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * 0.035
          ..color = Colors.white.withValues(alpha: 0.45 + 0.55 * (1 - s.abs())),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MonoPainter old) => false;
}

void main() {
  Future<void> shot(WidgetTester tester, String name, CustomPainter p) async {
    tester.view.physicalSize = const Size(1024, 1024);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      Center(
        child: RepaintBoundary(
          key: const Key('art'),
          child: SizedBox.square(
            dimension: 1024,
            child: CustomPaint(painter: p),
          ),
        ),
      ),
    );
    await expectLater(
      find.byKey(const Key('art')),
      matchesGoldenFile('out/$name.png'),
    );
  }

  testWidgets('light', (WidgetTester t) async {
    await shot(
      t,
      'sphere_light',
      SpherePainter(
        const AlwaysStoppedAnimation<double>(still / SpherePainter.turns),
        dark: false,
      ),
    );
  });
  testWidgets('dark', (WidgetTester t) async {
    await shot(
      t,
      'sphere_dark',
      SpherePainter(
        const AlwaysStoppedAnimation<double>(still / SpherePainter.turns),
        dark: true,
      ),
    );
  });
  testWidgets('mono', (WidgetTester t) async {
    await shot(t, 'sphere_mono', _MonoPainter());
  });
}
