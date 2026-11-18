import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/background_providers.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/onboarding/onboarding_controller.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/data/phone/android_background_adapter.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/background_ports.dart';
import 'package:mobile_app/presentation/pages/app_shell.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';
import 'package:mobile_app/presentation/pages/onboarding_page.dart';
import 'package:mobile_app/presentation/pages/settings_page.dart';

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

  List<Override> overrides() => [
    settingsRepositoryProvider.overrideWithValue(settings),
    secretStoreProvider.overrideWithValue(secrets),
    deviceRepositoryProvider.overrideWithValue(devices),
    cameraPermissionProvider.overrideWithValue(camera),
    batteryOptimizationProvider.overrideWithValue(battery),
    notificationPermissionProvider.overrideWithValue(background),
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
  });

  group('OnboardingController', () {
    late ProviderContainer container;

    OnboardingController controller() =>
        container.read(onboardingControllerProvider.notifier);

    OnboardingState state() => container.read(onboardingControllerProvider);

    setUp(() => container = ProviderContainer(overrides: overrides()));
    tearDown(() => container.dispose());

    test('begin hoş geldiniz açıklamasını sesli okur', () async {
      controller().begin();
      await pumpEventQueue();

      expect(tts.spoken.single, startsWith('EyeCon kurulumuna hoş geldiniz'));
      expect(state().step, OnboardingStep.welcome);
    });

    test('next adımları sırayla ilerletir ve her açıklamayı okur', () async {
      final spoken = <OnboardingStep>[];

      for (final step in OnboardingStep.values.skip(1)) {
        controller().next();
        await pumpEventQueue();

        expect(state().step, step);
        expect(tts.spoken.last, onboardingExplanations[step]);
        spoken.add(step);
      }

      expect(spoken, hasLength(4));

      controller().next();

      expect(state().step, OnboardingStep.finish, reason: 'son adımda kalır');
    });

    test(
      'izinler: kamera ve bildirim istenir, sonuç söylenir, pil adımına geçilir',
      () async {
        controller().next();
        await controller().grantPermissions();
        await pumpEventQueue();

        expect(camera.requests, 1);
        expect(background.requestCount, 1);
        expect(state().step, OnboardingStep.battery);
        expect(tts.spoken.last, startsWith('İzinler tamam.'));
        expect(tts.spoken.last, contains('İkinci adım: pil ayarı'));
      },
    );

    test('kamera reddedilirse açıkça söylenir ama kurulum sürer', () async {
      camera.granted = false;
      controller().next();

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
        controller().next();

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
      controller().next();

      await controller().grantPermissions();

      expect(state().offerSettings, isFalse);
    });

    test('bildirim izni zaten varsa yeniden istenmez', () async {
      background.notification = NotificationPermission.granted;
      controller().next();

      await controller().grantPermissions();

      expect(background.requestCount, 0);
    });

    test(
      'pil: kısıtlıysa istek açılır, kaldırılınca "Pil ayarı tamam."',
      () async {
        controller()
          ..next()
          ..next();

        await controller().requestBatteryExemption();
        await pumpEventQueue();

        expect(battery.requests, 1);
        expect(state().step, OnboardingStep.glasses);
        expect(tts.spoken.last, startsWith('Pil ayarı tamam.'));
      },
    );

    test('pil: kullanıcı reddederse uyarılır', () async {
      battery.afterRequest = BatteryOptimization.restricted;
      controller()
        ..next()
        ..next();

      await controller().requestBatteryExemption();
      await pumpEventQueue();

      expect(tts.spoken.last, contains('Pil kısıtlaması kaldırılmadı'));
    });

    test('pil: zaten muaf ise pencere açılmaz', () async {
      battery.current = BatteryOptimization.exempt;
      controller()
        ..next()
        ..next();

      await controller().requestBatteryExemption();

      expect(battery.requests, 0);
      expect(state().message, 'Pil ayarı tamam.');
    });

    test(
      'gözlük: geçersiz bilgi hata verir, kaydedilmez, adım değişmez',
      () async {
        controller()
          ..next()
          ..next()
          ..next();
        expect(state().step, OnboardingStep.glasses);

        final error = await controller().pairGlasses(
          ssid: '',
          passphrase: 'kısa',
        );

        expect(error, contains('ağ adını girin'));
        expect(error, contains('Parola 8 ile 63'));
        expect(state().step, OnboardingStep.glasses);
        expect(await devices.active(), isNull);
      },
    );

    test(
      'gözlük: geçerli bilgi kaydedilir (parola güvenli depoda) ve ilerler',
      () async {
        controller()
          ..next()
          ..next()
          ..next();

        final error = await controller().pairGlasses(
          ssid: 'EyeCon-1234',
          passphrase: 'gizli-parola',
        );

        expect(error, isNull);
        expect(state().step, OnboardingStep.finish);
        expect((await devices.active())?.ssid, 'EyeCon-1234');
        expect(await secrets.read('device_psk:EyeCon-1234'), 'gizli-parola');
      },
    );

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
      expect(find.text('Kurulum · 1/5'), findsOneWidget);
      expect(tts.spoken.first, startsWith('EyeCon kurulumuna hoş geldiniz'));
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

    testWidgets(
      'tüm adımlar: izin, pil, gözlük, bitir -> ana ekran ve kalıcı',
      (tester) async {
        await pumpApp(tester);

        await tester.tap(find.text('Başla'));
        await tester.pumpAndSettle();
        expect(find.text('Kurulum · 2/5'), findsOneWidget);

        await tester.tap(find.text('Devam'));
        await tester.pumpAndSettle();
        expect(find.text('Kurulum · 3/5'), findsOneWidget);
        expect(camera.requests, 1);

        await tester.tap(find.text('Devam'));
        await tester.pumpAndSettle();
        expect(find.text('Kurulum · 4/5'), findsOneWidget);
        expect(battery.requests, 1);

        await tester.enterText(
          find.widgetWithText(TextField, 'Gözlük ağ adı (SSID)'),
          'EyeCon-1234',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Gözlük Wi-Fi parolası'),
          'gizli-parola',
        );
        await tester.tap(find.text('Gözlüğü kaydet'));
        await tester.pumpAndSettle();
        expect(find.text('Kurulum · 5/5'), findsOneWidget);

        await tester.tap(find.text('Bitir'));
        await tester.pumpAndSettle();

        expect(find.byType(HomePage), findsOneWidget);
        expect((await settings.load()).onboardingDone, isTrue);
      },
    );

    testWidgets(
      'geçersiz gözlük bilgisi sayfada hata gösterir ve adımda kalır',
      (tester) async {
        await pumpApp(tester);

        for (var i = 0; i < 3; i++) {
          await tester.tap(find.text(i == 0 ? 'Başla' : 'Atla'));
          await tester.pumpAndSettle();
        }

        expect(find.text('Kurulum · 4/5'), findsOneWidget);

        await tester.tap(find.text('Gözlüğü kaydet'));
        await tester.pumpAndSettle();

        expect(find.text('Kurulum · 4/5'), findsOneWidget);
        expect(find.textContaining('ağ adını girin'), findsWidgets);
      },
    );

    testWidgets('"Kurulumu atla" ana ekrana geçer ve bir daha açılmaz', (
      tester,
    ) async {
      await pumpApp(tester);

      await tester.tap(find.text('Kurulumu atla'));
      await tester.pumpAndSettle();

      expect(find.byType(HomePage), findsOneWidget);
      expect((await settings.load()).onboardingDone, isTrue);
    });

    testWidgets('Ayarlar\'dan "Kurulumu yeniden çalıştır" kurulumu açar', (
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
      await tester.tap(find.text('Kurulumu yeniden çalıştır'));
      await tester.pumpAndSettle();

      expect(find.byType(OnboardingPage), findsOneWidget);
      expect(find.byType(SettingsPage), findsNothing);
      expect((await settings.load()).onboardingDone, isFalse);
    });

    testWidgets('tüm düğmelerin ekran okuyucu etiketi vardır', (tester) async {
      await pumpApp(tester);

      expect(find.bySemanticsLabel('Kurulumu başlat.'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Kurulumu atla ve ana ekrana geç.'),
        findsOneWidget,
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
