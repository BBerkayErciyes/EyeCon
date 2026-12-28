import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/app_theme.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/product_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/haptic_command.dart';
import 'package:mobile_app/domain/entities/model_profile.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/domain/services/help_text.dart';
import 'package:mobile_app/presentation/pages/allergen_profile_page.dart';
import 'package:mobile_app/presentation/pages/settings/appearance_page.dart';
import 'package:mobile_app/presentation/pages/settings/contact_page.dart';
import 'package:mobile_app/presentation/pages/settings/glasses_page.dart';
import 'package:mobile_app/presentation/pages/settings/help_page.dart';
import 'package:mobile_app/presentation/pages/settings/product_page.dart';
import 'package:mobile_app/presentation/pages/settings/sound_page.dart';
import 'package:mobile_app/presentation/widgets/settings_parts.dart';
import 'package:mobile_app/domain/localization/app_language.dart';
import 'package:mobile_app/presentation/pages/settings_page.dart';

import '../fakes/fakes.dart';

const _pages = <String, Widget>{
  'Ayarlar': SettingsPage(),
  'Ses ve titreşim': SoundPage(),
  'Konuşma sesi': VoicePage(),
  'Dil ve görünüm': AppearancePage(),
  'Gözlük': GlassesPage(),
  'Acil kişi': ContactPage(),
  'Ürün bilgisi ve alerjenler': ProductPage(),
  'Alerjenlerim': AllergenProfilePage(),
  'Yardım': HelpPage(),
};

