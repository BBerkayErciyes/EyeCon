import 'package:flutter/material.dart';

import '../domain/entities/app_appearance.dart';
import 'design_tokens.dart';

export 'design_tokens.dart';

/// Brand colours used directly by a few widgets. New code should read
/// [EyeConPalette.of] instead; these stay the same in both themes.
abstract final class EyeConColors {
  /// Sky blue, for use on black.
  static const Color sky = Color(0xFF6CB4FF);

  /// SOS red with white text (9.1:1).
  static const Color sos = Color(0xFF96001A);
  static const Color onSos = Color(0xFFFFFFFF);
}

/// The two themes of the app. Both are high contrast: there is no
/// low-contrast option (UI step 3, an approved deviation from SDD §3.5.2,
/// where high contrast was an optional switch).
class AppThemes {
  final ThemeData theme;
  final ThemeMode mode;

  const AppThemes._(this.theme, this.mode);

  factory AppThemes.resolve(AppAppearance appearance) => switch (appearance) {
    AppAppearance.dark => AppThemes._(dark, ThemeMode.dark),
    AppAppearance.light => AppThemes._(light, ThemeMode.light),
  };

  static final ThemeData dark = build(Brightness.dark);
  static final ThemeData light = build(Brightness.light);

  static ThemeData build(Brightness brightness) {
    final scheme = schemeFor(brightness);
    final palette = brightness == Brightness.dark
        ? EyeConPalette.dark
        : EyeConPalette.light;

    return _compose(scheme, palette);
  }

  static ColorScheme schemeFor(Brightness brightness) =>
      brightness == Brightness.dark ? _darkScheme : _lightScheme;

