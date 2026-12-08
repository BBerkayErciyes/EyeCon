import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/product_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/entities/product_info.dart';
import 'package:mobile_app/domain/ports/barcode_reader_port.dart';
import 'package:mobile_app/domain/ports/product_info_port.dart';
import 'package:mobile_app/presentation/pages/app_shell.dart';

import '../fakes/fakes.dart';
import '../support/shell_nav.dart';
import '../support/semantics_stops.dart';

class _Port implements ProductInfoPort {
  @override
  Future<ProductInfoResult> lookup(String barcode) async => const ProductFound(
    barcode: '8690000000011',
    name: 'Çikolata',
    brand: 'Marka',
    allergenTags: ['en:milk', 'en:gluten'],
    traceTags: ['en:nuts'],
  );
}

void main() {
  testWidgets('product card: lines, fixed warning, ONE stop, 2.0x', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final tts = FakeTts();
    final frames = FakeFrameSource();
    final repo = InMemorySettingsRepository();

    await repo.save(
      const UserSettings(
        productLookupEnabled: true,
        allergenProfile: ['en:milk'],
      ),
    );
    frames.onRequestCapture = () =>
        frames.controller.add(frameAt(1, DateTime.now()));

    tester.view.physicalSize = const Size(900, 9000);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
          settingsRepositoryProvider.overrideWithValue(repo),
          ttsProvider.overrideWithValue(tts),
          hapticProvider.overrideWithValue(FakeHaptic()),
          frameSourceProvider.overrideWithValue(frames),
          distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
          objectDetectorProvider.overrideWithValue(FakeDetector()),
          deviceConnectionProvider.overrideWithValue(FakeConnection()),
          signalSourceProvider.overrideWithValue(FakeSignalSource()),
          textReaderProvider.overrideWithValue(FakeTextReader()),
          barcodeReaderProvider.overrideWithValue(
            FakeBarcodeReader()
              ..result = const [
                BarcodeResult(value: '8690000000011', format: 'ean13'),
              ],
          ),
          productInfoPortProvider.overrideWithValue(_Port()),
          productLookupConfiguredProvider.overrideWithValue(true),
          metricsLogProvider.overrideWithValue((_) {}),
        ],
        child: const MaterialApp(home: AppShell()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();
    await openTab(tester, 'Metin ve barkod');
    await tester.tap(find.text('Metin oku').hitTestable());

    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      tts.finishCurrent();
    }
    await tester.pumpAndSettle();

    expect(find.text('Dikkat: süt var.'), findsOneWidget);
    expect(find.text('Çikolata'), findsOneWidget);
    expect(find.text('Marka: Marka'), findsOneWidget);
    expect(find.text('Alerjen: süt, gluten'), findsOneWidget);
    expect(
      find.text(
        'İz: sert kabuklu yemişler (fındık, ceviz, badem, antep fıstığı...)',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Veri topluluk kaynaklıdır; etiketi kontrol edin.'),
      findsOneWidget,
    );

    final stops = screenReaderStops(tester);

    expect(stops.where((l) => l.startsWith('Ürün bilgisi.')), hasLength(1));
    expect(
      stops.where((l) => l.contains('Veri topluluk kaynaklıdır')),
      hasLength(1),
      reason: 'the warning is inside the single card stop only',
    );
    expect(tester.takeException(), isNull);

    handle.dispose();
  });
}