/// E5 Ayarlar: the menu and its pages.
void main() {
  late FakeTts tts;
  late InMemorySettingsRepository settings;
  late List<HapticCommand> tried;
  late List<String> announced;
  late bool canVibrate;

  setUp(() {
    tts = FakeTts()..availableVoices = ['tr-a', 'tr-b'];
    settings = InMemorySettingsRepository();
    tried = [];
    announced = [];
    canVibrate = true;
  });

  Future<void> pump(
    WidgetTester tester,
    Widget page, {
    bool pushed = true,
    AppEnvironment env = AppEnvironment.device,
    DeviceConnectionState link = DeviceConnectionState.connected,
    bool screenReader = false,
    ThemeData? theme,
    Size size = const Size(411, 4000),
    double scale = 1,
  }) async {
    final key = GlobalKey<NavigatorState>();

    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(accessibleNavigation: screenReader);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      (message) async {
        final map = message as Map<Object?, Object?>;

        if (map['type'] == 'announce') {
          announced.add('${(map['data'] as Map<Object?, Object?>)['message']}');
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(
            SystemChannels.accessibility,
            null,
          ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(env),
          debugOrProfileBuildProvider.overrideWithValue(false),
          productLookupConfiguredProvider.overrideWithValue(true),
          settingsRepositoryProvider.overrideWithValue(settings),
          ttsProvider.overrideWithValue(tts),
          modePortProvider.overrideWithValue(FakeModePort()),
          hapticProvider.overrideWithValue(FakeHaptic()),
          deviceConnectionProvider.overrideWithValue(
            FakeConnection()..state = link,
          ),
          tryHapticProvider.overrideWithValue((command) async {
            tried.add(command);
            return canVibrate;
          }),
          emergencyCallPortProvider.overrideWithValue(FakeEmergencyCall()),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: MaterialApp(
          navigatorKey: key,
          theme: theme ?? AppThemes.dark,
          home: pushed ? const Scaffold(body: Text('ana')) : page,
        ),
      ),
    );

    if (pushed) {
      unawaited(
        key.currentState!.push(MaterialPageRoute<void>(builder: (_) => page)),
      );
    }
    await tester.pumpAndSettle();
  }

  List<String> order(WidgetTester tester) => [
    for (final node in tester.semantics.simulatedAccessibilityTraversal())
      if (node.getSemanticsData().label case final label when label.isNotEmpty)
        label.replaceAll('\n', '. '),
  ];

  testWidgets('menu: reading order without a contact', (tester) async {
    final handle = tester.ensureSemantics();

    await pump(tester, const SettingsPage());

    expect(order(tester), [
      'Geri',
      'Ayarlar',
      'Uyarı. Acil kişi kayıtlı değil. SOS arama yapamaz.. Ekle',
      'Gözlük. Kayıtlı değil, Tasarruf modu',
      'Acil kişi. Kayıtlı değil',
      'Ses ve titreşim. Hız 1,3 kat, titreşim açık',
      'Dil ve görünüm. Açık, Türkçe',
      'Ürün bilgisi ve alerjenler. Sorgu kapalı',
      'Yardım',
    ]);

    handle.dispose();
  });

  testWidgets('menu: rows show the stored values; no warning with a contact', (
    tester,
  ) async {
    await settings.save(
      UserSettings(
        speechEnabled: false,
        vibrationEnabled: false,
        emergencyName: 'Ayşe',
        emergencyNumber: '+905551112233',
        emergencyVerifiedAt: DateTime(2026),
        productLookupEnabled: true,
      ),
    );
    await pump(tester, const SettingsPage());

    expect(find.text('Ses kapalı, titreşim kapalı'), findsOneWidget);
    expect(find.text('Ayşe'), findsOneWidget);
    expect(find.text('Sorgu açık'), findsOneWidget);
    expect(find.text('Ekle'), findsNothing);
  });

  for (final MapEntry(key: title, value: page) in _pages.entries) {
    if (page is SettingsPage ||
        page is VoicePage ||
        page is AllergenProfilePage) {
      continue;
    }

    testWidgets('menu: "$title" opens its page, Geri comes back', (
      tester,
    ) async {
      await pump(tester, const SettingsPage());
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(find.byType(page.runtimeType), findsOneWidget);

      await tester.tap(find.text('Geri'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);
    });
  }

  group('English', () {
    setUp(() => L10n.current = AppLanguage.en);
    tearDown(() => L10n.current = AppLanguage.tr);

    // "Türkçe" is the language's own name in the language list.
    final turkish = RegExp('[çğışöüÇĞİŞÖÜ]');
    const plainTurkish = {'yumurta', 'soya', 'susam', 'hardal', 'kereviz'};

    for (final MapEntry(key: title, value: page) in _pages.entries) {
      testWidgets('"$title" shows no Turkish', (tester) async {
        await settings.save(const UserSettings(language: AppLanguage.en));
        await pump(tester, page);

        final texts = [
          for (final text in tester.widgetList<Text>(find.byType(Text)))
            ?text.data?.replaceAll('Türkçe', ''),
        ];

        expect(texts, isNotEmpty);
        expect(texts.where(turkish.hasMatch), isEmpty);
        expect(texts.where(plainTurkish.contains), isEmpty);
      });
    }
  });

  testWidgets('phone tab: no back button', (tester) async {
    await pump(tester, const SettingsPage(), pushed: false);

    expect(find.text('Geri'), findsNothing);
  });

  group('sound', () {
    testWidgets('switches are stored', (tester) async {
      await pump(tester, const SoundPage());

      await tester.tap(find.widgetWithText(SwitchListTile, 'Sesli duyurular'));
      await tester.tap(find.widgetWithText(SwitchListTile, 'Titreşim'));
      await tester.pumpAndSettle();

      final stored = await settings.load();

      expect(stored.speechEnabled, isFalse);
      expect(stored.vibrationEnabled, isFalse);
    });

    testWidgets('the sample is heard even with announcements off', (
      tester,
    ) async {
      await settings.save(const UserSettings(speechEnabled: false));
      await pump(tester, const SoundPage());
      await tester.tap(find.text('Örnek dinle'));
      await tester.pump();

      expect(tts.spoken, hasLength(1));
    });

    testWidgets('vibration tests; a failure is said once', (tester) async {
      await pump(tester, const SoundPage());
      await tester.tap(find.text('Uyarı titreşimini dene: engel yaklaşıyor'));
      await tester.tap(find.text('Tehlike titreşimini dene: engel çok yakın'));
      await tester.pump();

      expect(tried.map((c) => c.pattern), [
        HapticPattern.doublePulse,
        HapticPattern.rapid,
      ]);
      expect(tts.spoken, isEmpty);

      canVibrate = false;
      await tester.tap(find.text('Uyarı titreşimini dene: engel yaklaşıyor'));
      await tester.pump();
      expect(tts.spoken, ['Titreşim çalınamadı.']);
    });

    testWidgets('voice: picked, stored, given to the engine, sample read', (
      tester,
    ) async {
      await pump(tester, const SoundPage());
      await tester.tap(find.text('Konuşma sesi'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ses 2'));
      await tester.pumpAndSettle();

      expect((await settings.load()).ttsVoice, 'tr-b');
      expect(tts.configuredVoice, 'tr-b');
      expect(tts.spoken, hasLength(1));

      await tester.tap(find.text('Telefonun sesi'));
      await tester.pumpAndSettle();
      expect((await settings.load()).ttsVoice, isNull);
      expect(tts.configuredVoice, isNull);
    });

    testWidgets('one voice only: nothing to choose', (tester) async {
      tts.availableVoices = ['tr-a'];
      await pump(tester, const SoundPage());

      expect(find.text('Konuşma sesi'), findsNothing);
    });
  });

  group('glasses', () {
    testWidgets('the password can be shown', (tester) async {
      await pump(tester, const GlassesPage());

      bool hidden() => tester
          .widget<SettingsField>(
            find.widgetWithText(SettingsField, 'Gözlük Wi-Fi parolası'),
          )
          .field
          .obscureText;

      expect(hidden(), isTrue);
      await tester.tap(find.text('Parolayı göster'));
      await tester.pump();
      expect(hidden(), isFalse);
    });

    testWidgets('recognition speed is stored', (tester) async {
      await pump(tester, const GlassesPage());
      await tester.tap(find.text('Hızlı'));
      await tester.pumpAndSettle();

      var stored = await settings.load();

      expect(stored.modelProfileAuto, isFalse);
      expect(stored.modelProfile, ModelProfile.fast);

      await tester.tap(find.text('Otomatik'));
      await tester.pumpAndSettle();
      stored = await settings.load();
      expect(stored.modelProfileAuto, isTrue);
    });

    testWidgets('recognition speed clears the developer model variant', (
      tester,
    ) async {
      for (final label in ['Hızlı', 'Otomatik']) {
        await settings.save(
          UserSettings(
            modelProfileAuto: label != 'Otomatik',
            modelVariant: 'yolo26s_int8.tflite',
          ),
        );
        await tester.pumpWidget(const SizedBox());
        await pump(tester, const GlassesPage());
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();

        expect((await settings.load()).modelVariant, isNull, reason: label);
      }
    });

    testWidgets('field error: spoken by the app only without a screen reader', (
      tester,
    ) async {
      await pump(tester, const GlassesPage());
      await tester.tap(find.text('Gözlüğü kaydet'));
      await tester.pumpAndSettle();
      expect(tts.spoken, ['Gözlüğün ağ adını girin.']);

      await tester.pumpWidget(const SizedBox());
      tts.spoken.clear();
      await pump(tester, const GlassesPage(), screenReader: true);
      await tester.tap(find.text('Gözlüğü kaydet'));
      await tester.pumpAndSettle();
      expect(tts.spoken, isEmpty);
      expect(announced, isEmpty, reason: 'the field error is a live region');
    });
  });

  testWidgets('contact saved: announced once, by the screen reader', (
    tester,
  ) async {
    await pump(tester, const ContactPage(), screenReader: true);
    await tester.enterText(
      find.widgetWithText(SettingsField, 'Telefon numarası'),
      '+905551112233',
    );
    await tester.tap(find.text('Kaydet ve onayla'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Evet, kaydet'));
    await tester.pumpAndSettle();

    expect(announced, ['Kişi kaydedildi.']);
    expect(tts.spoken, isEmpty);
  });

  group('help', () {
    testWidgets('introduction: plays with announcements off, can be stopped', (
      tester,
    ) async {
      await settings.save(const UserSettings(speechEnabled: false));
      await pump(tester, const HelpPage());
      await tester.tap(find.text('Sesli tanıtımı dinle'));
      await tester.pump();
      expect(tts.spoken, [audioIntroText]);

      await tester.tap(find.text('Tanıtımı durdur'));
      await tester.pumpAndSettle();
      expect(tts.stopCount, 1);
      expect(find.text('Sesli tanıtımı dinle'), findsOneWidget);
    });

    testWidgets('leaving the page stops the introduction', (tester) async {
      await pump(tester, const HelpPage());
      await tester.tap(find.text('Sesli tanıtımı dinle'));
      await tester.pump();
      await tester.tap(find.text('Geri'));
      await tester.pumpAndSettle();

      expect(tts.stopCount, 1);
    });

    testWidgets('left and right need the glasses', (tester) async {
      await pump(tester, const HelpPage());
      await tester.tap(find.text('Sol titreşimi dene'));
      await tester.pump();
      expect(tried.single.side, HapticSide.left);

      await tester.pumpWidget(const SizedBox());
      tried.clear();
      await pump(
        tester,
        const HelpPage(),
        link: DeviceConnectionState.listening,
      );
      await tester.tap(find.text('Sol titreşimi dene'));
      await tester.pump();
      expect(tried, isEmpty);
      expect(tts.spoken, ['Gözlük bağlı değil.']);

      await tester.pumpWidget(const SizedBox());
      await pump(tester, const HelpPage(), env: AppEnvironment.mock);
      expect(find.text('Sol titreşimi dene'), findsNothing);
    });

    testWidgets('setup restarts only after a yes', (tester) async {
      await settings.save(const UserSettings(onboardingDone: true));
      await pump(tester, const HelpPage());

      await tester.tap(find.text('Kurulumu yeniden başlat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();
      expect((await settings.load()).onboardingDone, isTrue);

      await tester.tap(find.text('Kurulumu yeniden başlat'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Başlat'));
      await tester.pumpAndSettle();
      expect((await settings.load()).onboardingDone, isFalse);
      expect(find.text('ana'), findsOneWidget);
    });
  });

  for (final (name, theme) in [
    ('dark', AppThemes.dark),
    ('light', AppThemes.light),
  ]) {
    for (final MapEntry(key: title, value: page) in _pages.entries) {
      testWidgets('$name, $title: accessibility guidelines', (tester) async {
        final handle = tester.ensureSemantics();

        await pump(tester, page, theme: theme);

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));

        handle.dispose();
      });

      for (final scale in [2.0, 3.0]) {
        testWidgets('$name, $title x$scale on 320x568: no overflow', (
          tester,
        ) async {
          await pump(
            tester,
            page,
            theme: theme,
            size: const Size(320, 568),
            scale: scale,
          );

          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
