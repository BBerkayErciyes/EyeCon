import 'package:flutter/material.dart';

/// Corner radii shared by every theme.
abstract final class EyeConShapes {
  static const double card = 24;
  static const double control = 20;
  static const double field = 16;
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
      _compose(beaconScheme(brightness));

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

  /// Shared component shapes: every theme (normal and high contrast) uses them,
  /// only the colour scheme differs.
  static ThemeData _compose(ColorScheme scheme) {
    final base = ThemeData(useMaterial3: true, colorScheme: scheme);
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
        titleTextStyle: base.textTheme.titleLarge?.copyWith(
          color: scheme.onSurface,
          fontSize: 26,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.5,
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
        style: FilledButton.styleFrom(shape: control),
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
        shape: _cardShape(BorderSide(color: scheme.outlineVariant)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: control,
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant),
    );
  }

  /// "Gece Feneri": deep night navy with a beacon amber. Amber means "the
  /// assistant is on / this is selected"; red is kept for stop, errors and SOS.
  /// WCAG AA checked in `app_theme_test.dart`.
  static ColorScheme beaconScheme(Brightness brightness) {
    if (brightness == Brightness.light) {
      return const ColorScheme(
        brightness: Brightness.light,
        primary: Color(0xFF16213E),
        onPrimary: Color(0xFFFFFFFF),
        primaryContainer: Color(0xFFFFC53D),
        onPrimaryContainer: Color(0xFF14100A),
        secondary: Color(0xFF3D4A6B),
        onSecondary: Color(0xFFFFFFFF),
        secondaryContainer: Color(0xFFFFE6A8),
        onSecondaryContainer: Color(0xFF231A00),
        tertiary: Color(0xFF8A3F00),
        onTertiary: Color(0xFFFFFFFF),
        tertiaryContainer: Color(0xFFFFDDC2),
        onTertiaryContainer: Color(0xFF331400),
        error: Color(0xFFB3151B),
        onError: Color(0xFFFFFFFF),
        errorContainer: Color(0xFFFFD9D4),
        onErrorContainer: Color(0xFF410004),
        surface: Color(0xFFF6F3EC),
        onSurface: Color(0xFF111627),
        onSurfaceVariant: Color(0xFF434A5E),
        surfaceContainerLowest: Color(0xFFFFFFFF),
        surfaceContainerLow: Color(0xFFFFFFFF),
        surfaceContainer: Color(0xFFFFFFFF),
        surfaceContainerHigh: Color(0xFFF0ECE2),
        surfaceContainerHighest: Color(0xFFE9E4D8),
        outline: Color(0xFF6B7186),
        outlineVariant: Color(0xFFDDD7C8),
        inverseSurface: Color(0xFF1B2236),
        onInverseSurface: Color(0xFFF6F3EC),
        inversePrimary: Color(0xFFFFC53D),
      );
    }

    return const ColorScheme(
      brightness: Brightness.dark,
      primary: Color(0xFFFFC53D),
      onPrimary: Color(0xFF14100A),
      primaryContainer: Color(0xFFF2B632),
      onPrimaryContainer: Color(0xFF14100A),
      secondary: Color(0xFFB7C4EA),
      onSecondary: Color(0xFF16213E),
      secondaryContainer: Color(0xFF3B3114),
      onSecondaryContainer: Color(0xFFFFE6A8),
      tertiary: Color(0xFFFFB783),
      onTertiary: Color(0xFF4D2200),
      tertiaryContainer: Color(0xFF52290A),
      onTertiaryContainer: Color(0xFFFFE2CF),
      error: Color(0xFFFF8F85),
      onError: Color(0xFF3C0003),
      errorContainer: Color(0xFF5F1216),
      onErrorContainer: Color(0xFFFFE2DE),
      surface: Color(0xFF090D18),
      onSurface: Color(0xFFF2F0EA),
      onSurfaceVariant: Color(0xFFBFC4D4),
      surfaceContainerLowest: Color(0xFF05080F),
      surfaceContainerLow: Color(0xFF121829),
      surfaceContainer: Color(0xFF0F1524),
      surfaceContainerHigh: Color(0xFF1A2136),
      surfaceContainerHighest: Color(0xFF222A42),
      outline: Color(0xFF8B92A8),
      outlineVariant: Color(0xFF2A3350),
      inverseSurface: Color(0xFFF2F0EA),
      onInverseSurface: Color(0xFF111627),
      inversePrimary: Color(0xFF6E5100),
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
