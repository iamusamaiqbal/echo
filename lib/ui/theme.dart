import 'package:flutter/foundation.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';

/// SF Pro, the system font, on Apple devices. Its licence only allows it on
/// Apple platforms, so Android uses Inter, the closest open match.
String? get appFontFamily =>
    defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS
    ? null
    : 'Inter';

/// The app's palette. Dark-first: the dark palette is the design, the light
/// one is a faithful inversion for people who ask for it.
@immutable
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.bg,
    required this.surface,
    required this.raised,
    required this.border,
    required this.text,
    required this.muted,
    required this.faint,
    required this.accent,
    required this.accent2,
    required this.brand,
    required this.danger,
    required this.success,
    required this.userBubble,
  });

  /// Page background.
  final Color bg;

  /// Cards, sheets, the composer.
  final Color surface;

  /// Things that sit on a surface: chips, selected rows.
  final Color raised;
  final Color border;
  final Color text;
  final Color muted;
  final Color faint;

  /// Interactive tint (iOS system blue) and the cyan end of the brand
  /// gradient; [brand] is its indigo start.
  final Color accent;
  final Color accent2;
  final Color brand;
  final Color danger;
  final Color success;
  final Color userBubble;

  LinearGradient get gradient => LinearGradient(
    colors: <Color>[brand, accent2],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  // Light blue and white. Built on iOS system colors (blue, sky, label and
  // fill grays), so it still feels native.
  static const Palette light = Palette(
    bg: Color(0xFFFFFFFF),
    surface: Color(0xFFF2F7FD),
    raised: Color(0xFFE4EEFA),
    border: Color(0xFFD5E2F1),
    text: Color(0xFF000000),
    muted: Color(0xFF7D8794),
    faint: Color(0xFFB6C0CC),
    accent: Color(0xFF007AFF),
    accent2: Color(0xFF5AC8FA),
    brand: Color(0xFF2F8CFF),
    danger: Color(0xFFFF3B30),
    success: Color(0xFF34C759),
    userBubble: Color(0xFFDDEBFF),
  );

  static const Palette dark = Palette(
    bg: Color(0xFF000000),
    surface: Color(0xFF1C1C1E),
    raised: Color(0xFF2C2C2E),
    border: Color(0xFF38383A),
    text: Color(0xFFFFFFFF),
    muted: Color(0xFF98989F),
    faint: Color(0xFF5B5B60),
    accent: Color(0xFF0A84FF),
    accent2: Color(0xFF64D2FF),
    brand: Color(0xFF3D8BFF),
    danger: Color(0xFFFF453A),
    success: Color(0xFF30D158),
    userBubble: Color(0xFF1B3A63),
  );

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(Palette? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return Palette(
      bg: l(bg, other.bg),
      surface: l(surface, other.surface),
      raised: l(raised, other.raised),
      border: l(border, other.border),
      text: l(text, other.text),
      muted: l(muted, other.muted),
      faint: l(faint, other.faint),
      accent: l(accent, other.accent),
      accent2: l(accent2, other.accent2),
      brand: l(brand, other.brand),
      danger: l(danger, other.danger),
      success: l(success, other.success),
      userBubble: l(userBubble, other.userBubble),
    );
  }
}

extension PaletteContext on BuildContext {
  Palette get palette => Theme.of(this).extension<Palette>()!;
  TextTheme get text => Theme.of(this).textTheme;
}

ThemeData buildTheme(Brightness brightness) {
  final bool dark = brightness == Brightness.dark;
  final Palette p = dark ? Palette.dark : Palette.light;

  final ColorScheme scheme =
      ColorScheme.fromSeed(
        seedColor: p.accent,
        brightness: brightness,
      ).copyWith(
        primary: p.accent,
        secondary: p.accent2,
        surface: p.surface,
        onSurface: p.text,
        onSurfaceVariant: p.muted,
        outline: p.border,
        outlineVariant: p.border,
        error: p.danger,
      );

  // Apple's text styles (iOS Human Interface Guidelines): size, weight,
  // line height and the tracking SF Pro uses at each size.
  TextStyle s(double size, FontWeight w, double lineHeight, double tracking) =>
      TextStyle(
        fontFamily: appFontFamily,
        fontSize: size,
        fontWeight: w,
        height: lineHeight / size,
        letterSpacing: tracking,
        color: p.text,
      );

  final TextTheme text = TextTheme(
    // Large Title, Title 1, Title 2, Title 3
    displaySmall: s(34, FontWeight.w700, 41, 0.40),
    headlineMedium: s(28, FontWeight.w700, 34, 0.38),
    headlineSmall: s(22, FontWeight.w700, 28, -0.26),
    titleLarge: s(20, FontWeight.w600, 25, -0.45),
    // Headline, Subheadline (semibold)
    titleMedium: s(17, FontWeight.w600, 22, -0.43),
    titleSmall: s(15, FontWeight.w600, 20, -0.23),
    // Body, Subheadline, Footnote
    bodyLarge: s(17, FontWeight.w400, 22, -0.43),
    bodyMedium: s(15, FontWeight.w400, 20, -0.23),
    bodySmall: s(13, FontWeight.w400, 18, -0.08).copyWith(color: p.muted),
    // Callout (semibold), Caption 1, Caption 2
    labelLarge: s(16, FontWeight.w600, 21, -0.31),
    labelMedium: s(12, FontWeight.w400, 16, 0).copyWith(color: p.muted),
    labelSmall: s(11, FontWeight.w400, 13, 0.06).copyWith(color: p.muted),
  );

  return ThemeData(
    useMaterial3: true,
    // Behave like iOS on every phone: bouncing scroll, swipe-back, iOS text
    // selection handles and copy/paste menu, iOS scrollbars.
    platform: TargetPlatform.iOS,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.bg,
    fontFamily: appFontFamily,
    textTheme: text,
    extensions: <ThemeExtension<dynamic>>[p],
    // iOS has no ink ripples; it highlights instead.
    splashFactory: NoSplash.splashFactory,
    highlightColor: p.text.withValues(alpha: 0.06),
    // iOS-style push: slide in from the right, swipe back from the edge.
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        TargetPlatform.android: CupertinoPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      },
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      foregroundColor: p.text,
      titleTextStyle: text.titleMedium,
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: p.bg,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(),
      width: 304,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      modalBarrierColor: Colors.black.withValues(alpha: dark ? 0.45 : 0.2),
      showDragHandle: false,
      dragHandleColor: p.faint,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dark ? p.surface : Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(34)),
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyMedium?.copyWith(color: p.muted),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: p.raised,
      contentTextStyle: text.bodyMedium,
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: const StadiumBorder(),
    ),
    dividerTheme: DividerThemeData(color: p.border, thickness: 1, space: 1),
    iconTheme: IconThemeData(color: p.text, size: 22),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: p.accent,
      selectionColor: p.accent.withValues(alpha: 0.35),
      selectionHandleColor: p.accent,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: p.accent,
      inactiveTrackColor: p.raised,
      thumbColor: p.text,
      overlayColor: p.accent.withValues(alpha: 0.15),
      trackHeight: 4,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (Set<WidgetState> s) =>
            s.contains(WidgetState.selected) ? Colors.white : p.muted,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (Set<WidgetState> s) =>
            s.contains(WidgetState.selected) ? p.accent : p.raised,
      ),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: p.accent,
      linearTrackColor: p.raised,
      circularTrackColor: p.raised,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      textStyle: text.bodyLarge,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: p.raised,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: p.border),
      ),
      textStyle: text.labelMedium?.copyWith(color: p.text),
    ),
  );
}
