import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/domain/entities/announcement.dart';
import 'package:mobile_app/domain/ports/tts_port.dart';
import 'package:mobile_app/presentation/pages/app_shell.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';

import '../fakes/fakes.dart';
import '../support/shell_nav.dart';
import '../support/semantics_stops.dart';

void main() {
  late FakeTts tts;
  late FakeFrameSource frames;
  late FakeTextReader reader;

  setUp(() {
    tts = FakeTts();
    frames = FakeFrameSource();
    reader = FakeTextReader()..result = 'Merhaba dünya';
    frames.onRequestCapture = () =>
        frames.controller.add(frameAt(1, DateTime.now()));
  });

  Future<void> pumpHome(
    WidgetTester tester, {
    double scale = 1.0,
    String tab = 'Metin ve barkod',
  }) async {
    tester.view.physicalSize = const Size(900, 9000);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
          ttsProvider.overrideWithValue(tts),
          hapticProvider.overrideWithValue(FakeHaptic()),
          frameSourceProvider.overrideWithValue(frames),
          distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
          objectDetectorProvider.overrideWithValue(FakeDetector()),
          deviceConnectionProvider.overrideWithValue(FakeConnection()),
          signalSourceProvider.overrideWithValue(FakeSignalSource()),
          textReaderProvider.overrideWithValue(reader),
          barcodeReaderProvider.overrideWithValue(FakeBarcodeReader()),
          metricsLogProvider.overrideWithValue((_) {}),
        ],
        child: const MaterialApp(home: AppShell()),
      ),
    );
    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();
    // Prompt 55: the speaking indicator (Son analiz) and the reading
    // controls are on Metin ve barkod.
    await openTab(tester, tab);
  }

  Future<void> emit(WidgetTester tester, TtsEvent e) async {
    tts.eventsController.add(e);
    await tester.pump();
    await tester.pump();
  }

  testWidgets('başka anons konuşurken çubuk görünmez ve ilerlemez', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pumpHome(tester, scale: 2.0);
    await tester.tap(find.text('Metin oku').hitTestable());
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomePage, skipOffstage: false)),
    );

    // Okuma bitti; sonra başka bir anons konuşur.
    tts.finishCurrent();
    await emit(tester, const TtsEvent(TtsEventKind.finished, 1));
    container
        .read(announcementQueueProvider)
        .enqueue(
          const Announcement(key: 'left:chair', text: 'Solda sandalye.'),
        );
    await tester.pump();
    await tester.pump();

    final before = screenReaderStops(tester);

    await emit(tester, const TtsEvent(TtsEventKind.started));
    await emit(tester, const TtsEvent(TtsEventKind.progress, 0.6));

    expect(container.read(isSpeakingProvider), isTrue);
    expect(container.read(readingProgressProvider), 0.0);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(screenReaderStops(tester), before);
    expect(tester.takeException(), isNull);

    handle.dispose();
  });
}
