import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'glass.dart';
import 'theme.dart';

export 'glass.dart';

/// The primary call to action: a prominent, tinted glass capsule.
class GradientButton extends StatelessWidget {
  const GradientButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.expand = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool expand;

  @override
  Widget build(BuildContext context) => GlassPressable(
    onTap: onPressed,
    tint: context.palette.accent,
    child: SizedBox(
      height: 54,
      width: expand ? double.infinity : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 26),
        child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            if (icon != null) ...<Widget>[
              Icon(icon, color: Colors.white, size: 19),
              const SizedBox(width: 8),
            ],
            Text(
              label,
              style: context.text.titleMedium?.copyWith(color: Colors.white),
            ),
          ],
        ),
      ),
    ),
  );
}

/// A secondary action: clear glass capsule.
class GhostButton extends StatelessWidget {
  const GhostButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.color,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final Color fg = color ?? context.palette.text;
    return GlassPressable(
      onTap: onPressed,
      shadow: false,
      child: SizedBox(
        height: 44,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Icon(icon, size: 17, color: fg),
                const SizedBox(width: 6),
              ],
              Text(label, style: context.text.labelLarge?.copyWith(color: fg)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A glass card. Selected cards get an accent ring.
class SurfaceCard extends StatelessWidget {
  const SurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.onTap,
    this.selected = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    const double radius = 26;
    final Widget card = onTap == null
        ? Glass(radius: radius, padding: padding, child: child)
        : GlassPressable(
            radius: radius,
            onTap: onTap,
            padding: padding,
            child: child,
          );
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      decoration: ShapeDecoration(
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(
            color: selected ? p.accent : Colors.transparent,
            width: 2,
            strokeAlign: BorderSide.strokeAlignOutside,
          ),
        ),
      ),
      child: card,
    );
  }
}

