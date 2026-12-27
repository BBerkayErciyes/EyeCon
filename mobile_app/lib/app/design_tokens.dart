import 'package:flutter/material.dart';

/// Design tokens of the EyeCon app (UI step 3, approved 2026-12-08).
///
/// Every value here is chosen for low-vision users first: large targets,
/// thick outlines and generous gaps. Screens use these names instead of raw
/// numbers so a value can change in one place.

/// Spacing scale in dp.
abstract final class EyeConSpace {
  static const double xxs = 4;
  static const double xs = 8;
  static const double s = 16;
  static const double m = 24;
  static const double l = 32;

  /// Padding between the screen edge and the content.
  static const double screen = 20;

  /// Minimum gap between two tappable items (so a finger or a screen-reader
  /// double tap does not hit the neighbour).
  static const double betweenTargets = 16;
}

/// Touch-target heights in dp. All are above iOS 44 pt and Android 48 dp.
abstract final class EyeConTargets {
  /// Every tappable item, both sides.
  static const double min = 56;

  /// Full-width main actions ("Nesne tanı", "Devam").
  static const double action = 72;

  /// Critical actions (Başlat / Durdur, "Tekrar oku").
  static const double critical = 96;
}

/// Corner radii.
abstract final class EyeConShapes {
  static const double card = 16;
  static const double control = 14;
  static const double field = 12;
}

/// Stroke widths. A visible outline lets a low-vision user find a button even
/// when its icon or label is not readable.
abstract final class EyeConStroke {
  static const double border = 2;
  static const double focus = 3;
  static const double sos = 3;
}

/// Icon sizes. Icons always come with a text label and are hidden from the
/// screen reader.
abstract final class EyeConIconSize {
  static const double button = 32;
  static const double list = 28;
}

/// Atkinson Hyperlegible Next (Braille Institute, OFL) everywhere: its letter
/// shapes keep I/l/1 and O/0 apart for low vision.
abstract final class EyeConFonts {
  static const String family = 'AtkinsonHyperlegibleNext';

  /// Kept for older call sites: body and headings share one family now.
  static const String body = family;

  /// [base] as a heading (bold, same family).
  static TextStyle? asHeading(TextStyle? base) =>
      base?.copyWith(fontFamily: family, fontWeight: FontWeight.w700);
}

/// Named type tokens and the Material text style each one maps to.
///
/// | Token    | Size / weight | Material role  |
/// |----------|---------------|----------------|
/// | display  | 34 / 800      | headlineLarge  |
/// | title    | 28 / 700      | headlineMedium |
/// | heading  | 24 / 700      | titleLarge     |
/// | button   | 22 / 700      | labelLarge     |
/// | body     | 20 / 600      | bodyLarge      |
/// | caption  | 18 / 600      | bodySmall      |
///
/// 18 sp is the smallest size in the app. Text scaling is never clamped.
abstract final class EyeConType {
  static const double lineHeight = 1.35;
  static const double letterSpacing = 0.2;

  static TextTheme textTheme(Color color) {
    TextStyle style(double size, FontWeight weight) => TextStyle(
      fontFamily: EyeConFonts.family,
      fontSize: size,
      fontWeight: weight,
      height: lineHeight,
      letterSpacing: letterSpacing,
      color: color,
    );

    return TextTheme(
      displayLarge: style(40, FontWeight.w800),
      displayMedium: style(36, FontWeight.w800),
      displaySmall: style(34, FontWeight.w800),
      headlineLarge: style(34, FontWeight.w800),
      headlineMedium: style(28, FontWeight.w700),
      headlineSmall: style(26, FontWeight.w700),
      titleLarge: style(24, FontWeight.w700),
      titleMedium: style(22, FontWeight.w700),
      titleSmall: style(20, FontWeight.w700),
      bodyLarge: style(20, FontWeight.w600),
      bodyMedium: style(20, FontWeight.w600),
      bodySmall: style(18, FontWeight.w600),
      labelLarge: style(22, FontWeight.w700),
      labelMedium: style(18, FontWeight.w600),
      labelSmall: style(18, FontWeight.w600),
    );
  }
}

