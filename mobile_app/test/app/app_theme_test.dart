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
  group('yüksek karşıtlık renkleri (WCAG AA)', () {
    for (final brightness in Brightness.values) {
      final s = AppThemes.highContrastScheme(brightness);

      // Metin: 4.5:1.
      final textPairs = <String, (Color, Color)>{
        'onSurface/surface': (s.onSurface, s.surface),
        'onSurfaceVariant/surface': (s.onSurfaceVariant, s.surface),
        'onSurface/surfaceContainerHighest': (
          s.onSurface,
          s.surfaceContainerHighest,
        ),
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
        'onTertiary/tertiary': (s.onTertiary, s.tertiary),
        'onTertiaryContainer/tertiaryContainer': (
          s.onTertiaryContainer,
          s.tertiaryContainer,
        ),
        'onError/error': (s.onError, s.error),
        'onErrorContainer/errorContainer': (
          s.onErrorContainer,
          s.errorContainer,
        ),
        // Renkli metin (bağlantı, hata) zemin üzerinde.
        'primary/surface': (s.primary, s.surface),
        'error/surface': (s.error, s.surface),
      };

      // Bileşen sınırları ve göstergeler: 3:1.
      final componentPairs = <String, (Color, Color)>{
        'outline/surface': (s.outline, s.surface),
        'outlineVariant/surface': (s.outlineVariant, s.surface),
        'primary/surface (düğme, anahtar)': (s.primary, s.surface),
        'secondary/surface': (s.secondary, s.surface),
        'outline/surfaceContainerHighest': (
          s.outline,
          s.surfaceContainerHighest,
        ),
      };

      test('${brightness.name}: metin çiftleri >= 4.5:1', () {
        textPairs.forEach((name, pair) {
          expect(
            contrast(pair.$1, pair.$2),
            greaterThanOrEqualTo(4.5),
            reason: '$name ${contrast(pair.$1, pair.$2).toStringAsFixed(2)}',
          );
        });
      });

      test('${brightness.name}: bileşen çiftleri >= 3:1', () {
        componentPairs.forEach((name, pair) {
          expect(
            contrast(pair.$1, pair.$2),
            greaterThanOrEqualTo(3.0),
            reason: '$name ${contrast(pair.$1, pair.$2).toStringAsFixed(2)}',
          );
        });
      });
    }

    test('hesaplayıcı bilinen değerlerle uyuşur', () {
      expect(contrast(Colors.black, Colors.white), closeTo(21, 0.01));
      expect(contrast(Colors.white, Colors.white), closeTo(1, 0.001));
    });
  });

  group('normal tema "Care" renkleri (WCAG AA)', () {
    for (final brightness in Brightness.values) {
      test('${brightness.name}: metin >= 4.5:1, bileşen >= 3:1', () {
        final s = AppThemes.careScheme(brightness);
        final textPairs = <String, (Color, Color)>{
          'onSurface/surface': (s.onSurface, s.surface),
          'onSurface/surfaceContainerLow': (s.onSurface, s.surfaceContainerLow),
          'onSurface/surfaceContainerHighest': (
            s.onSurface,
            s.surfaceContainerHighest,
          ),
          'onSurfaceVariant/surfaceContainer': (
            s.onSurfaceVariant,
            s.surfaceContainer,
          ),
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
          'onTertiary/tertiary': (s.onTertiary, s.tertiary),
          'onTertiaryContainer/tertiaryContainer': (
            s.onTertiaryContainer,
            s.tertiaryContainer,
          ),
          'onError/error': (s.onError, s.error),
          'onErrorContainer/errorContainer': (
            s.onErrorContainer,
            s.errorContainer,
          ),
          'primary/surface': (s.primary, s.surface),
          'error/surface': (s.error, s.surface),
          'error/surfaceContainerLow': (s.error, s.surfaceContainerLow),
        };

        textPairs.forEach((name, pair) {
          expect(
            contrast(pair.$1, pair.$2),
            greaterThanOrEqualTo(4.5),
            reason: '$name ${contrast(pair.$1, pair.$2).toStringAsFixed(2)}',
          );
        });

        for (final background in [s.surface, s.surfaceContainerLow]) {
          expect(contrast(s.outline, background), greaterThanOrEqualTo(3.0));
        }
      });
    }
  });

  test('marka renkleri: sarı üstünde metin ve SOS kırmızısı >= 4.5:1', () {
    expect(
      contrast(EyeConColors.onSunshine, EyeConColors.sunshine),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      contrast(EyeConColors.onSos, EyeConColors.sos),
      greaterThanOrEqualTo(4.5),
    );
    expect(EyeConColors.sos, const Color(0xFFFF0000));
  });

  group('tema seçimi', () {
    test('varsayılan (null): normal tema, sistem bayrağı yüksek karşıtlık', () {
      final t = AppThemes.resolve(null);

      expect(
        t.light.colorScheme,
        AppThemes.normalTheme(Brightness.light).colorScheme,
      );
      expect(
        t.highContrastLight.colorScheme,
        AppThemes.highContrastScheme(Brightness.light),
      );
    });

    test('kullanıcı açtıysa her durumda yüksek karşıtlık', () {
      final t = AppThemes.resolve(true);

      expect(
        t.light.colorScheme,
        AppThemes.highContrastScheme(Brightness.light),
      );
      expect(t.dark.colorScheme, AppThemes.highContrastScheme(Brightness.dark));
    });

    test('kullanıcı kapattıysa sistem bayrağı açık olsa da normal', () {
      final t = AppThemes.resolve(false);
      final normal = AppThemes.normalTheme(Brightness.light).colorScheme;

      expect(t.light.colorScheme, normal);
      expect(t.highContrastLight.colorScheme, normal);
    });
  });

  group('uygulamada', () {
    late InMemorySettingsRepository repository;

    setUp(() => repository = InMemorySettingsRepository());

    Future<ColorScheme> pump(
      WidgetTester tester, {
      required bool systemHighContrast,
      bool? userChoice,
    }) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(highContrast: systemHighContrast);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );

      await repository.save(UserSettings(highContrast: userChoice));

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

    testWidgets('varsayılan kapalı', (tester) async {
      final scheme = await pump(tester, systemHighContrast: false);

      expect(scheme.outline, isNot(const Color(0xFF000000)));
    });

    testWidgets('sistem bayrağı açıksa varsayılan açık', (tester) async {
      final scheme = await pump(tester, systemHighContrast: true);

      expect(scheme, AppThemes.highContrastScheme(scheme.brightness));
    });

    testWidgets('kullanıcı kapattıysa sistem bayrağını ezer', (tester) async {
      final scheme = await pump(
        tester,
        systemHighContrast: true,
        userChoice: false,
      );

      expect(scheme, isNot(AppThemes.highContrastScheme(scheme.brightness)));
    });

    testWidgets('kullanıcı açtıysa sistem kapalı olsa da açık', (tester) async {
      final scheme = await pump(
        tester,
        systemHighContrast: false,
        userChoice: true,
      );

      expect(scheme, AppThemes.highContrastScheme(scheme.brightness));
    });
  });
}
