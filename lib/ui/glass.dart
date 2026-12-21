import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'icons.dart';

import 'theme.dart';

/// The shape of a piece of glass: a capsule, or a rounded rectangle with
/// Apple's continuous (superellipse) corners.
ShapeBorder glassShape(double? radius) => radius == null
    ? const StadiumBorder()
    : RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(radius));

/// A saturation matrix: glass makes what is behind it a little more vivid.
List<double> _saturation(double s) {
  const double r = 0.2126, g = 0.7152, b = 0.0722;
  final double i = 1 - s;
  return <double>[
    i * r + s, i * g, i * b, 0, 0, //
    i * r, i * g + s, i * b, 0, 0,
    i * r, i * g, i * b + s, 0, 0,
    0, 0, 0, 1, 0,
  ];
}

/// Liquid glass: a translucent layer that blurs and brightens what is
/// behind it, with a light-catching rim, a soft top sheen and a shadow that
/// stays outside the shape.
///
/// [radius] null makes a capsule. [tint] colors the glass, for prominent
/// buttons such as Send.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.radius,
    this.padding = EdgeInsets.zero,
    this.tint,
    this.blur = 16,
    this.shadow = true,
    this.thick = false,
  });

  final Widget child;
  final double? radius;
  final EdgeInsetsGeometry padding;
  final Color? tint;
  final double blur;
  final bool shadow;

  /// Sheets, menus and dialogs: more opaque, so text on them stays legible
  /// over anything.
  final bool thick;

  @override
  Widget build(BuildContext context) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final ShapeBorder shape = glassShape(radius);
    final Color fill;
    if (tint != null) {
      fill = tint!.withValues(alpha: dark ? 0.82 : 0.88);
    } else if (thick) {
      fill = dark ? const Color(0xC71C1C1E) : const Color(0xD1F9F9FB);
    } else {
      fill = dark ? const Color(0x24FFFFFF) : const Color(0x99FFFFFF);
    }
    return CustomPaint(
      painter: shadow ? _ShadowPainter(shape: shape, dark: dark) : null,
      foregroundPainter: _RimPainter(
        shape: shape,
        dark: dark,
        tinted: tint != null,
      ),
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        // Grouped: every glass surface on screen shares one read of what's
        // behind it where a BackdropGroup is above (the chat screen), instead of each re-reading the screen on
        // every frame of a scroll.
        child: BackdropFilter.grouped(
          filter: ui.ImageFilter.compose(
            outer: ColorFilter.matrix(_saturation(dark ? 1.5 : 1.8)),
            inner: ui.ImageFilter.blur(
              sigmaX: blur,
              sigmaY: blur,
              tileMode: TileMode.mirror,
            ),
          ),
          child: ColoredBox(
            color: fill,
            child: DecoratedBox(
              decoration: BoxDecoration(
                // A sheen across the top, as light catches the curved edge.
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    Colors.white.withValues(
                      alpha: tint != null ? 0.22 : (dark ? 0.07 : 0.35),
                    ),
                    Colors.white.withValues(alpha: 0),
                    Colors.white.withValues(alpha: 0),
                    Colors.white.withValues(alpha: dark ? 0.03 : 0.12),
                  ],
                  stops: const <double>[0, 0.45, 0.8, 1],
                ),
              ),
              child: Padding(padding: padding, child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// A soft shadow painted only outside the glass, so it never darkens it.
class _ShadowPainter extends CustomPainter {
  _ShadowPainter({required this.shape, required this.dark});

  final ShapeBorder shape;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect r = Offset.zero & size;
    final Path path = shape.getOuterPath(r);
    canvas.save();
    canvas.clipPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(r.inflate(60)),
        path,
      ),
    );
    canvas.drawPath(
      path.shift(const Offset(0, 6)),
      Paint()
        ..color = Colors.black.withValues(alpha: dark ? 0.35 : 0.10)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ShadowPainter old) =>
      old.shape != shape || old.dark != dark;
}

/// The rim: a hairline that is brightest where light hits (top left, and a
/// reflection bottom right), plus a faint inner glow along the edge where
/// real glass bends light.
class _RimPainter extends CustomPainter {
  _RimPainter({required this.shape, required this.dark, required this.tinted});

  final ShapeBorder shape;
  final bool dark;
  final bool tinted;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect r = Offset.zero & size;
    final Path path = shape.getOuterPath(r.deflate(0.5));

    canvas.save();
    canvas.clipPath(shape.getOuterPath(r));
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..color = Colors.white.withValues(alpha: dark ? 0.05 : 0.25)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.restore();

    if (!dark && !tinted) {
      // Light glass needs a whisper of an outline to separate from white.
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.5
          ..color = Colors.black.withValues(alpha: 0.08),
      );
    }
    final double hi = tinted ? 0.6 : (dark ? 0.45 : 0.95);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Colors.white.withValues(alpha: hi),
            Colors.white.withValues(alpha: dark ? 0.08 : 0.4),
            Colors.white.withValues(alpha: dark ? 0.04 : 0.3),
            Colors.white.withValues(alpha: hi * 0.55),
          ],
          stops: const <double>[0, 0.3, 0.7, 1],
        ).createShader(r),
    );
  }

  @override
  bool shouldRepaint(_RimPainter old) =>
      old.shape != shape || old.dark != dark || old.tinted != tinted;
}

