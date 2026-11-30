import 'package:flutter/material.dart';

/// Playfair Display for headings, Inter for everything else (body text,
/// buttons, warnings: Playfair's thin strokes are harder at small sizes).
abstract final class EyeConFonts {
  static const String body = 'Inter';
  static const String heading = 'PlayfairDisplay';

  /// [base] as a heading. Lining figures: Playfair's default old-style digits
  /// are harder to read in times and step numbers.
  static TextStyle? asHeading(TextStyle? base) => base?.copyWith(
    fontFamily: heading,
    fontWeight: FontWeight.w700,
    letterSpacing: 0,
    fontFeatures: const [FontFeature.liningFigures()],
  );
}

/// Corner radii shared by every theme.
abstract final class EyeConShapes {
  static const double card = 16;
  static const double control = 14;
  static const double field = 12;
}

/// Brand colours that are not Material roles.
abstract final class EyeConColors {
  /// The call-to-action yellow. Always used as a FILL under near-black text:
  /// on white it is far below 3:1, so it never carries an icon or a line alone.
  static const Color sunshine = Color(0xFFFFEB4D);
  static const Color onSunshine = Color(0xFF121212);

  /// Pure red, reserved for SOS. Small text on it must be black (5.3:1);
  /// white on it is only 4.0:1 (large text).
  static const Color sos = Color(0xFFFF0000);
  static const Color onSos = Color(0xFF000000);
}

/// The four themes of the app: normal and high contrast, light and dark.
///
/// High contrast is OFF by default. It follows the system flag
/// (`MediaQuery.highContrast`) until the user chooses; the user's choice
/// ([userChoice]) then wins over the system flag in both directions.
class AppThemes {
  final ThemeData light;
  final ThemeData dark;

  /// Used when the system high-contrast flag is on.
  final ThemeData highContrastLight;
  final ThemeData highContrastDark;

  const AppThemes._(
    this.light,
    this.dark,
    this.highContrastLight,
    this.highContrastDark,
  );

  /// [userChoice]: null = follow the system flag; true = always high contrast;
  /// false = never (even if the system flag is on).
  factory AppThemes.resolve(bool? userChoice) {
    final normalLight = normalTheme(Brightness.light);
    final normalDark = normalTheme(Brightness.dark);
    final hcLight = highContrastTheme(Brightness.light);
    final hcDark = highContrastTheme(Brightness.dark);

    return switch (userChoice) {
      true => AppThemes._(hcLight, hcDark, hcLight, hcDark),
      false => AppThemes._(normalLight, normalDark, normalLight, normalDark),
      null => AppThemes._(normalLight, normalDark, hcLight, hcDark),
    };
  }

  static ThemeData normalTheme(Brightness brightness) =>
      _compose(careScheme(brightness), brandButtons: true);

  static ThemeData highContrastTheme(Brightness brightness) {
    final scheme = highContrastScheme(brightness);
    final base = _compose(scheme);

    return base.copyWith(
      // Cards are told apart by a solid outline, not by a faint tint.
      cardTheme: base.cardTheme.copyWith(
        shape: _cardShape(BorderSide(color: scheme.outline, width: 1.5)),
      ),
      dividerTheme: DividerThemeData(color: scheme.outline),
    );
  }

