import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/resilience_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/resilience/failure_reporter.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/failure.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/presentation/pages/diagnostics_page.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';

import '../fakes/fakes.dart';

const _secrets = [
  'port kullanımda',
  'hunter22',
  '/data/user/0',
  '8690000000000',
  'EyeCon-A1B2',
  'StateError',
  '#0 ',
];

void main() {
  late FakeTts tts;
  late FakeSignalSource source;
  late InMemorySettingsRepository settings;

  setUp(() {
    tts = FakeTts();
    source = FakeSignalSource()
      ..failOnStart = StateError(
        'port kullanımda /data/user/0/x password hunter22 '
        'barkod 8690000000000 ssid EyeCon-A1B2\n#0 frame',
      );
    settings = InMemorySettingsRepository();
  });

  List<Override> overrides() => [
    appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
    ttsProvider.overrideWithValue(tts),
    hapticProvider.overrideWithValue(FakeHaptic()),
    frameSourceProvider.overrideWithValue(FakeFrameSource()),
    distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
    objectDetectorProvider.overrideWithValue(FakeDetector()),
    deviceConnectionProvider.overrideWithValue(FakeConnection()),
    signalSourceProvider.overrideWithValue(source),
    textReaderProvider.overrideWithValue(FakeTextReader()),
    barcodeReaderProvider.overrideWithValue(FakeBarcodeReader()),
    metricsLogProvider.overrideWithValue((_) {}),
    settingsRepositoryProvider.overrideWithValue(settings),
    emergencyCallPortProvider.overrideWithValue(FakeEmergencyCall()),
    deviceRepositoryProvider.overrideWithValue(InMemoryDeviceRepository()),
    secretStoreProvider.overrideWithValue(InMemorySecretStore()),
  ];

  Future<void> pump(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(1400, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(),
        child: MaterialApp(home: home),
      ),
    );
  }

  String allText(WidgetTester tester) => tester
      .widgetList<Text>(find.byType(Text))
      .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
      .join('\n');

  testWidgets('normal user: failed start shows and speaks no raw error', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pump(tester, const HomePage());
    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();

    final screen = allText(tester);
    final spoken = tts.spoken.join('\n');

    expect(screen, contains('Asistan başlatılamadı. Lütfen tekrar deneyin.'));

    for (final secret in _secrets) {
      expect(screen, isNot(contains(secret)), reason: 'screen: $secret');
      expect(spoken, isNot(contains(secret)), reason: 'spoken: $secret');
    }

    handle.dispose();
  });

  testWidgets('developer screen shows the raw start error', (tester) async {
    await pump(tester, const HomePage());
    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();

    // Same container: open the developer screen on top of the failed state.
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomePage)),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: const DiagnosticsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('port kullanımda'), findsOneWidget);
    expect(find.textContaining('Son başlatma hatası'), findsOneWidget);
  });

  group('glasses-only sentences', () {
    String text(FailureComponent c, bool glasses) =>
        FailureReporter.unavailableMessage(c, glasses: glasses);

    test('detector: tail only with glasses', () {
      expect(
        text(FailureComponent.detector, false),
        'Nesne tanıma çalışmıyor.',
      );
      expect(
        text(FailureComponent.detector, true),
        'Nesne tanıma çalışmıyor. Mesafe sensörü uyarıları sürüyor.',
      );
    });

    test('tts: tail only with glasses', () {
      expect(text(FailureComponent.tts, false), 'Sesli uyarılar çalışmıyor.');
      expect(
        text(FailureComponent.tts, true),
        'Sesli uyarılar çalışmıyor. Titreşim sürüyor.',
      );
    });

    test('reporter announces per connection state', () {
      for (final connected in [false, true]) {
        final said = <String>[];
        final reporter = FailureReporter(
          announce: (a) => said.add(a.text),
          glassesConnected: () => connected,
        );

        reporter.report(
          FailureComponent.detector,
          FailureKind.componentUnavailable,
        );

        expect(said, [text(FailureComponent.detector, connected)]);
      }
    });

    test('other components never get a glasses tail', () {
      for (final c in [
        FailureComponent.ocr,
        FailureComponent.database,
        FailureComponent.camera,
        FailureComponent.unexpected,
      ]) {
        expect(text(c, true), text(c, false));
      }
    });
  });

  test('provider: glasses tail needs device environment AND connection', () {
    for (final env in AppEnvironment.values) {
      final conn = FakeConnection();
      final container = ProviderContainer(
        overrides: [
          appEnvironmentProvider.overrideWithValue(env),
          deviceConnectionProvider.overrideWithValue(conn),
          ttsProvider.overrideWithValue(tts),
          metricsLogProvider.overrideWithValue((_) {}),
          debugOrProfileBuildProvider.overrideWithValue(false),
        ],
      );

      container
          .read(failureReporterProvider)
          .report(FailureComponent.detector, FailureKind.componentUnavailable);

      final expected = FailureReporter.unavailableMessage(
        FailureComponent.detector,
        glasses:
            env == AppEnvironment.device &&
            conn.state == DeviceConnectionState.connected,
      );

      expect(container.read(failureReporterProvider).unavailable, {
        FailureComponent.detector,
      });
      expect(expected.endsWith('sürüyor.'), env == AppEnvironment.device);
      container.dispose();
    }
  });
}