  /// Near-black background with off-white text (18.8:1): pure white on pure
  /// black blurs ("halation") for some eyes.
  static const ColorScheme _darkScheme = ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFF6CB4FF),
    onPrimary: Color(0xFF000000),
    primaryContainer: Color(0xFF6CB4FF),
    onPrimaryContainer: Color(0xFF000000),
    secondary: Color(0xFF4DD0FF),
    onSecondary: Color(0xFF000000),
    secondaryContainer: Color(0xFF262626),
    onSecondaryContainer: Color(0xFFF2F2F2),
    tertiary: Color(0xFFFFB74D),
    onTertiary: Color(0xFF000000),
    tertiaryContainer: Color(0xFF2A1A00),
    onTertiaryContainer: Color(0xFFF2F2F2),
    error: Color(0xFFFF8A80),
    onError: Color(0xFF000000),
    errorContainer: Color(0xFF2A0A0A),
    onErrorContainer: Color(0xFFF2F2F2),
    surface: Color(0xFF000000),
    onSurface: Color(0xFFF2F2F2),
    onSurfaceVariant: Color(0xFFCFCFCF),
    surfaceContainerLowest: Color(0xFF000000),
    surfaceContainerLow: Color(0xFF161616),
    surfaceContainer: Color(0xFF161616),
    surfaceContainerHigh: Color(0xFF1F1F1F),
    surfaceContainerHighest: Color(0xFF262626),
    outline: Color(0xFFBDBDBD),
    outlineVariant: Color(0xFF8A8A8A),
    inverseSurface: Color(0xFFF2F2F2),
    onInverseSurface: Color(0xFF000000),
    inversePrimary: Color(0xFF00449A),
  );

  static const ColorScheme _lightScheme = ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF00449A),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFF00449A),
    onPrimaryContainer: Color(0xFFFFFFFF),
    secondary: Color(0xFF00449A),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFE0E0E0),
    onSecondaryContainer: Color(0xFF111111),
    tertiary: Color(0xFF6B3500),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFFFF0DC),
    onTertiaryContainer: Color(0xFF111111),
    error: Color(0xFF96001A),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFFE5E8),
    onErrorContainer: Color(0xFF111111),
    surface: Color(0xFFFFFFFF),
    onSurface: Color(0xFF111111),
    onSurfaceVariant: Color(0xFF3A3A3A),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFF2F2F2),
    surfaceContainer: Color(0xFFF2F2F2),
    surfaceContainerHigh: Color(0xFFEBEBEB),
    surfaceContainerHighest: Color(0xFFE0E0E0),
    outline: Color(0xFF4A4A4A),
    outlineVariant: Color(0xFF6E6E6E),
    inverseSurface: Color(0xFF111111),
    onInverseSurface: Color(0xFFFFFFFF),
    inversePrimary: Color(0xFF6CB4FF),
  );

  static RoundedRectangleBorder _shape(double radius, [BorderSide? side]) =>
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: side ?? BorderSide.none,
      );

  static ThemeData _compose(ColorScheme scheme, EyeConPalette palette) {
    final text = EyeConType.textTheme(scheme.onSurface);
    final border = BorderSide(
      color: scheme.outline,
      width: EyeConStroke.border,
    );
    const minTarget = Size(EyeConTargets.min, EyeConTargets.min);
    const buttonPadding = EdgeInsets.symmetric(
      horizontal: EyeConSpace.screen,
      vertical: EyeConSpace.s,
    );
    final control = _shape(EyeConShapes.control);

    // Secondary buttons (outlined, text, elevated) all look the same: an
    // outline on the surface. There is no text-only "link" button.
    final secondaryButton = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(minTarget),
      padding: const WidgetStatePropertyAll(buttonPadding),
      shape: WidgetStatePropertyAll(control),
      textStyle: WidgetStatePropertyAll(text.labelLarge),
      backgroundColor: WidgetStatePropertyAll(scheme.surface),
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? scheme.onSurfaceVariant
            : scheme.onSurface,
      ),
      side: WidgetStatePropertyAll(border),
      elevation: const WidgetStatePropertyAll(0),
      iconSize: const WidgetStatePropertyAll(EyeConIconSize.button),
    );

    OutlineInputBorder field(Color color, double width) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(EyeConShapes.field),
      borderSide: BorderSide(color: color, width: width),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: scheme.brightness,
      colorScheme: scheme,
      fontFamily: EyeConFonts.family,
      textTheme: text,
      primaryTextTheme: text,
      scaffoldBackgroundColor: scheme.surface,
      canvasColor: scheme.surface,
      focusColor: palette.focus.withValues(alpha: 0.35),
      materialTapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
      extensions: [palette],
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: ReducedMotionTransitionsBuilder(),
          TargetPlatform.iOS: ReducedMotionTransitionsBuilder(),
          TargetPlatform.linux: ReducedMotionTransitionsBuilder(),
          TargetPlatform.macOS: ReducedMotionTransitionsBuilder(),
          TargetPlatform.windows: ReducedMotionTransitionsBuilder(),
        },
      ),
      appBarTheme: AppBarThemeData(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleSpacing: EyeConSpace.screen,
        toolbarHeight: 64,
        titleTextStyle: text.titleLarge,
        iconTheme: IconThemeData(
          color: scheme.onSurface,
          size: EyeConIconSize.button,
        ),
        actionsIconTheme: IconThemeData(
          color: scheme.onSurface,
          size: EyeConIconSize.button,
        ),
      ),
      iconTheme: IconThemeData(
        color: scheme.onSurface,
        size: EyeConIconSize.list,
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceContainerLow,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: EyeConSpace.xs),
        shape: _shape(EyeConShapes.card, border),
      ),
      // Main action: blue fill (sky with black text in the dark theme, deep with
      // white text in the light one). Focus is an outline in the text colour,
      // because the blue focus ring would not show on a blue button.
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(minTarget),
          padding: const WidgetStatePropertyAll(buttonPadding),
          shape: WidgetStatePropertyAll(control),
          textStyle: WidgetStatePropertyAll(text.labelLarge),
          iconSize: const WidgetStatePropertyAll(EyeConIconSize.button),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? scheme.surfaceContainerHighest
                : palette.action,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? scheme.onSurfaceVariant
                : palette.onAction,
          ),
          side: WidgetStateProperty.resolveWith(
            (states) => BorderSide(
              color: states.contains(WidgetState.disabled)
                  ? scheme.outline
                  : states.contains(WidgetState.focused)
                  ? scheme.onSurface
                  : palette.actionBorder,
              width: states.contains(WidgetState.focused)
                  ? EyeConStroke.focus
                  : EyeConStroke.border,
            ),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(style: secondaryButton),
      textButtonTheme: TextButtonThemeData(style: secondaryButton),
      elevatedButtonTheme: ElevatedButtonThemeData(style: secondaryButton),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(minTarget),
          iconSize: const WidgetStatePropertyAll(EyeConIconSize.button),
          foregroundColor: WidgetStatePropertyAll(scheme.onSurface),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(minTarget),
          shape: WidgetStatePropertyAll(control),
          side: WidgetStatePropertyAll(border),
          textStyle: WidgetStatePropertyAll(text.labelLarge),
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: scheme.surfaceContainerLow,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: EyeConSpace.s,
          vertical: EyeConSpace.s,
        ),
        labelStyle: text.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
        floatingLabelStyle: text.bodyLarge?.copyWith(color: scheme.onSurface),
        hintStyle: text.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
        helperStyle: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        errorStyle: text.bodySmall?.copyWith(color: scheme.error),
        border: field(scheme.outline, EyeConStroke.border),
        enabledBorder: field(scheme.outline, EyeConStroke.border),
        focusedBorder: field(palette.focus, EyeConStroke.focus),
        errorBorder: field(scheme.error, EyeConStroke.border),
        focusedErrorBorder: field(scheme.error, EyeConStroke.focus),
      ),
      listTileTheme: ListTileThemeData(
        minTileHeight: EyeConTargets.min,
        minVerticalPadding: EyeConSpace.xs,
        contentPadding: const EdgeInsets.symmetric(horizontal: EyeConSpace.s),
        titleTextStyle: text.bodyLarge,
        subtitleTextStyle: text.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
        iconColor: scheme.onSurface,
      ),
      switchTheme: SwitchThemeData(
        trackOutlineColor: WidgetStatePropertyAll(scheme.outline),
        trackOutlineWidth: const WidgetStatePropertyAll(EyeConStroke.border),
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.onPrimary
              : scheme.outline,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.surfaceContainerHighest,
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        side: BorderSide(color: scheme.outline, width: EyeConStroke.border),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.outline,
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: scheme.primary,
        inactiveTrackColor: scheme.outlineVariant,
        thumbColor: scheme.primary,
        trackHeight: 8,
        valueIndicatorTextStyle: text.bodyLarge,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainerHighest,
        linearMinHeight: 10,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        titleTextStyle: text.titleLarge,
        contentTextStyle: text.bodyLarge,
        shape: _shape(EyeConShapes.card, border),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: text.bodyLarge?.copyWith(
          color: scheme.onInverseSurface,
        ),
        shape: control,
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
      ),
      chipTheme: ChipThemeData(
        shape: const StadiumBorder(),
        side: border,
        labelStyle: text.bodySmall,
      ),
    );
  }
}

/// Page transitions that follow the system "remove animations" setting:
/// with it on, a new page appears at once; otherwise the platform's usual
/// transition runs.
class ReducedMotionTransitionsBuilder extends PageTransitionsBuilder {
  const ReducedMotionTransitionsBuilder();

  static const _fallback = ZoomPageTransitionsBuilder();
  static const _cupertino = CupertinoPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return child;

    final platform = Theme.of(context).platform;
    final builder =
        platform == TargetPlatform.iOS || platform == TargetPlatform.macOS
        ? _cupertino
        : _fallback;

    return builder.buildTransitions(
      route,
      context,
      animation,
      secondaryAnimation,
      child,
    );
  }
}
