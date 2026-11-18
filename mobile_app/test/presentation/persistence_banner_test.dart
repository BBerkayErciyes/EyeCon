import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/resilience_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';

import '../fakes/fakes.dart';

/// D: when SQLite could not be opened the Home screen shows a persistent
/// banner from the first frame (no Start needed) and says nothing aloud.
void main() {
  Future<FakeTts> pumpHome(
    WidgetTester tester, {
    required bool degraded,
  }) async {
    final tts = FakeTts();

    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
          persistenceDegradedProvider.overrideWithValue(degraded),
          ttsProvider.overrideWithValue(tts),
          hapticProvider.overrideWithValue(FakeHaptic()),
          frameSourceProvider.overrideWithValue(FakeFrameSource()),
          distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
          objectDetectorProvider.overrideWithValue(FakeDetector()),
          deviceConnectionProvider.overrideWithValue(FakeConnection()),
          signalSourceProvider.overrideWithValue(FakeSignalSource()),
          textReaderProvider.overrideWithValue(FakeTextReader()),
          barcodeReaderProvider.overrideWithValue(FakeBarcodeReader()),
          metricsLogProvider.overrideWithValue((_) {}),
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(),
          ),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: const MaterialApp(home: HomePage()),
      ),
    );
    await tester.pumpAndSettle();

    return tts;
  }

  testWidgets('degraded: banner visible before Start, nothing spoken', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final tts = await pumpHome(tester, degraded: true);

    expect(find.text(persistenceDegradedBannerText), findsOneWidget);
    expect(
      persistenceDegradedBannerText,
      'Kayıtlar açılamadı. Acil durum kişisi ve gözlük eşleşmesi '
      'kaydedilmeyecek.',
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel(RegExp(r'^Uyarı. Kayıtlar'))),
      matchesSemantics(
        label: 'Uyarı. $persistenceDegradedBannerText',
        isLiveRegion: true,
      ),
    );
    expect(tts.spoken, isEmpty);

    handle.dispose();
  });

  testWidgets('not degraded: no banner', (tester) async {
    await pumpHome(tester, degraded: false);

    expect(find.text(persistenceDegradedBannerText), findsNothing);
  });
}
