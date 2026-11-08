import 'package:flutter/material.dart';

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

  static ThemeData normalTheme(Brightness brightness) => ThemeData(
    useMaterial3: true,
    colorSchemeSeed: Colors.blue,
    brightness: brightness,
  );

  static ThemeData highContrastTheme(Brightness brightness) {
    final scheme = highContrastScheme(brightness);

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      // Cards are told apart by a solid outline, not by a faint tint.
      cardTheme: CardThemeData(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: scheme.outline, width: 1.5),
        ),
      ),
      dividerTheme: DividerThemeData(color: scheme.outline),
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
