import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app.dart';
import 'package:mobile_app/app/app_theme.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/application/onboarding/onboarding_controller.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';

import '../support/test_container.dart';

/// WCAG 2.x contrast ratio.
double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;

  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  test('hesaplayıcı bilinen değerlerle uyuşur', () {
    expect(
      contrast(const Color(0xFF000000), const Color(0xFFFFFFFF)),
      closeTo(21, 0.01),
    );
    expect(
      contrast(const Color(0xFFFFFFFF), const Color(0xFFFFFFFF)),
      closeTo(1, 0.01),
    );
  });

  // Both themes are high contrast: every text pair is at least 7:1 (WCAG
  // AAA), every outline and icon at least 3:1 (UI step 3).
  for (final brightness in Brightness.values) {
    group('${brightness.name} tema', () {
      final theme = AppThemes.build(brightness);
      final s = theme.colorScheme;
      final p = theme.extension<EyeConPalette>()!;

      final surfaces = {
        'surface': s.surface,
        'surfaceContainerLow': s.surfaceContainerLow,
        'surfaceContainerHigh': s.surfaceContainerHigh,
        'surfaceContainerHighest': s.surfaceContainerHighest,
      };

      test('metin >= 7:1 (her yüzeyde)', () {
        final textColors = {
          'onSurface': s.onSurface,
          'onSurfaceVariant': s.onSurfaceVariant,
          'primary': s.primary,
          'error': s.error,
          'focus': p.focus,
          'success': p.success,
          'warning': p.warning,
          'danger': p.danger,
        };

        for (final MapEntry(key: name, value: color) in textColors.entries) {
          for (final MapEntry(key: bg, value: background) in surfaces.entries) {
            // Highest is a fill for selected/disabled states only; status
            // colours are not placed on it.
            if (bg == 'surfaceContainerHighest' &&
                !{'onSurface', 'onSurfaceVariant'}.contains(name)) {
              continue;
            }

            expect(
              contrast(color, background),
              greaterThanOrEqualTo(7),
              reason: '$name on $bg',
            );
          }
        }
      });

      test('dolgu üstündeki metin >= 7:1', () {
        final pairs = <String, (Color, Color)>{
          'onPrimary/primary': (s.onPrimary, s.primary),
          'onPrimaryContainer/primaryContainer': (
            s.onPrimaryContainer,
            s.primaryContainer,
          ),
          'onSecondary/secondary': (s.onSecondary, s.secondary),
          'onSecondaryContainer/secondaryContainer': (
            s.onSecondaryContainer,
            s.secondaryContainer,
          ),
          'onTertiaryContainer/tertiaryContainer': (
            s.onTertiaryContainer,
            s.tertiaryContainer,
          ),
          'onError/error': (s.onError, s.error),
          'onErrorContainer/errorContainer': (
            s.onErrorContainer,
            s.errorContainer,
          ),
          'onInverseSurface/inverseSurface': (
            s.onInverseSurface,
            s.inverseSurface,
          ),
          'onAction/action': (p.onAction, p.action),
          'onSos/sos': (p.onSos, p.sos),
        };

        for (final MapEntry(key: name, value: (fg, bg)) in pairs.entries) {
          expect(contrast(fg, bg), greaterThanOrEqualTo(7), reason: name);
        }
      });

      test('kenarlık ve ikon >= 3:1', () {
        final pairs = <String, (Color, Color)>{
          'outline/surface': (s.outline, s.surface),
          'outline/surfaceContainerLow': (s.outline, s.surfaceContainerLow),
          'outlineVariant/surface': (s.outlineVariant, s.surface),
          'actionBorder/surface': (p.actionBorder, s.surface),
          'focus/surface': (p.focus, s.surface),
          // The SOS panel is found by its outline in the dark theme.
          'sosBorder/surface': (p.sosBorder, s.surface),
        };

        for (final MapEntry(key: name, value: (fg, bg)) in pairs.entries) {
          expect(contrast(fg, bg), greaterThanOrEqualTo(3), reason: name);
        }
      });

      test('yazı ailesi Atkinson Hyperlegible Next, en küçük 18 sp', () {
        final styles = [
          theme.textTheme.bodySmall,
          theme.textTheme.labelSmall,
          theme.textTheme.labelMedium,
          theme.textTheme.bodyLarge,
        ];

        for (final style in styles) {
          expect(style?.fontFamily, EyeConFonts.family);
          expect(style?.fontSize, greaterThanOrEqualTo(18));
        }
        expect(theme.textTheme.bodyLarge?.fontWeight, FontWeight.w600);
      });
    });
  }

  group('tema seçimi', () {
    test('açık (beyaz) varsayılan', () {
      expect(const UserSettings().appearance, AppAppearance.light);
      expect(
        AppThemes.resolve(AppAppearance.dark).theme.brightness,
        Brightness.dark,
      );
      expect(
        AppThemes.resolve(AppAppearance.light).theme.brightness,
        Brightness.light,
      );
    });

    test('kayıtlı değer okunamazsa açık, kayıtlı koyu korunur', () {
      expect(AppAppearance.parse(null), AppAppearance.light);
      expect(AppAppearance.parse('garbage'), AppAppearance.light);
      expect(AppAppearance.parse('light'), AppAppearance.light);
      expect(AppAppearance.parse('dark'), AppAppearance.dark);
    });
  });

  group('uygulamada', () {
    late InMemorySettingsRepository repository;

    setUp(() => repository = InMemorySettingsRepository());

    Future<ColorScheme> pump(
      WidgetTester tester, {
      required bool systemHighContrast,
      AppAppearance? appearance,
      Brightness platformBrightness = Brightness.light,
    }) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(highContrast: systemHighContrast);
      tester.platformDispatcher.platformBrightnessTestValue =
          platformBrightness;
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      if (appearance != null) {
        await repository.save(UserSettings(appearance: appearance));
      }

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...fakeTtsOverrides(),
            settingsRepositoryProvider.overrideWithValue(repository),
            // Kurulum kapısı bitmeden bekler; yalnızca tema denetlenir.
            onboardingDoneProvider.overrideWith(
              (ref) => Completer<bool>().future,
            ),
          ],
          child: const EyeConApp(),
        ),
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      // Tema geçişi animasyonludur.
      await tester.pump(const Duration(seconds: 1));

      return Theme.of(tester.element(find.byType(Scaffold))).colorScheme;
    }

    testWidgets('telefon koyu temadayken bile varsayılan açık', (tester) async {
      final scheme = await pump(
        tester,
        systemHighContrast: false,
        platformBrightness: Brightness.dark,
      );

      expect(scheme, AppThemes.light.colorScheme);
    });

    testWidgets('kullanıcı koyu seçtiyse koyu', (tester) async {
      final scheme = await pump(
        tester,
        systemHighContrast: false,
        appearance: AppAppearance.dark,
      );

      expect(scheme, AppThemes.dark.colorScheme);
    });

    testWidgets('kullanıcı açık seçtiyse açık', (tester) async {
      final scheme = await pump(
        tester,
        systemHighContrast: false,
        appearance: AppAppearance.light,
        platformBrightness: Brightness.dark,
      );

      expect(scheme, AppThemes.light.colorScheme);
    });

    testWidgets('sistem yüksek karşıtlık bayrağı seçimi değiştirmez', (
      tester,
    ) async {
      final scheme = await pump(
        tester,
        systemHighContrast: true,
        appearance: AppAppearance.light,
      );

      expect(scheme, AppThemes.light.colorScheme);
    });
  });
}