/// Glass that reacts to touch the way iOS controls do: it swells slightly
/// and brightens while pressed.
class GlassPressable extends StatefulWidget {
  const GlassPressable({
    super.key,
    required this.child,
    required this.onTap,
    this.radius,
    this.padding = EdgeInsets.zero,
    this.tint,
    this.shadow = true,
    this.thick = false,
    this.onLongPress,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double? radius;
  final EdgeInsetsGeometry padding;
  final Color? tint;
  final bool shadow;
  final bool thick;

  @override
  State<GlassPressable> createState() => _GlassPressableState();
}

class _GlassPressableState extends State<GlassPressable> {
  bool _down = false;

  void _set(bool v) {
    if (widget.onTap == null || _down == v) return;
    setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final bool enabled = widget.onTap != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _set(true),
      onTapUp: (_) => _set(false),
      onTapCancel: () => _set(false),
      onTap: enabled
          ? () {
              HapticFeedback.selectionClick();
              widget.onTap!();
            }
          : null,
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _down ? 1.06 : 1,
        duration: const Duration(milliseconds: 220),
        curve: _down ? Curves.easeOut : Curves.elasticOut,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: enabled ? 1 : 0.4,
          child: Glass(
            radius: widget.radius,
            tint: widget.tint,
            shadow: widget.shadow,
            thick: widget.thick,
            child: Stack(
              children: <Widget>[
                Padding(padding: widget.padding, child: widget.child),
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 150),
                      opacity: _down ? 1 : 0,
                      child: ColoredBox(
                        color: Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A round glass button with one symbol, like the toolbar buttons on iOS.
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    required this.tooltip,
    this.size = 44,
    this.tint,
    this.iconColor,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String tooltip;
  final double size;
  final Color? tint;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: GlassPressable(
          onTap: onPressed,
          tint: tint,
          child: SizedBox.square(
            dimension: size,
            child: Icon(
              icon,
              size: size * 0.45,
              color: iconColor ?? (tint != null ? Colors.white : p.text),
            ),
          ),
        ),
      ),
    );
  }
}

/// Fades content out under the floating bars, like iOS's scroll edge
/// effect, so text never collides with the glass.
class EdgeFade extends StatelessWidget {
  const EdgeFade({
    super.key,
    required this.height,
    this.top = true,
    this.solid = 0,
  });

  final double height;
  final bool top;

  /// How far from the edge the page color stays fully opaque, so text
  /// scrolled under a bar is hidden rather than showing through it.
  final double solid;

  @override
  Widget build(BuildContext context) {
    final Color bg = context.palette.bg;
    return IgnorePointer(
      child: Container(
        height: height,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: top ? Alignment.topCenter : Alignment.bottomCenter,
            end: top ? Alignment.bottomCenter : Alignment.topCenter,
            colors: solid > 0
                ? <Color>[
                    bg,
                    bg,
                    bg.withValues(alpha: 0.85),
                    bg.withValues(alpha: 0),
                  ]
                : <Color>[
                    bg.withValues(alpha: 0.96),
                    bg.withValues(alpha: 0.78),
                    bg.withValues(alpha: 0),
                  ],
            stops: solid > 0
                ? <double>[
                    0,
                    (solid / height).clamp(0.0, 1.0),
                    ((solid + (height - solid) * 0.35) / height).clamp(
                      0.0,
                      1.0,
                    ),
                    1,
                  ]
                : const <double>[0, 0.55, 1],
          ),
        ),
      ),
    );
  }
}

/// A soft wash of color behind the page, so the glass has something to
/// bend. Subtle on purpose: content stays the focus.
class Ambient extends StatelessWidget {
  const Ambient({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    Widget glow(Color c, double a) => DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          colors: <Color>[
            c.withValues(alpha: a),
            c.withValues(alpha: 0),
          ],
        ),
      ),
    );
    return Stack(
      children: <Widget>[
        Positioned.fill(child: ColoredBox(color: p.bg)),
        Positioned(
          top: -160,
          left: -140,
          width: 460,
          height: 460,
          child: glow(p.brand, dark ? 0.20 : 0.10),
        ),
        Positioned(
          top: 120,
          right: -200,
          width: 440,
          height: 440,
          child: glow(p.accent2, dark ? 0.12 : 0.08),
        ),
        Positioned(
          bottom: -200,
          left: -60,
          width: 520,
          height: 420,
          child: glow(p.accent, dark ? 0.14 : 0.07),
        ),
        Positioned.fill(child: child),
      ],
    );
  }
}