/// Paints [child] (an icon or text) with the brand gradient.
class GradientMask extends StatelessWidget {
  const GradientMask({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ShaderMask(
    blendMode: BlendMode.srcIn,
    shaderCallback: (Rect r) => context.palette.gradient.createShader(r),
    child: child,
  );
}

/// The app mark: a clear sphere with a living wave inside, a twisting ribbon
/// of fine blue and violet lines over a soft glow. The sphere itself has no
/// fill, only a faint rim and highlight, so it takes on whatever is behind
/// it, light or dark. The wave always moves.
class AppMark extends StatefulWidget {
  const AppMark({super.key, this.size = 32});

  final double size;

  @override
  State<AppMark> createState() => _AppMarkState();
}

class _AppMarkState extends State<AppMark> with SingleTickerProviderStateMixin {
  // One loop holds whole turns of every part of the wave (see
  // SpherePainter.turns), so it never jumps when the loop restarts. Every
  // logo starts at the phase the clock says, so all of them stay in step
  // and none snaps back to the start when it appears.
  late final AnimationController _wave = AnimationController(
    vsync: this,
    duration: SpherePainter.loop,
  );

  @override
  void initState() {
    super.initState();
    final int ms = SpherePainter.loop.inMilliseconds;
    _wave.value = (DateTime.now().millisecondsSinceEpoch % ms) / ms;
    _wave.repeat(period: SpherePainter.loop);
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: SizedBox.square(
      dimension: widget.size,
      child: CustomPaint(
        painter: SpherePainter(
          _wave,
          dark: Theme.of(context).brightness == Brightness.dark,
        ),
      ),
    ),
  );
}

/// Paints the sphere and its wave at the controller's current phase.
class SpherePainter extends CustomPainter {
  SpherePainter(this.phase, {required this.dark}) : super(repaint: phase);

  final Animation<double> phase;
  final bool dark;

  /// The wave's parts turn at 1, 1.3 and 0.8 times the base speed, so ten
  /// base turns bring all of them back to the start together.
  static const int turns = 10;

  /// Seven seconds per base turn, as before.
  static const Duration loop = Duration(seconds: 7 * turns);

  static const Color _violet = Color(0xFF9B7BFF);
  static const Color _blue = Color(0xFF2F8CFF);
  static const Color _cyan = Color(0xFF5AC8FA);

  /// The ribbon's middle and half-width at x (-1…1 across the sphere).
  static (double, double) ribbon(double x, double t) {
    final double mid =
        0.16 * math.sin(2.1 * x + t) + 0.05 * math.sin(3.7 * x - 1.3 * t);
    // Where the width passes through zero the ribbon looks twisted.
    final double half = 0.27 * math.cos(1.6 * x - 0.8 * t + 0.7);
    return (mid, half);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final double d = size.shortestSide;
    final double r = d / 2;
    final Offset c = size.center(Offset.zero);
    final Rect box = Rect.fromCircle(center: c, radius: r);
    final double t = phase.value * 2 * math.pi * turns;
    final bool small = d < 56;

    canvas.save();
    canvas.clipPath(Path()..addOval(box));

    // The wave lives in its own layer, faded towards the sphere's edge so it
    // sits inside the ball rather than on top of it.
    canvas.saveLayer(box, Paint());
    final Shader across = const LinearGradient(
      colors: <Color>[_violet, _blue, _cyan],
      stops: <double>[0.1, 0.55, 0.95],
    ).createShader(box);

    // Soft glow under the lines.
    final Path glow = Path();
    for (int i = 0; i <= 40; i++) {
      final double x = -1.1 + 2.2 * i / 40;
      final (double mid, _) = ribbon(x, t);
      final Offset p = c + Offset(x * r, mid * r);
      i == 0 ? glow.moveTo(p.dx, p.dy) : glow.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
      glow,
      Paint()
        ..shader = across
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.5
        ..color = const Color(0x99FFFFFF)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.16),
    );

    // The ribbon: fine lines, brighter in the middle.
    final int lines = small ? 9 : 26;
    final double stroke = math.max(0.6, d / (small ? 70 : 240));
    for (int j = 0; j < lines; j++) {
      final double s = lines == 1 ? 0 : j / (lines - 1) * 2 - 1;
      final Path line = Path();
      for (int i = 0; i <= 48; i++) {
        final double x = -1.05 + 2.1 * i / 48;
        final (double mid, double half) = ribbon(x, t);
        final Offset p = c + Offset(x * r, (mid + s * half) * r);
        i == 0 ? line.moveTo(p.dx, p.dy) : line.lineTo(p.dx, p.dy);
      }
      final double a = 0.35 + 0.65 * (1 - s.abs());
      canvas.drawPath(
        line,
        Paint()
          ..shader = across
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..isAntiAlias = true
          ..color = Color.fromRGBO(255, 255, 255, a),
      );
    }

    // Fade the wave out towards the rim.
    canvas.drawRect(
      box,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = const RadialGradient(
          colors: <Color>[
            Color(0xFFFFFFFF),
            Color(0xFFFFFFFF),
            Color(0x00FFFFFF),
          ],
          stops: <double>[0, 0.6, 0.98],
        ).createShader(box),
    );
    canvas.restore();

    // The clear body: no fill, just light bending at the edge (stronger the
    // nearer the rim) and a soft reflection of the wave at the bottom.
    final Color edge = dark ? const Color(0xFFFFFFFF) : const Color(0xFF5B6B8F);
    canvas.drawRect(
      box,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            edge.withValues(alpha: 0),
            edge.withValues(alpha: 0),
            edge.withValues(alpha: dark ? 0.10 : 0.10),
            edge.withValues(alpha: dark ? 0.26 : 0.24),
          ],
          stops: const <double>[0, 0.62, 0.88, 1],
        ).createShader(box),
    );
    canvas.drawRect(
      box,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0.1, 0.9),
          radius: 0.7,
          colors: <Color>[
            _blue.withValues(alpha: dark ? 0.22 : 0.07),
            _blue.withValues(alpha: 0),
          ],
        ).createShader(box),
    );
    // Highlight, top left.
    canvas.drawOval(
      Rect.fromCenter(
        center: c + Offset(-0.32 * r, -0.52 * r),
        width: r * 0.9,
        height: r * 0.5,
      ),
      Paint()
        ..color = Colors.white.withValues(alpha: dark ? 0.16 : 0.35)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.14),
    );
    canvas.restore();

    // A hairline rim so the sphere keeps its shape on any background.
    canvas.drawCircle(
      c,
      r - stroke / 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(0.75, d / 160)
        ..shader = SweepGradient(
          transform: const GradientRotation(-math.pi * 0.75),
          colors: <Color>[
            edge.withValues(alpha: dark ? 0.55 : 0.30),
            edge.withValues(alpha: dark ? 0.10 : 0.10),
            _cyan.withValues(alpha: dark ? 0.45 : 0.40),
            edge.withValues(alpha: dark ? 0.55 : 0.30),
          ],
          stops: const <double>[0, 0.4, 0.7, 1],
        ).createShader(box),
    );
  }

  @override
  bool shouldRepaint(SpherePainter old) => old.dark != dark;
}

