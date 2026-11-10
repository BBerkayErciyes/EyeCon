import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/domain/ports/barcode_reader_port.dart';
import 'package:mobile_app/presentation/pages/app_shell.dart';

import '../fakes/fakes.dart';
import '../support/shell_nav.dart';

void main() {
  late FakeTts tts;
  late FakeFrameSource frames;
  late FakeTextReader reader;
  late FakeBarcodeReader barcodes;

  setUp(() {
    tts = FakeTts();
    frames = FakeFrameSource();
    reader = FakeTextReader();
    barcodes = FakeBarcodeReader();
    frames.onRequestCapture = () =>
        frames.controller.add(frameAt(1, DateTime.now()));
  });

  Future<void> readOnce(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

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
          barcodeReaderProvider.overrideWithValue(barcodes),
          metricsLogProvider.overrideWithValue((_) {}),
        ],
        child: const MaterialApp(home: AppShell()),
      ),
    );
    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();
    await openTab(tester, 'Metin ve barkod');
    await tester.tap(find.text('Metin Oku'));
    await tester.pumpAndSettle();
  }

  testWidgets('metin: ekran okuyucu yalnız kısa başlığı duyurur, metni değil', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    reader.result = 'Merhaba dünya';
    await readOnce(tester);

    final live = find.semantics.byPredicate(
      (n) => n.getSemanticsData().flagsCollection.isLiveRegion,
    );
    final labels = live
        .evaluate()
        .map((n) => n.getSemanticsData().label)
        .toList();

    expect(labels, contains('Okunan metin'));
    expect(labels.any((l) => l.contains('Merhaba')), isFalse);
    expect(tts.spoken.last, 'Merhaba dünya', reason: 'konuşma değişmedi');
    expect(find.text('Merhaba dünya'), findsWidgets);

    handle.dispose();
  });

  testWidgets('barkod: başlık "Okunan barkod"', (tester) async {
    reader.result = '';
    barcodes.result = const [
      BarcodeResult(value: '8690000000011', format: 'ean13'),
    ];
    await readOnce(tester);

    expect(find.text('Okunan barkod'), findsOneWidget);
  });

  testWidgets('ne metin ne barkod: "Barkod görünmüyor." yazılır', (
    tester,
  ) async {
    reader.result = '';
    barcodes.result = const [];
    await readOnce(tester);

    expect(find.text('Metin bulunamadı.'), findsWidgets);
    expect(find.text('Barkod görünmüyor.'), findsOneWidget);
    expect(tts.spoken.last, 'Metin bulunamadı.', reason: 'konuşma değişmedi');
  });

  testWidgets('okuma ilerlemesi/süre gösterilmez', (tester) async {
    reader.result = 'Merhaba dünya';
    await readOnce(tester);

    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.textContaining(RegExp(r'\d:\d\d\s*/\s*\d:\d\d')), findsNothing);
  });
}