/// The iOS navigation bar: a round glass back button, a centered title and
/// optional glass buttons on the right, floating over the page.
class GlassBar extends StatelessWidget implements PreferredSizeWidget {
  const GlassBar({
    super.key,
    required this.title,
    this.actions,
    this.titleVisible,
  });

  final String title;
  final List<Widget>? actions;

  /// When given, the small centered title only shows while this is true:
  /// iOS shows it once the large title has scrolled away.
  final ValueListenable<bool>? titleVisible;

  @override
  Size get preferredSize => const Size.fromHeight(60);

  @override
  Widget build(BuildContext context) {
    final double top = MediaQuery.paddingOf(context).top;
    final bool canPop = Navigator.of(context).canPop();
    return Stack(
      children: <Widget>[
        EdgeFade(height: top + 96, solid: top + 52),
        Padding(
          padding: EdgeInsets.fromLTRB(16, top + 8, 16, 8),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 96,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: canPop
                      ? GlassIconButton(
                          icon: AppIcons.back,
                          tooltip: 'Back',
                          onPressed: () => Navigator.of(context).maybePop(),
                        )
                      : null,
                ),
              ),
              Expanded(
                child: ValueListenableBuilder<bool>(
                  valueListenable: titleVisible ?? const _Always(),
                  builder: (BuildContext context, bool visible, Widget? t) =>
                      AnimatedOpacity(
                        duration: const Duration(milliseconds: 180),
                        opacity: visible ? 1 : 0,
                        child: t,
                      ),
                  child: Text(
                    title,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.titleMedium,
                  ),
                ),
              ),
              SizedBox(
                width: 96,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: actions ?? const <Widget>[],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Always extends ValueListenable<bool> {
  const _Always();
  @override
  bool get value => true;
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}

/// A page with a floating [GlassBar] over an [Ambient] background, iOS
/// style: put a [LargeTitle] first in the page's list; once it scrolls
/// under the bar, the bar shows the small title instead.
class GlassPage extends StatefulWidget {
  const GlassPage({
    super.key,
    required this.title,
    required this.body,
    this.actions,
  });

  final String title;
  final Widget body;
  final List<Widget>? actions;

  /// Space the bar takes at the top, including the status bar. Works from
  /// inside the page's body (where the bar is already part of the padding)
  /// and from outside it.
  static double topInset(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GlassInset>()?.top ??
      MediaQuery.paddingOf(context).top + 60;

  @override
  State<GlassPage> createState() => _GlassPageState();
}

class _GlassPageState extends State<GlassPage> {
  final ValueNotifier<bool> _collapsed = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _collapsed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _GlassInset(
    top: MediaQuery.paddingOf(context).top + 60,
    child: Scaffold(
      extendBodyBehindAppBar: true,
      backgroundColor: context.palette.bg,
      appBar: GlassBar(
        title: widget.title,
        actions: widget.actions,
        titleVisible: _collapsed,
      ),
      body: Ambient(
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: (ScrollUpdateNotification n) {
            if (n.depth == 0 && n.metrics.axis == Axis.vertical) {
              _collapsed.value = n.metrics.pixels > 36;
            }
            return false;
          },
          child: widget.body,
        ),
      ),
    ),
  );
}

class _GlassInset extends InheritedWidget {
  const _GlassInset({required this.top, required super.child});

  final double top;

  @override
  bool updateShouldNotify(_GlassInset old) => old.top != top;
}

/// The large, bold page title iOS shows above a list.
class LargeTitle extends StatelessWidget {
  const LargeTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
    child: Text(text, style: context.text.displaySmall),
  );
}

/// An iOS 26-style sheet: floating glass, inset from the screen edges.
Future<T?> showGlassSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    builder: (BuildContext ctx) {
      final Palette p = ctx.palette;
      return SafeArea(
        minimum: const EdgeInsets.only(bottom: 8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Glass(
            radius: 38,
            thick: true,
            blur: 30,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const SizedBox(height: 8),
                Container(
                  width: 36,
                  height: 5,
                  decoration: BoxDecoration(
                    color: p.faint.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                Flexible(child: builder(ctx)),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// An iOS 26-style alert: a glass card with capsule buttons side by side.
Future<bool> showGlassAlert(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  bool destructive = false,
}) async {
  final bool? ok = await showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Dismiss',
    barrierColor: Colors.black.withValues(alpha: 0.35),
    transitionDuration: const Duration(milliseconds: 260),
    transitionBuilder: (_, Animation<double> a, _, Widget child) {
      final Animation<double> c = CurvedAnimation(
        parent: a,
        curve: Curves.easeOutBack,
        reverseCurve: Curves.easeIn,
      );
      return FadeTransition(
        opacity: a,
        child: ScaleTransition(
          scale: Tween<double>(begin: 1.12, end: 1).animate(c),
          child: child,
        ),
      );
    },
    pageBuilder: (BuildContext ctx, _, _) {
      final Palette p = ctx.palette;
      final TextTheme t = ctx.text;
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 44),
          child: Material(
            type: MaterialType.transparency,
            child: Glass(
              radius: 34,
              thick: true,
              blur: 30,
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: t.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: t.bodyMedium?.copyWith(color: p.muted),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: _AlertButton(
                          label: 'Cancel',
                          onTap: () => Navigator.pop(ctx, false),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _AlertButton(
                          label: action,
                          color: destructive ? p.danger : p.accent,
                          onTap: () => Navigator.pop(ctx, true),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
  return ok ?? false;
}

class _AlertButton extends StatelessWidget {
  const _AlertButton({required this.label, required this.onTap, this.color});

  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 48,
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          shape: const StadiumBorder(),
          color: (color ?? p.text).withValues(
            alpha: color == null ? 0.08 : 0.16,
          ),
        ),
        child: Text(
          label,
          style: context.text.titleMedium?.copyWith(color: color ?? p.text),
        ),
      ),
    );
  }
}
