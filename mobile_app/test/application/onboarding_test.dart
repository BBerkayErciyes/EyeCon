import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/navigation/navigation_coordinator.dart';
import 'package:mobile_app/app/providers/background_providers.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/onboarding/onboarding_controller.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/data/phone/android_background_adapter.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/localization/app_language.dart';
import 'package:mobile_app/domain/ports/background_ports.dart';
import 'package:mobile_app/domain/services/help_text.dart';
import 'package:mobile_app/presentation/pages/app_shell.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';
import 'package:mobile_app/presentation/pages/onboarding_page.dart';
import 'package:mobile_app/presentation/pages/settings_page.dart';
import 'package:mobile_app/presentation/widgets/settings_parts.dart';

import '../fakes/fakes.dart';

class _InstantTts extends FakeTts {
  @override
  Future<void> speak(String text) {
    spoken.add(text);

    return Future<void>.value();
  }
}

void main() {
  late InMemorySettingsRepository settings;
  late InMemorySecretStore secrets;
  late InMemoryDeviceRepository devices;
  late FakeCameraPermission camera;
  late FakeBatteryOptimization battery;
  late FakeBackground background;
  late _InstantTts tts;
  late FakeEmergencyCall call;

  List<Override> overrides() => [
    settingsRepositoryProvider.overrideWithValue(settings),
    secretStoreProvider.overrideWithValue(secrets),
    deviceRepositoryProvider.overrideWithValue(devices),
    cameraPermissionProvider.overrideWithValue(camera),
    batteryOptimizationProvider.overrideWithValue(battery),
    notificationPermissionProvider.overrideWithValue(background),
    emergencyCallPortProvider.overrideWithValue(call),
    ttsProvider.overrideWithValue(tts),
    metricsLogProvider.overrideWithValue((_) {}),
  ];

  setUp(() {
    settings = InMemorySettingsRepository();
    secrets = InMemorySecretStore();
    devices = InMemoryDeviceRepository();
    camera = FakeCameraPermission();
    battery = FakeBatteryOptimization();
    background = FakeBackground();
    tts = _InstantTts();
    call = FakeEmergencyCall();
  });

  group('OnboardingController', () {
    late ProviderContainer container;

    OnboardingController controller() =>
        container.read(onboardingControllerProvider.notifier);

    OnboardingState state() => container.read(onboardingControllerProvider);

    void goTo(OnboardingStep step) {
      while (state().step != step) {
        controller().next();
      }
    }

    setUp(() => container = ProviderContainer(overrides: overrides()));
    tearDown(() => container.dispose());

    test('begin hoş geldiniz açıklamasını sesli okur', () async {
      controller().begin();
      await pumpEventQueue();

      expect(tts.spoken.single, startsWith('Adım 1. Hoş geldiniz.'));
      expect(state().step, OnboardingStep.language);
    });

    test('next adımları sırayla ilerletir ve her açıklamayı okur', () async {
      final spoken = <OnboardingStep>[];

      for (final step in OnboardingStep.values.skip(1)) {
        controller().next();
        await pumpEventQueue();

        expect(state().step, step);
        expect(tts.spoken.last, contains(step.explanation));
        spoken.add(step);
      }

      expect(spoken, hasLength(6));

      controller().next();

      expect(state().step, OnboardingStep.finish, reason: 'son adımda kalır');
    });

    test(
      'izinler: kamera ve bildirim istenir, sonuç söylenir, pil adımına geçilir',
      () async {
        goTo(OnboardingStep.permissions);
        await controller().grantPermissions();
        await pumpEventQueue();

        expect(camera.requests, 1);
        expect(background.requestCount, 1);
        expect(state().step, OnboardingStep.battery);
        expect(tts.spoken.last, startsWith('İzinler tamam.'));
        expect(tts.spoken.last, contains('Adım 4. Pil ayarı.'));
      },
    );

    test('kamera reddedilirse açıkça söylenir ama kurulum sürer', () async {
      camera.granted = false;
      goTo(OnboardingStep.permissions);

      await controller().grantPermissions();
      await pumpEventQueue();

      expect(tts.spoken.last, contains('Kamera izni verilmedi'));
      expect(state().step, OnboardingStep.battery);
    });

    test(
      'kamera kalıcı reddedildi: "tekrar dene" yok, Ayarları aç sunulur',
      () async {
        final settingsPort = FakePermissionSettings()
          ..permanent.add(AppPermission.camera);

        container.dispose();
        container = ProviderContainer(
          overrides: [
            ...overrides(),
            permissionSettingsProvider.overrideWithValue(settingsPort),
          ],
        );
        camera.granted = false;
        goTo(OnboardingStep.permissions);

        await controller().grantPermissions();
        await pumpEventQueue();

        expect(state().offerSettings, isTrue);
        expect(state().message, contains('Kamera izni verilmedi'));
        expect(state().message, contains('Ayarları aç'));
        expect(state().message, isNot(contains('tekrar')));
        expect(state().step, OnboardingStep.battery);

        await controller().openAppSettings();

        expect(settingsPort.openCount, 1);

        // The next step clears the action again.
        await controller().requestBatteryExemption();

        expect(state().offerSettings, isFalse);
      },
    );

    test('kamera normal reddedildi: Ayarları aç sunulmaz', () async {
      camera.granted = false;
      goTo(OnboardingStep.permissions);

      await controller().grantPermissions();

      expect(state().offerSettings, isFalse);
    });

    test('bildirim izni zaten varsa yeniden istenmez', () async {
      background.notification = NotificationPermission.granted;
      goTo(OnboardingStep.permissions);

      await controller().grantPermissions();

      expect(background.requestCount, 0);
    });

    test(
      'pil: kısıtlıysa istek açılır, kaldırılınca "Pil ayarı tamam."',
      () async {
        goTo(OnboardingStep.battery);

        await controller().requestBatteryExemption();
        await pumpEventQueue();

        expect(battery.requests, 1);
        expect(state().step, OnboardingStep.glasses);
        expect(tts.spoken.last, startsWith('Pil ayarı tamam.'));
      },
    );

    test('pil: kullanıcı reddederse uyarılır', () async {
      battery.afterRequest = BatteryOptimization.restricted;
      goTo(OnboardingStep.battery);

      await controller().requestBatteryExemption();
      await pumpEventQueue();

      expect(tts.spoken.last, contains('Pil kısıtlaması kaldırılmadı'));
    });

    test('pil: zaten muaf ise pencere açılmaz', () async {
      battery.current = BatteryOptimization.exempt;
      goTo(OnboardingStep.battery);

      await controller().requestBatteryExemption();

      expect(battery.requests, 0);
      expect(state().message, 'Pil ayarı tamam.');
    });

    test('telefon izni istenir; reddedilirse SOS uyarısı verilir', () async {
      call.permissionGranted = false;
      goTo(OnboardingStep.permissions);

      await controller().grantPermissions();

      expect(call.prepareCount, 1);
      expect(state().problem, isTrue);
      expect(state().message, contains('SOS arama yapamaz'));
    });

    test('gözlük modunda telefonun kamerası istenmez', () async {
      container.dispose();
      container = ProviderContainer(
        overrides: [
          ...overrides(),
          appEnvironmentProvider.overrideWithValue(AppEnvironment.device),
        ],
      );
      goTo(OnboardingStep.permissions);

      await controller().grantPermissions();

      expect(camera.requests, 0);
      expect(state().problem, isFalse);
    });

    test('geri bir önceki adıma döner, ilk adımda kalır', () {
      goTo(OnboardingStep.appearance);

      controller().back();
      expect(state().step, OnboardingStep.language);

      controller().back();
      expect(state().step, OnboardingStep.language);
    });

    test('ekran okuyucu açıkken uygulama konuşmaz', () async {
      controller().screenReader = true;
      controller()
        ..begin()
        ..next();
      await pumpEventQueue();

      expect(tts.spoken, isEmpty);
    });

    test('finish kurulumu kalıcı işaretler; bir kez', () async {
      expect(await container.read(onboardingDoneProvider.future), isFalse);

      await controller().finish();
      await controller().finish();

      expect((await settings.load()).onboardingDone, isTrue);
      expect(state().completed, isTrue);
    });
  });

  group('sayfa ve açılış kapısı', () {
    Future<void> pumpApp(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...overrides(),
            appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
            hapticProvider.overrideWithValue(FakeHaptic()),
            frameSourceProvider.overrideWithValue(FakeFrameSource()),
            distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
            objectDetectorProvider.overrideWithValue(FakeDetector()),
            deviceConnectionProvider.overrideWithValue(FakeConnection()),
            signalSourceProvider.overrideWithValue(FakeSignalSource()),
          ],
          child: const EyeConApp(),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('kurulum yapılmamışsa ilk ekran kurulumdur', (tester) async {
      await pumpApp(tester);

      expect(find.byType(OnboardingPage), findsOneWidget);
      expect(find.byType(HomePage), findsNothing);
      expect(find.text('Adım 1 / 7'), findsOneWidget);
      expect(tts.spoken.first, startsWith('Adım 1. Hoş geldiniz.'));
    });

    testWidgets(
      'kurulum yapılmışsa doğrudan ana ekran açılır (bir kez çalışır)',
      (tester) async {
        await settings.save(const UserSettings(onboardingDone: true));

        await pumpApp(tester);

        expect(find.byType(HomePage), findsOneWidget);
        expect(find.byType(OnboardingPage), findsNothing);
      },
    );

    Future<void> tap(WidgetTester tester, String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    Future<void> openStep(WidgetTester tester, int step) async {
      await pumpApp(tester);

      for (var i = 1; i < step; i++) {
        await tap(tester, i < 3 ? 'Devam' : 'Atla');
        if (i == 6) await tap(tester, 'Yine de atla');
      }
      expect(find.text('Adım $step / 7'), findsOneWidget);
    }

    Finder field(String label) => find.widgetWithText(SettingsField, label);

    testWidgets('tüm adımlar -> ana ekran ve kalıcı', (tester) async {
      await pumpApp(tester);

      await tap(tester, 'Devam');
      expect(find.text('Adım 2 / 7'), findsOneWidget);

      await tap(tester, 'Açık');
      expect((await settings.load()).appearance, AppAppearance.light);

      await tap(tester, 'Devam');
      expect(find.text('Adım 3 / 7'), findsOneWidget);

      await tap(tester, 'Devam');
      expect(find.text('Adım 4 / 7'), findsOneWidget);
      expect(find.text('İzinler tamam.'), findsOneWidget);
      expect(camera.requests, 1);

      await tap(tester, 'Devam');
      expect(find.text('Adım 5 / 7'), findsOneWidget);
      expect(battery.requests, 1);

      await tester.enterText(field('Gözlük ağ adı (SSID)'), 'EyeCon-1234');
      await tester.enterText(field('Gözlük Wi-Fi parolası'), 'gizli-parola');
      await tap(tester, 'Gözlüğü kaydet');
      expect(find.text('Adım 6 / 7'), findsOneWidget);
      expect((await devices.active())?.ssid, 'EyeCon-1234');
      expect(await secrets.read('device_psk:EyeCon-1234'), 'gizli-parola');

      await tester.enterText(field('Kişi adı'), 'Ayşe');
      await tester.enterText(field('Telefon numarası'), '05551112233');
      await tap(tester, 'Kaydet ve onayla');
      await tap(tester, 'Evet, kaydet');
      expect(find.text('Adım 7 / 7'), findsOneWidget);
      expect((await settings.load()).hasVerifiedContact, isTrue);

      await tap(tester, 'Başla');

      expect(find.byType(HomePage), findsOneWidget);
      expect((await settings.load()).onboardingDone, isTrue);
    });

    testWidgets('geçersiz gözlük bilgisi hata gösterir ve adımda kalır', (
      tester,
    ) async {
      await openStep(tester, 5);

      await tap(tester, 'Gözlüğü kaydet');

      expect(find.text('Adım 5 / 7'), findsOneWidget);
      expect(find.textContaining('ağ adını girin'), findsWidgets);
      expect(await devices.active(), isNull);
    });

    testWidgets('acil kişi atlanırken uyarılır; Vazgeç adımda tutar', (
      tester,
    ) async {
      await openStep(tester, 6);

      await tap(tester, 'Atla');
      expect(find.textContaining('SOS kimseyi arayamaz'), findsOneWidget);

      await tap(tester, 'Vazgeç');
      expect(find.text('Adım 6 / 7'), findsOneWidget);

      await tap(tester, 'Atla');
      await tap(tester, 'Yine de atla');
      expect(find.text('Adım 7 / 7'), findsOneWidget);
    });

    testWidgets('kayıtlı kişi varsa atlarken sorulmaz', (tester) async {
      await settings.save(
        UserSettings(
          emergencyName: 'Ayşe',
          emergencyNumber: '+905551112233',
          emergencyVerifiedAt: DateTime(2026),
        ),
      );
      await openStep(tester, 6);

      await tap(tester, 'Atla');

      expect(find.text('Adım 7 / 7'), findsOneWidget);
    });

    testWidgets('sistem geri tuşu bir önceki adıma döner', (tester) async {
      await openStep(tester, 3);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text('Adım 2 / 7'), findsOneWidget);
    });

    testWidgets('dil ilk adımda değişir', (tester) async {
      addTearDown(() => L10n.current = AppLanguage.tr);
      await pumpApp(tester);

      await tap(tester, 'English');

      expect(find.text('Step 1 of 7'), findsOneWidget);
      expect(tts.spoken.last, startsWith('Step 1. Welcome.'));
    });

    testWidgets('son adım: sesli tanıtım çalar', (tester) async {
      await openStep(tester, 7);

      await tap(tester, 'Sesli tanıtımı dinle');

      expect(tts.spoken.last, audioIntroText);
    });

    testWidgets('okuma sırası ve başlık: sonuç, adım, konu tek durak', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();

      await openStep(tester, 3);
      final focused = <Object?>[];
      tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(
            SystemChannels.accessibility,
            (message) async => focused.add(message),
          );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<Object?>(
              SystemChannels.accessibility,
              null,
            ),
      );
      await tap(tester, 'Devam');

      final stops = [
        for (final n in tester.semantics.simulatedAccessibilityTraversal())
          n.getSemanticsData().label,
      ];

      expect(stops, [
        'İzinler tamam. Adım 4 / 7. Pil ayarı.',
        OnboardingStep.battery.explanation,
        'Devam',
        'Atla',
        'Geri',
      ]);
      // The screen reader is moved to the title.
      expect(
        focused.whereType<Map<Object?, Object?>>().map((m) => m['type']),
        contains('focus'),
      );

      handle.dispose();
    });

    testWidgets('Ayarlar\'dan "Kurulumu yeniden başlat" kurulumu açar', (
      tester,
    ) async {
      await settings.save(const UserSettings(onboardingDone: true));
      await pumpApp(tester);

      // Prompt 55: Settings is a bottom-bar tab in phone/mock.
      await tester.tap(
        find.descendant(
          of: find.byType(ShellBar),
          matching: find.text('Ayarlar'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Yardım'));
      await tester.tap(find.text('Yardım'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Kurulumu yeniden başlat'));
      await tester.tap(find.text('Kurulumu yeniden başlat'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Başlat'));
      await tester.pumpAndSettle();

      expect(find.byType(OnboardingPage), findsOneWidget);
      expect(find.byType(SettingsPage), findsNothing);
      expect((await settings.load()).onboardingDone, isFalse);

      for (final label in [
        'Devam',
        'Devam',
        'Atla',
        'Atla',
        'Atla',
        'Atla',
        'Yine de atla',
        'Başla',
      ]) {
        await tap(tester, label);
      }

      // Home, not the Settings tab the user came from.
      expect(
        tester.widget<ShellBar>(find.byType(ShellBar)).selected,
        ShellTab.home,
      );
    });
  });

  group('AndroidBackgroundAdapter pil kanalı', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    const channel = MethodChannel('eyecon/background');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    void respond(Object? Function(String method) handler) {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => handler(call.method),
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }

    test('durum dizeleri eşlenir', () async {
      for (final entry in {
        'exempt': BatteryOptimization.exempt,
        'restricted': BatteryOptimization.restricted,
        'notRequired': BatteryOptimization.notRequired,
      }.entries) {
        respond((_) => entry.key);

        expect(
          await AndroidBackgroundAdapter().optimizationStatus(),
          entry.value,
        );
      }
    });

    test('istek kanala iletilir; kanal yoksa kısıtlı/false', () async {
      respond((method) => method == 'requestBatteryExemption' ? true : null);

      expect(await AndroidBackgroundAdapter().requestExemption(), isTrue);

      messenger.setMockMethodCallHandler(channel, null);

      expect(
        await AndroidBackgroundAdapter().optimizationStatus(),
        BatteryOptimization.restricted,
      );
      expect(await AndroidBackgroundAdapter().requestExemption(), isFalse);
    });

    test('Android dışı platform: pil kısıtı gerekmez', () async {
      expect(
        await const NoBackgroundSupport().optimizationStatus(),
        BatteryOptimization.notRequired,
      );
    });
  });
}
