import 'package:flutter/material.dart';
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

/// Screen-reader and low-vision checks of every user screen with the app's own
/// themes, in both languages. Guidelines cover what TalkBack and VoiceOver
/// need from the semantics tree; they do not replace a test on a device.
void main() {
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

  final themes = AppThemes.resolve(false);
  final byName = {'light': themes.light, 'dark': themes.dark};
  const screens = [...tabs, 'onboarding', 'allergens', 'sos active'];

  for (final screen in screens) {
    for (final MapEntry(key: themeName, value: theme) in byName.entries) {
      for (final language in AppLanguage.values) {
        testWidgets(
          '$screen / $themeName / ${language.name}: tap targets, labels, contrast',
          (tester) async {
            final handle = tester.ensureSemantics();

            await pump(
              tester,
              page: pageFor(screen),
              language: language,
              theme: theme,
            );
            await openTab(tester, screen);

            await expectLater(
              tester,
              meetsGuideline(androidTapTargetGuideline),
            );
            await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
            await expectLater(
              tester,
              meetsGuideline(labeledTapTargetGuideline),
            );
            await expectLater(tester, meetsGuideline(textContrastGuideline));

            handle.dispose();
          },
        );
      }
    }

    testWidgets('$screen: English shows and speaks no Turkish', (tester) async {
      final handle = tester.ensureSemantics();

      await pump(
        tester,
        page: pageFor(screen),
        language: AppLanguage.en,
        theme: themes.light,
        // Tall, so lazy lists build everything.
        size: const Size(411, 4000),
      );
      await openTab(tester, screen);

      // Turkish letters, and common UI words that have none.
      final turkish = RegExp(
        '[çğışöüÇĞİŞÖÜ]|'
        r'\b(Metin|Oku|oku|SONUCU|TEKRARLA|Ayarlar|Durdur|Atla|Devam|Sil|'
        r'Kurulum|Engel|yok|Nesne|Barkod|Kaydet|Kapat|Beklemede|Dil|ve)\b',
      );
      final allowed = RegExp(
        'Türkçe\\. Uygulama dilini Türkçe yap\\.|Türkçe|Dil / Language',
      );
      final texts = <String>[
        for (final w in tester.widgetList<RichText>(find.byType(RichText)))
          w.text.toPlainText(),
        for (final w in tester.widgetList<Semantics>(find.byType(Semantics)))
          ?w.properties.label,
      ];

      expect(
        texts.where((t) => turkish.hasMatch(t.replaceAll(allowed, ''))),
        isEmpty,
      );

      handle.dispose();
    });

    for (final language in AppLanguage.values) {
      testWidgets(
        '$screen / ${language.name}: no overflow at 320 wide, x2 text',
        (tester) async {
          await pump(
            tester,
            page: pageFor(screen),
            language: language,
            theme: themes.light,
            size: const Size(320, 568),
            scale: 2.0,
          );
          await openTab(tester, screen);

          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('onboarding: the first step switches the language', (
    tester,
  ) async {
    await pump(
      tester,
      page: OnboardingPage(onFinished: () {}),
      language: AppLanguage.tr,
      theme: themes.light,
    );

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();

    expect(L10n.current, AppLanguage.en);
  });
}