/// A softly breathing glow behind the app mark. The hero of empty screens.
/// The logo's wave, stretched across a line: the same ribbon of thin
/// strands in violet, blue and cyan. [level] (0 to 1, how loud the voice
/// is) swells it; silence leaves a gentle drift. Used while recording.
class VoiceRibbonPainter extends CustomPainter {
  VoiceRibbonPainter({required this.t, required this.level});

  /// The wave's phase, in radians.
  final double t;
  final double level;

  @override
  void paint(Canvas canvas, Size size) {
    final double h = size.height / 2;
    // Always visibly waving, even in silence; the voice swells it.
    final double amp = 0.35 + 0.65 * level.clamp(0.0, 1.0);
    final Rect rect = Offset.zero & size;
    final Paint line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..shader = const LinearGradient(
        colors: <Color>[
          Color(0x009B7BFF),
          SpherePainter._violet,
          SpherePainter._blue,
          SpherePainter._cyan,
          Color(0x005AC8FA),
        ],
        stops: <double>[0, 0.18, 0.5, 0.82, 1],
      ).createShader(rect);
    const int strands = 14;
    const int steps = 64;
    for (int j = 0; j < strands; j++) {
      final double s = j / (strands - 1) * 2 - 1;
      line.strokeWidth = 1.1 + 0.5 * (1 - s.abs());
      final Path path = Path();
      for (int i = 0; i <= steps; i++) {
        final double u = i / steps;
        // The logo's ribbon over two widths of its sphere, so the line
        // shows about one full wave.
        final double x = -2.1 + 4.2 * u;
        final (double mid, double half) = SpherePainter.ribbon(x, t);
        // Calmer towards the ends, like a voice line.
        final double taper = math.sin(math.pi * u);
        final double y = h + (mid + s * half) * amp * taper * h * 1.75;
        i == 0
            ? path.moveTo(u * size.width, y)
            : path.lineTo(u * size.width, y);
      }
      canvas.drawPath(path, line);
    }
  }

  @override
  bool shouldRepaint(VoiceRibbonPainter old) =>
      old.t != t || old.level != level;
}

class GlowOrb extends StatefulWidget {
  const GlowOrb({super.key, this.size = 160, this.animate = true});

  final double size;
  final bool animate;

  @override
  State<GlowOrb> createState() => _GlowOrbState();
}

class _GlowOrbState extends State<GlowOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  );

  @override
  void initState() {
    super.initState();
    if (widget.animate) _c.repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    return SizedBox.square(
      dimension: widget.size,
      child: AnimatedBuilder(
        animation: _c,
        builder: (BuildContext context, _) {
          final double t = Curves.easeInOut.transform(_c.value);
          return Stack(
            alignment: Alignment.center,
            children: <Widget>[
              Transform.rotate(
                angle: t * math.pi / 3,
                child: Container(
                  width: widget.size * (0.85 + 0.15 * t),
                  height: widget.size * (0.85 + 0.15 * t),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: <Color>[
                        p.accent.withValues(alpha: 0.22),
                        p.accent2.withValues(alpha: 0.06),
                        p.bg.withValues(alpha: 0),
                      ],
                      stops: const <double>[0, 0.55, 1],
                      center: Alignment(-0.2 + 0.4 * t, -0.2),
                    ),
                  ),
                ),
              ),
              AppMark(size: widget.size * 0.66),
            ],
          );
        },
      ),
    );
  }
}

