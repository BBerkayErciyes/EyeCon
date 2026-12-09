import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/app_theme.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/sos/sos_controller.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/localization/app_language.dart';
import 'package:mobile_app/presentation/pages/allergen_profile_page.dart';
import 'package:mobile_app/presentation/pages/app_shell.dart';
import 'package:mobile_app/presentation/pages/onboarding_page.dart';
import 'package:mobile_app/presentation/pages/sos_page.dart';

import '../fakes/fakes.dart';

/// Overflow checks with the REAL font (Atkinson Hyperlegible Next), so text widths
/// are the ones a phone shows. Kept apart from the guideline checks: the
/// contrast guideline samples pixels, and anti-aliased glyph edges make it read
/// far lower than the actual colours.
void main() {
  setUpAll(() async {
    final loader = FontLoader(EyeConFonts.family);

    for (final weight in ['Regular', 'SemiBold', 'Bold', 'ExtraBold']) {
      final bytes = File(
        'assets/fonts/AtkinsonHyperlegibleNext-$weight.ttf',
      ).readAsBytesSync();

      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loader.load();
  });

  tearDown(() => L10n.current = AppLanguage.tr);

  const tabs = ['home', 'objects', 'text', 'sos', 'settings'];

  Future<void> pump(
    WidgetTester tester, {
    required Widget page,
    required AppLanguage language,
    required ThemeData theme,
    Size size = const Size(411, 891),
    double scale = 1.0,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    L10n.current = language;
    final settings = InMemorySettingsRepository();
    await settings.save(UserSettings(language: language));

    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
          ttsProvider.overrideWithValue(FakeTts()),
          hapticProvider.overrideWithValue(FakeHaptic()),
          frameSourceProvider.overrideWithValue(FakeFrameSource()),
          distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
          objectDetectorProvider.overrideWithValue(FakeDetector()),
          deviceConnectionProvider.overrideWithValue(FakeConnection()),
          signalSourceProvider.overrideWithValue(FakeSignalSource()),
          textReaderProvider.overrideWithValue(FakeTextReader()),
          barcodeReaderProvider.overrideWithValue(FakeBarcodeReader()),
          metricsLogProvider.overrideWithValue((_) {}),
          settingsRepositoryProvider.overrideWithValue(settings),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          emergencyCallPortProvider.overrideWithValue(FakeEmergencyCall()),
          sosStatusProvider.overrideWith(
            (ref) => Stream.value(
              const SosStatus(
                phase: SosPhase.calling,
                episode: 1,
                contactName: 'Sam',
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: theme,
          locale: Locale(language.name),
          home: page,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Widget pageFor(String name) => switch (name) {
    'onboarding' => OnboardingPage(onFinished: () {}),
    'allergens' => const AllergenProfilePage(),
    'sos active' => const SosPage(),
    _ => const AppShell(),
  };

  Future<void> openTab(WidgetTester tester, String name) async {
    final index = tabs.indexOf(name);

    if (index <= 0) return;

    await tester.tap(
      find.descendant(
        of: find.byType(ShellBar),
        matching: find.text(ShellBar.items[index].label),
      ),
    );
    await tester.pumpAndSettle();
  }

  const screens = [...tabs, 'onboarding', 'allergens', 'sos active'];

  for (final screen in screens) {
    for (final language in AppLanguage.values) {
      for (final (width, scale) in [(320.0, 2.0), (360.0, 1.0), (320.0, 3.0)]) {
        testWidgets('$screen / ${language.name}: no overflow, $width x$scale', (
          tester,
        ) async {
          await pump(
            tester,
            page: pageFor(screen),
            language: language,
            theme: AppThemes.light,
            size: Size(width, 640),
            scale: scale,
          );
          await openTab(tester, screen);

          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
