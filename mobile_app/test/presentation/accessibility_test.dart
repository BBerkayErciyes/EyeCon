import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/background_providers.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/application/status/device_status_controller.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/presentation/widgets/device_status_card.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';
import 'package:mobile_app/presentation/pages/object_recognition_page.dart';
import 'package:mobile_app/presentation/pages/onboarding_page.dart';
import 'package:mobile_app/presentation/pages/settings_page.dart';

import '../fakes/fakes.dart';

/// Accessibility checks on every screen (docs/accessibility_audit.md):
/// - 2.0x text scale on a 360 dp wide phone: no overflow;
/// - Flutter's Android tap target (48 dp) and labelled tap target guidelines.
void main() {
  late FakeConnection connection;

  setUp(() => connection = FakeConnection());

  List<Override> overrides(AppEnvironment environment) => [
    appEnvironmentProvider.overrideWithValue(environment),
    ttsProvider.overrideWithValue(FakeTts()),
    hapticProvider.overrideWithValue(FakeHaptic()),
    frameSourceProvider.overrideWithValue(FakeFrameSource()),
    distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
    objectDetectorProvider.overrideWithValue(FakeDetector()),
    deviceConnectionProvider.overrideWithValue(connection),
    signalSourceProvider.overrideWithValue(FakeSignalSource()),
    textReaderProvider.overrideWithValue(FakeTextReader()),
    metricsLogProvider.overrideWithValue((_) {}),
    settingsRepositoryProvider.overrideWithValue(InMemorySettingsRepository()),
    emergencyCallPortProvider.overrideWithValue(FakeEmergencyCall()),
    deviceRepositoryProvider.overrideWithValue(InMemoryDeviceRepository()),
    secretStoreProvider.overrideWithValue(InMemorySecretStore()),
    cameraPermissionProvider.overrideWithValue(FakeCameraPermission()),
    batteryOptimizationProvider.overrideWithValue(FakeBatteryOptimization()),
    notificationPermissionProvider.overrideWithValue(FakeBackground()),
    backgroundServiceProvider.overrideWithValue(FakeBackground()),
  ];

  /// A 360 dp wide phone; tall so that every list item is built.
  Future<void> pump(
    WidgetTester tester,
    Widget page, {
    AppEnvironment environment = AppEnvironment.device,
    double textScale = 1.0,
    double height = 6000,
    List<Override> extra = const [],
  }) async {
    tester.view.physicalSize = Size(360, height);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [...overrides(environment), ...extra],
        child: MaterialApp(home: page),
      ),
    );
    await tester.pumpAndSettle();
  }

  final screens = <String, (Widget, AppEnvironment)>{
    'home (device)': (const HomePage(), AppEnvironment.device),
    'home (phone)': (const HomePage(), AppEnvironment.phone),
    'home (mock)': (const HomePage(), AppEnvironment.mock),
    'settings (device)': (const SettingsPage(), AppEnvironment.device),
    'settings (phone)': (const SettingsPage(), AppEnvironment.phone),
  };

  group('2.0x metin ölçeği: taşma yok', () {
    for (final MapEntry(key: name, value: (page, environment))
        in screens.entries) {
      testWidgets(name, (tester) async {
        await pump(tester, page, environment: environment, textScale: 2.0);

        expect(tester.takeException(), isNull);
      });
    }

    for (final connection in [
      DeviceConnectionState.listening,
      DeviceConnectionState.networkFailed,
      DeviceConnectionState.incompatible,
    ]) {
      testWidgets('home (device, ${connection.name}): yeniden dene kartı', (
        tester,
      ) async {
        await pump(
          tester,
          const HomePage(),
          textScale: 2.0,
          extra: [
            assistantControllerProvider.overrideWith(
              () => _FixedAssistant(
                AssistantState(
                  phase: AssistantPhase.running,
                  connection: connection,
                ),
              ),
            ),
          ],
        );

        expect(find.text('Yeniden dene'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('kurulum: tüm adımlar', (tester) async {
      await pump(tester, OnboardingPage(onFinished: () {}), textScale: 2.0);

      for (var step = 0; step < 4; step++) {
        expect(tester.takeException(), isNull, reason: 'adım ${step + 1}');
        final skip = find.text(step == 0 ? 'Başla' : 'Atla');
        await tester.ensureVisible(skip);
        await tester.tap(skip);
        await tester.pumpAndSettle();
      }

      expect(find.text('Bitir'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('dokunma hedefleri ve etiketler (Android yönergesi)', () {
    for (final MapEntry(key: name, value: (page, environment))
        in screens.entries) {
      testWidgets(name, (tester) async {
        final handle = tester.ensureSemantics();

        await pump(tester, page, environment: environment);

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

        handle.dispose();
      });
    }

    testWidgets('kurulum: tüm adımlar', (tester) async {
      final handle = tester.ensureSemantics();

      await pump(tester, OnboardingPage(onFinished: () {}));

      for (var step = 0; step < 5; step++) {
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

        if (step == 4) break;
        await tester.tap(find.text(step == 0 ? 'Başla' : 'Atla'));
        await tester.pumpAndSettle();
      }

      handle.dispose();
    });
  });

  group('çalışma modu seçici ekran okuyucuyla kullanılabilir', () {
    late FakeModePort mode;

    Future<void> pumpSelector(WidgetTester tester) async {
      mode = FakeModePort()
        ..state = const ModeState(
          userMode: OperatingMode.saver,
          power: PowerState.active,
        );
      await pump(
        tester,
        const SettingsPage(),
        environment: AppEnvironment.phone,
        extra: [modePortProvider.overrideWithValue(mode)],
      );
    }

    testWidgets('her mod ayrı, dokunulabilir düğme; seçili olan işaretli', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();

      await pumpSelector(tester);

      for (final label in ['Ev', 'Tasarruf', 'Tam']) {
        final node = find.semantics.byPredicate(
          (n) => n.label == label || n.label.startsWith('$label\n'),
          describeMatch: (_) => 'mod düğmesi "$label"',
        );

        expect(node, findsOne, reason: label);

        final data = node.evaluate().single.getSemanticsData();

        expect(data.hasAction(SemanticsAction.tap), isTrue, reason: label);
        expect(
          data.flagsCollection.isSelected == Tristate.isTrue,
          label == 'Tasarruf',
          reason: label,
        );
        expect(data.hint, isNotEmpty, reason: '$label açıklaması ipucu');
      }

      handle.dispose();
    });

    testWidgets('ekran okuyucu dokunuşu modu seçer (MODE_SET)', (tester) async {
      final handle = tester.ensureSemantics();

      await pumpSelector(tester);

      tester.semantics.tap(
        find.semantics.byPredicate(
          (n) => n.label == 'Tam' || n.label.startsWith('Tam\n'),
        ),
      );
      await tester.pumpAndSettle();

      expect(mode.setModes, [OperatingMode.full]);

      handle.dispose();
    });
  });

  group('kritik düğmeler en az 56 dp', () {
    double heightOf(WidgetTester tester, String text) {
      final button = find.ancestor(
        of: find.text(text),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      );

      return tester.getSize(button.first).height;
    }

    testWidgets('ana ekran: Başlat, Durdur, Yeniden dene', (tester) async {
      await pump(
        tester,
        const HomePage(),
        extra: [
          assistantControllerProvider.overrideWith(
            () => _FixedAssistant(
              const AssistantState(
                phase: AssistantPhase.running,
                connection: DeviceConnectionState.networkFailed,
              ),
            ),
          ),
        ],
      );

      for (final text in ['Başlat', 'Durdur', 'Yeniden dene']) {
        expect(heightOf(tester, text), greaterThanOrEqualTo(56), reason: text);
      }
    });

    testWidgets('ayarlar: acil kişi, gözlük kaydı, bağlantıyı dene', (
      tester,
    ) async {
      await pump(tester, const SettingsPage());

      for (final text in [
        'Kaydet ve onayla',
        'Gözlüğü kaydet',
        'Bağlantıyı dene',
      ]) {
        expect(heightOf(tester, text), greaterThanOrEqualTo(56), reason: text);
      }
    });
  });

  group('gözlük durum kartı', () {
    test('düşük pil yalnızca renkle değil metinle de belirtilir', () {
      final low = describeDeviceStatus(
        const DeviceStatusState(
          batteryPercent: 14,
          link: DeviceConnectionState.connected,
        ),
      );

      expect(low.text, 'Bağlı · Pil %14 (düşük) · Sinyal bilinmiyor');
      expect(low.spoken, contains('Pil yüzde 14 (düşük)'));

      // Şarj olurken kart kırmızı değildir; "şarj oluyor" yazar.
      final charging = describeDeviceStatus(
        const DeviceStatusState(batteryPercent: 14, charging: true),
      );

      expect(charging.text, contains('Pil %14 (şarj oluyor)'));
      expect(charging.text, isNot(contains('düşük')));
      expect(
        describeDeviceStatus(const DeviceStatusState(batteryPercent: 15)).text,
        isNot(contains('düşük')),
      );
    });

    testWidgets('canlı bölge değil (pil/sinyal her 5 sn değişebilir)', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();

      await pump(tester, const HomePage());

      final card = find.semantics.byPredicate(
        (n) => n.label.startsWith('Gözlük durumu.'),
      );

      expect(card, findsOne);
      expect(
        card.evaluate().single.getSemanticsData().flagsCollection.isLiveRegion,
        isFalse,
      );

      handle.dispose();
    });

    testWidgets('ana durum kartı canlı bölgedir (bağlandı/koptu okunur)', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();

      await pump(tester, const HomePage());

      final status = find.semantics.byPredicate(
        (n) => n.label.startsWith('Beklemede.'),
      );

      expect(status, findsOne);
      expect(
        status
            .evaluate()
            .single
            .getSemanticsData()
            .flagsCollection
            .isLiveRegion,
        isTrue,
      );

      handle.dispose();
    });
  });

  group('kamera paneli ekrandakini okur', () {
    for (final environment in [AppEnvironment.device, AppEnvironment.mock]) {
      testWidgets('${environment.name}: yer tutucu metni, "canlı" değil', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();

        // Prompt 55: the live panel moved from Home to the Nesne tanıma screen;
        // the device environment shows the glasses frame preview there instead,
        // so the phone-only placeholder exists in mock only.
        await pump(
          tester,
          const ObjectRecognitionPage(),
          environment: environment,
        );

        expect(
          find.bySemanticsLabel(
            'Canlı görüntü yalnızca telefon modunda kullanılabilir.',
          ),
          environment == AppEnvironment.mock ? findsOneWidget : findsNothing,
        );
        expect(find.bySemanticsLabel('Canlı kamera görüntüsü.'), findsNothing);

        handle.dispose();
      });
    }
  });
}

class _FixedAssistant extends AssistantController {
  final AssistantState initial;

  _FixedAssistant(this.initial);

  @override
  AssistantState build() => initial;
}