/// Section heading in settings-style lists.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 26, 20, 8),
    child: Text(
      label.toUpperCase(),
      style: context.text.bodySmall?.copyWith(letterSpacing: 0),
    ),
  );
}

/// A confirm dialog in the app's style. Returns true when confirmed.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  bool destructive = false,
}) => showGlassAlert(
  context,
  title: title,
  message: message,
  action: action,
  destructive: destructive,
);

/// The look of a text field on a surface card.
InputDecoration fieldDecoration(BuildContext context, String hint) {
  final Palette p = context.palette;
  OutlineInputBorder border(Color c) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(22),
    borderSide: BorderSide(color: c, width: c == p.accent ? 1.5 : 0),
  );
  return InputDecoration(
    filled: true,
    fillColor: p.surface,
    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    hintText: hint,
    hintStyle: context.text.bodyLarge?.copyWith(color: p.faint),
    border: border(Colors.transparent),
    enabledBorder: border(Colors.transparent),
    focusedBorder: border(p.accent),
  );
}

/// A status line that says what is happening in words instead of a spinner:
/// a light sweeps across the text, and the phrase changes every few seconds.
class ShimmerText extends StatefulWidget {
  const ShimmerText(
    this.phrases, {
    super.key,
    this.style,
    this.every = const Duration(milliseconds: 2600),
  });

  /// Shown in turn, looping. The first is shown first.
  final List<String> phrases;
  final TextStyle? style;
  final Duration every;

  @override
  State<ShimmerText> createState() => _ShimmerTextState();
}

class _ShimmerTextState extends State<ShimmerText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  )..repeat();
  int _index = 0;
  int _lastCycle = 0;

  @override
  void initState() {
    super.initState();
    _sweep.addListener(_maybeAdvance);
  }

  // Counts sweeps instead of running a separate timer, so tests that pump
  // frames see the phrase change and nothing outlives the widget.
  int _cycles = 0;
  double _previous = 0;
  void _maybeAdvance() {
    if (_sweep.value < _previous) _cycles++;
    _previous = _sweep.value;
    final int per = math.max(
      1,
      widget.every.inMilliseconds ~/ _sweep.duration!.inMilliseconds,
    );
    if (_cycles - _lastCycle >= per && widget.phrases.length > 1) {
      _lastCycle = _cycles;
      setState(() => _index = (_index + 1) % widget.phrases.length);
    }
  }

  @override
  void didUpdateWidget(ShimmerText old) {
    super.didUpdateWidget(old);
    if (_index >= widget.phrases.length) _index = 0;
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    final TextStyle style = (widget.style ?? context.text.bodyMedium!).copyWith(
      color: Colors.white,
    );
    final String phrase = widget.phrases.isEmpty ? '' : widget.phrases[_index];
    return AnimatedBuilder(
      animation: _sweep,
      builder: (BuildContext context, Widget? child) {
        final double x = -1.5 + _sweep.value * 3;
        return ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (Rect r) => LinearGradient(
            begin: Alignment(x - 0.6, 0),
            end: Alignment(x + 0.6, 0),
            colors: <Color>[p.muted, p.accent2, p.text, p.accent, p.muted],
            stops: const <double>[0, 0.35, 0.5, 0.65, 1],
          ).createShader(r),
          child: child,
        );
      },
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 350),
        transitionBuilder: (Widget child, Animation<double> a) =>
            FadeTransition(
              opacity: a,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.35),
                  end: Offset.zero,
                ).animate(a),
                child: child,
              ),
            ),
        layoutBuilder: (Widget? current, List<Widget> previous) => Stack(
          alignment: Alignment.centerLeft,
          children: <Widget>[...previous, ?current],
        ),
        child: Text(phrase, key: ValueKey<String>(phrase), style: style),
      ),
    );
  }
}
