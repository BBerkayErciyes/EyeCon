import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/application/diagnostics/diagnostics.dart';
import 'package:mobile_app/application/diagnostics/scan_observers.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/presentation/pages/diagnostics_page.dart';

import '../support/test_container.dart';

const _session = BarcodeSession(
  attempts: 2,
  found: true,
  totalMs: 1800,
  width: 800,
  height: 600,
  frames: [
    ScanFrameRecord(
      index: 1,
      blur: 523.4,
      brightness: 140.2,
      glare: 0,
      kind: 'blurry',
      captureMs: 410,
      scanMs: 120,
      analysisMs: 18,
      result: 'yok',
    ),
    ScanFrameRecord(
      index: 2,
      blur: 2400,
      brightness: 150,
      glare: 0.01,
      kind: 'ok',
      captureMs: 395,
      scanMs: 98,
      analysisMs: 16,
      result: 'bulundu',
    ),
  ],
);

void main() {
  test('one row per frame with numbers, timings and result class', () {
    final line = scanFrameLine(_session.frames.first);

    expect(line, startsWith('kare 1:'));
    expect(line, contains('bulanıklık 523'));
    expect(line, contains('parlaklık 140'));
    expect(line, contains('parlama 0.00'));
    expect(line, contains('sınıf blurry'));
    expect(line, contains('yakalama 410 ms'));
    expect(line, contains('tarama 120 ms'));
    expect(line, contains('analiz 18 ms'));
    expect(line, contains('sonuç yok'));
  });

  test('a frame that could not be measured shows dashes', () {
    expect(
      scanFrameLine(const ScanFrameRecord(index: 3, result: 'hata')),
      contains('bulanıklık -, parlaklık -, parlama -, sınıf -'),
    );
  });

  test('snapshot lists the last session frames and exports them', () {
    const snapshot = DiagnosticsSnapshot(lastBarcodeSession: _session);

    expect(snapshot.lastScanFrameLines, hasLength(2));
    expect(snapshot.export(), contains('kare 2:'));
    expect(snapshot.export(), contains('sonuç bulundu'));
  });

  test('without a guided session there is no table', () {
    expect(const DiagnosticsSnapshot().lastScanFrameLines, isEmpty);
    expect(
      const DiagnosticsSnapshot(
        lastBarcodeSession: BarcodeSession(
          attempts: 1,
          found: false,
          totalMs: 10,
          width: 1,
          height: 1,
        ),
      ).lastScanFrameLines,
      isEmpty,
    );
  });

  testWidgets('the developer screen shows the frame table', (tester) async {
    tester.view.physicalSize = const Size(360, 6000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...fakeTtsOverrides(),
          appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
          debugOrProfileBuildProvider.overrideWithValue(true),
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(),
          ),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          metricsLogProvider.overrideWithValue((_) {}),
          diagnosticsSnapshotProvider.overrideWith(
            (ref) => const DiagnosticsSnapshot(lastBarcodeSession: _session),
          ),
        ],
        child: const MaterialApp(home: DiagnosticsPage()),
      ),
    );
    await tester.pump();

    expect(find.textContaining('kare 1: bulanıklık 523'), findsOneWidget);
    expect(find.textContaining('kare 2:'), findsOneWidget);
  });
}
