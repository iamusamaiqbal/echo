import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'icons.dart';

import '../services/catalog.dart';
import 'theme.dart';
import 'widgets.dart';

/// A model as a selectable card: name, promise, meters, size.
class ModelCard extends StatelessWidget {
  const ModelCard({
    super.key,
    required this.model,
    required this.selected,
    required this.onTap,
    this.recommended = false,
    this.installed = false,
    this.active = false,
    this.warning,
    this.trailing,
    this.footer,
    this.enabled = true,
  });

  final ModelInfo model;
  final bool selected;
  final VoidCallback? onTap;
  final bool recommended;
  final bool installed;
  final bool active;
  final String? warning;
  final Widget? trailing;

  /// Actions or progress shown under the card's details.
  final Widget? footer;

  /// False for a model this phone can't run: faded, and can't be picked.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    final TextTheme t = context.text;
    final Widget card = SurfaceCard(
      selected: selected && enabled,
      onTap: enabled ? onTap : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (active)
            _Eyebrow(
              icon: AppIcons.checkCircle,
              label: 'In use',
              color: p.success,
            )
          else if (recommended)
            _Eyebrow(
              icon: AppIcons.sparkle,
              label: 'Recommended for your phone',
              color: p.accent,
            ),
          Row(
            children: <Widget>[
              Expanded(child: Text(model.name, style: t.titleLarge)),
              if (!enabled)
                Icon(AppIcons.lock, color: p.faint, size: 22)
              else
                trailing ??
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: selected
                          ? Icon(
                              AppIcons.checkCircle,
                              key: const ValueKey<bool>(true),
                              color: p.accent,
                              size: 26,
                            )
                          : Icon(
                              AppIcons.circle,
                              key: const ValueKey<bool>(false),
                              color: p.faint,
                              size: 26,
                            ),
                    ),
            ],
          ),
          const SizedBox(height: 2),
          Text(model.tagline, style: t.bodyMedium?.copyWith(color: p.muted)),
          const SizedBox(height: 16),
          IntrinsicHeight(
            child: Row(
              children: <Widget>[
                Expanded(
                  child: _Spec(label: 'Speed', value: speedWord(model.speed)),
                ),
                VerticalDivider(color: p.border, width: 1, thickness: 0.5),
                Expanded(
                  child: _Spec(
                    label: 'Smarts',
                    value: qualityWord(model.quality),
                  ),
                ),
                VerticalDivider(color: p.border, width: 1, thickness: 0.5),
                Expanded(
                  child: _Spec(
                    label: installed ? 'Status' : 'Size',
                    value: installed ? 'On phone' : model.sizeLabel,
                    color: installed ? p.success : null,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(model.params, style: t.labelMedium?.copyWith(color: p.faint)),
          if (model.accuracy.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              decoration: BoxDecoration(
                color: p.raised,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(AppIcons.info, size: 16, color: p.muted),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: <InlineSpan>[
                          TextSpan(
                            text: 'Accuracy: ',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: p.text,
                            ),
                          ),
                          TextSpan(text: model.accuracy),
                        ],
                      ),
                      style: t.bodySmall?.copyWith(color: p.muted),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (warning != null) ...<Widget>[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(AppIcons.info, size: 16, color: p.danger),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    warning!,
                    style: t.bodySmall?.copyWith(color: p.danger),
                  ),
                ),
              ],
            ),
          ],
          if (footer != null) ...<Widget>[const SizedBox(height: 14), footer!],
        ],
      ),
    );
    if (enabled) return card;
    return Semantics(
      enabled: false,
      // Nothing on it can be tapped, its Download button included.
      child: IgnorePointer(child: Opacity(opacity: 0.45, child: card)),
    );
  }
}

/// How fast a model feels, in a word.
String speedWord(int v) => switch (v) {
  >= 5 => 'Fastest',
  4 => 'Fast',
  3 => 'Steady',
  _ => 'Slower',
};

/// How good its answers are, in a word.
String qualityWord(int v) => switch (v) {
  >= 5 => 'Best',
  4 => 'Great',
  3 => 'Good',
  _ => 'Basic',
};

/// A small colored label above the title, like App Store highlights.
class _Eyebrow extends StatelessWidget {
  const _Eyebrow({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      children: <Widget>[
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 5),
        Text(
          label,
          style: context.text.labelMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}

/// One fact in the App Store-style info strip: a small caption over a
/// short value.
class _Spec extends StatelessWidget {
  const _Spec({required this.label, required this.value, this.color});

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) => Column(
    children: <Widget>[
      Text(
        label.toUpperCase(),
        style: context.text.labelSmall?.copyWith(
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
        ),
      ),
      const SizedBox(height: 3),
      Text(value, style: context.text.titleSmall?.copyWith(color: color)),
    ],
  );
}

/// A ring that fills with the brand gradient.
class GradientRing extends StatelessWidget {
  const GradientRing({
    super.key,
    required this.value,
    this.size = 220,
    this.stroke = 10,
    this.child,
  });

  /// 0 to 1, or null for an indeterminate spinner look.
  final double? value;
  final double size;
  final double stroke;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    return SizedBox.square(
      dimension: size,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: value ?? 0.08),
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeOut,
        builder: (BuildContext context, double v, Widget? c) => CustomPaint(
          painter: _RingPainter(
            value: v,
            stroke: stroke,
            track: p.raised,
            colors: <Color>[p.accent, p.accent2, p.accent],
            glow: p.accent,
          ),
          child: Center(child: c),
        ),
        child: child,
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.value,
    required this.stroke,
    required this.track,
    required this.colors,
    required this.glow,
  });

  final double value;
  final double stroke;
  final Color track;
  final List<Color> colors;
  final Color glow;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect rect = Offset.zero & size;
    final Rect arc = rect.deflate(stroke / 2 + 8);
    canvas.drawArc(
      arc,
      0,
      math.pi * 2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = track,
    );
    final double sweep = math.pi * 2 * value.clamp(0, 1);
    if (sweep <= 0) return;
    final Shader shader = SweepGradient(
      colors: colors,
      transform: const GradientRotation(-math.pi / 2),
    ).createShader(arc);
    canvas.drawArc(
      arc,
      -math.pi / 2,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke + 6
        ..strokeCap = StrokeCap.round
        ..color = glow.withValues(alpha: 0.25)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
    );
    canvas.drawArc(
      arc,
      -math.pi / 2,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..shader = shader,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.value != value || old.track != track;
}

String formatDuration(Duration d) {
  if (d.inHours >= 1) return '${d.inHours} h ${d.inMinutes % 60} min';
  if (d.inMinutes >= 1) return '${d.inMinutes} min';
  return '${math.max(d.inSeconds, 1)} s';
}