  static RoundedRectangleBorder _cardShape(BorderSide side) =>
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(EyeConShapes.card),
        side: side,
      );

  /// The yellow call to action. The navy edge (light theme) keeps the button's
  /// shape visible for low vision, since yellow on white barely contrasts.
  static ButtonStyle _sunshineButton(ColorScheme scheme) => ButtonStyle(
    backgroundColor: WidgetStateProperty.resolveWith(
      (states) =>
          states.contains(WidgetState.disabled) ? null : EyeConColors.sunshine,
    ),
    foregroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.disabled)
          ? null
          : EyeConColors.onSunshine,
    ),
    side: WidgetStateProperty.resolveWith(
      (states) =>
          states.contains(WidgetState.disabled) ||
              scheme.brightness == Brightness.dark
          ? null
          : BorderSide(color: scheme.primary, width: 1.5),
    ),
  );

  /// Shared component shapes: every theme (normal and high contrast) uses them,
  /// only the colour scheme differs.
  static ThemeData _compose(ColorScheme scheme, {bool brandButtons = false}) {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: EyeConFonts.body,
    );
    final control = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(EyeConShapes.control),
    );
    OutlineInputBorder field(Color color, double width) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(EyeConShapes.field),
      borderSide: BorderSide(color: color, width: width),
    );

    return base.copyWith(
      scaffoldBackgroundColor: scheme.surface,
      appBarTheme: AppBarThemeData(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleSpacing: 20,
        titleTextStyle: EyeConFonts.asHeading(
          base.textTheme.titleLarge?.copyWith(
            color: scheme.onSurface,
            fontSize: 26,
          ),
        ),
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceContainerLow,
        elevation: 0,
        // No side margin: cards line up with the full-width buttons.
        margin: const EdgeInsets.symmetric(vertical: 4),
        shape: _cardShape(BorderSide(color: scheme.outlineVariant)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: control,
          minimumSize: const Size(64, 52),
        ).merge(brandButtons ? _sunshineButton(scheme) : null),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: control,
          side: BorderSide(color: scheme.outline, width: 1.5),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(shape: control),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(shape: control),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(shape: WidgetStatePropertyAll(control)),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: scheme.surfaceContainerLow,
        border: field(scheme.outline, 1),
        enabledBorder: field(scheme.outline, 1),
        focusedBorder: field(scheme.primary, 2.5),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: const StadiumBorder(),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      dialogTheme: DialogThemeData(
        titleTextStyle: EyeConFonts.asHeading(
          base.textTheme.headlineSmall?.copyWith(color: scheme.onSurface),
        ),
        shape: _cardShape(BorderSide(color: scheme.outlineVariant)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: control,
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant),
    );
  }

  /// "Care": white and sky blue with a sunshine yellow for the main action and
  /// navy for icons, links and focus. Red is for stop and errors; SOS uses
  /// [EyeConColors.sos]. WCAG AA checked in `app_theme_test.dart`.
  static ColorScheme careScheme(Brightness brightness) {
    if (brightness == Brightness.light) {
      return const ColorScheme(
        brightness: Brightness.light,
        primary: Color(0xFF0B2A55),
        onPrimary: Color(0xFFFFFFFF),
        primaryContainer: EyeConColors.sunshine,
        onPrimaryContainer: EyeConColors.onSunshine,
        secondary: Color(0xFF1E4E8C),
        onSecondary: Color(0xFFFFFFFF),
        secondaryContainer: Color(0xFFD6E6FD),
        onSecondaryContainer: Color(0xFF0B2A55),
        tertiary: Color(0xFF7A4100),
        onTertiary: Color(0xFFFFFFFF),
        tertiaryContainer: Color(0xFFFFE7CC),
        onTertiaryContainer: Color(0xFF331C00),
        error: Color(0xFFB80000),
        onError: Color(0xFFFFFFFF),
        errorContainer: Color(0xFFFFDDD9),
        onErrorContainer: Color(0xFF410000),
        surface: Color(0xFFF7F9FC),
        onSurface: Color(0xFF1A1C20),
        onSurfaceVariant: Color(0xFF444B58),
        surfaceContainerLowest: Color(0xFFFFFFFF),
        surfaceContainerLow: Color(0xFFFFFFFF),
        surfaceContainer: Color(0xFFFFFFFF),
        surfaceContainerHigh: Color(0xFFEEF3FA),
        surfaceContainerHighest: Color(0xFFD6E6FD),
        outline: Color(0xFF6A7383),
        outlineVariant: Color(0xFFDDE2EA),
        inverseSurface: Color(0xFF1A1C20),
        onInverseSurface: Color(0xFFF7F9FC),
        inversePrimary: EyeConColors.sunshine,
      );
    }

    return const ColorScheme(
      brightness: Brightness.dark,
      primary: EyeConColors.sunshine,
      onPrimary: EyeConColors.onSunshine,
      primaryContainer: EyeConColors.sunshine,
      onPrimaryContainer: EyeConColors.onSunshine,
      secondary: Color(0xFFAECBFA),
      onSecondary: Color(0xFF06213F),
      secondaryContainer: Color(0xFF1F3A63),
      onSecondaryContainer: Color(0xFFE2EDFF),
      tertiary: Color(0xFFFFC183),
      onTertiary: Color(0xFF462400),
      tertiaryContainer: Color(0xFF563100),
      onTertiaryContainer: Color(0xFFFFE7CC),
      error: Color(0xFFFF9187),
      onError: Color(0xFF3C0000),
      errorContainer: Color(0xFF6B0A0A),
      onErrorContainer: Color(0xFFFFE3DF),
      surface: Color(0xFF0D131D),
      onSurface: Color(0xFFF1F3F8),
      onSurfaceVariant: Color(0xFFC2C9D6),
      surfaceContainerLowest: Color(0xFF080D15),
      surfaceContainerLow: Color(0xFF161E2C),
      surfaceContainer: Color(0xFF131A27),
      surfaceContainerHigh: Color(0xFF1E2839),
      surfaceContainerHighest: Color(0xFF1B3052),
      outline: Color(0xFF8D97A9),
      outlineVariant: Color(0xFF2B3649),
      inverseSurface: Color(0xFFF1F3F8),
      onInverseSurface: Color(0xFF1A1C20),
      inversePrimary: Color(0xFF6B5E00),
    );
  }

  /// WCAG AA checked in `app_theme_test.dart` (text 4.5:1, components 3:1).
  static ColorScheme highContrastScheme(Brightness brightness) {
    if (brightness == Brightness.light) {
      return const ColorScheme(
        brightness: Brightness.light,
        primary: Color(0xFF002B80),
        onPrimary: Color(0xFFFFFFFF),
        primaryContainer: Color(0xFFCFE0FF),
        onPrimaryContainer: Color(0xFF000000),
        secondary: Color(0xFF004D40),
        onSecondary: Color(0xFFFFFFFF),
        secondaryContainer: Color(0xFFCDEEE7),
        onSecondaryContainer: Color(0xFF000000),
        tertiary: Color(0xFF5A2D00),
        onTertiary: Color(0xFFFFFFFF),
        tertiaryContainer: Color(0xFFFFE9B0),
        onTertiaryContainer: Color(0xFF000000),
        error: Color(0xFF8C0000),
        onError: Color(0xFFFFFFFF),
        errorContainer: Color(0xFFFFD5D1),
        onErrorContainer: Color(0xFF000000),
        surface: Color(0xFFFFFFFF),
        onSurface: Color(0xFF000000),
        onSurfaceVariant: Color(0xFF1A1A1A),
        surfaceContainerHighest: Color(0xFFDCDCDC),
        outline: Color(0xFF000000),
        outlineVariant: Color(0xFF404040),
      );
    }

    return const ColorScheme(
      brightness: Brightness.dark,
      primary: Color(0xFFA8C7FF),
      onPrimary: Color(0xFF000000),
      primaryContainer: Color(0xFF0B2A66),
      onPrimaryContainer: Color(0xFFFFFFFF),
      secondary: Color(0xFF8FE3D0),
      onSecondary: Color(0xFF000000),
      secondaryContainer: Color(0xFF00382F),
      onSecondaryContainer: Color(0xFFFFFFFF),
      tertiary: Color(0xFFFFD28A),
      onTertiary: Color(0xFF000000),
      tertiaryContainer: Color(0xFF4A2A00),
      onTertiaryContainer: Color(0xFFFFFFFF),
      error: Color(0xFFFFB4AB),
      onError: Color(0xFF000000),
      errorContainer: Color(0xFF5C0000),
      onErrorContainer: Color(0xFFFFFFFF),
      surface: Color(0xFF000000),
      onSurface: Color(0xFFFFFFFF),
      onSurfaceVariant: Color(0xFFE6E6E6),
      surfaceContainerHighest: Color(0xFF2A2A2A),
      outline: Color(0xFFFFFFFF),
      outlineVariant: Color(0xFFBFBFBF),
    );
  }
}