/// Colours that are not Material roles. Read with
/// `Theme.of(context).extension<EyeConPalette>()!` or [EyeConPalette.of].
///
/// Contrast (computed, WCAG): every text colour is at least 7:1 on the
/// surfaces it is used on; see `test/app/app_theme_test.dart`.
@immutable
class EyeConPalette extends ThemeExtension<EyeConPalette> {
  /// Main action fill (sky blue in dark, deep blue in light) and its text.
  final Color action;
  final Color onAction;

  /// Outline around the main action.
  final Color actionBorder;

  /// Focus ring and links.
  final Color focus;

  /// Status colours, always used with an icon and a word, never alone. Warnings
  /// are red like errors, to stand out; their icon and word tell them apart.
  final Color success;
  final Color warning;
  final Color danger;

  /// SOS only: panel fill, its text and its outline (white in the dark theme,
  /// because the red panel on black is only 2.9:1).
  final Color sos;
  final Color onSos;
  final Color sosBorder;

  const EyeConPalette({
    required this.action,
    required this.onAction,
    required this.actionBorder,
    required this.focus,
    required this.success,
    required this.warning,
    required this.danger,
    required this.sos,
    required this.onSos,
    required this.sosBorder,
  });

  static const dark = EyeConPalette(
    action: Color(0xFF6CB4FF),
    onAction: Color(0xFF000000),
    actionBorder: Color(0xFF6CB4FF),
    focus: Color(0xFF4DD0FF),
    success: Color(0xFF7CF29A),
    warning: Color(0xFFFF8A80),
    danger: Color(0xFFFF8A80),
    sos: Color(0xFF96001A),
    onSos: Color(0xFFFFFFFF),
    sosBorder: Color(0xFFFFFFFF),
  );

  static const light = EyeConPalette(
    action: Color(0xFF00449A),
    onAction: Color(0xFFFFFFFF),
    actionBorder: Color(0xFF00449A),
    focus: Color(0xFF00449A),
    success: Color(0xFF14501A),
    warning: Color(0xFF96001A),
    danger: Color(0xFF96001A),
    sos: Color(0xFF96001A),
    onSos: Color(0xFFFFFFFF),
    sosBorder: Color(0xFF111111),
  );

  static EyeConPalette of(BuildContext context) =>
      Theme.of(context).extension<EyeConPalette>() ??
      (Theme.of(context).brightness == Brightness.dark ? dark : light);

  @override
  EyeConPalette copyWith({
    Color? action,
    Color? onAction,
    Color? actionBorder,
    Color? focus,
    Color? success,
    Color? warning,
    Color? danger,
    Color? sos,
    Color? onSos,
    Color? sosBorder,
  }) => EyeConPalette(
    action: action ?? this.action,
    onAction: onAction ?? this.onAction,
    actionBorder: actionBorder ?? this.actionBorder,
    focus: focus ?? this.focus,
    success: success ?? this.success,
    warning: warning ?? this.warning,
    danger: danger ?? this.danger,
    sos: sos ?? this.sos,
    onSos: onSos ?? this.onSos,
    sosBorder: sosBorder ?? this.sosBorder,
  );

  @override
  EyeConPalette lerp(EyeConPalette? other, double t) {
    if (other == null) return this;

    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;

    return EyeConPalette(
      action: mix(action, other.action),
      onAction: mix(onAction, other.onAction),
      actionBorder: mix(actionBorder, other.actionBorder),
      focus: mix(focus, other.focus),
      success: mix(success, other.success),
      warning: mix(warning, other.warning),
      danger: mix(danger, other.danger),
      sos: mix(sos, other.sos),
      onSos: mix(onSos, other.onSos),
      sosBorder: mix(sosBorder, other.sosBorder),
    );
  }
}
