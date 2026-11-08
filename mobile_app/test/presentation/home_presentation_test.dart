import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/device_ui_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/services/activity_text.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';

import '../fakes/fakes.dart';

/// Screen-reader stops of a page: semantics nodes a swipe would land on.
List<String> screenReaderStops(WidgetTester tester) {
  final out = <String>[];

  void visit(SemanticsNode n) {
    final d = n.getSemanticsData();
    final interactive =
        d.hasAction(SemanticsAction.tap) ||
        d.hasAction(SemanticsAction.increase) ||
        d.hasAction(SemanticsAction.setText);
    final speaks =
        d.label.isNotEmpty || d.value.isNotEmpty || d.hint.isNotEmpty;

    if (!n.isMergedIntoParent &&
        !d.flagsCollection.isHidden &&
        !n.isInvisible &&
        (speaks || interactive)) {
      out.add(d.label);
    }
    n.visitChildren((c) {
      visit(c);

      return true;
    });
  }

  // ignore: deprecated_member_use
  visit(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);

  return out;
}

RecognitionRecord _record(RecognitionTrigger trigger) => RecognitionRecord(
  at: DateTime(2026, 5, 1, 14, 5),
  kind: RecognitionKind.object,
  trigger: trigger,
  summary: 'Muhtemelen sandalye.',
);

void main() {
  Future<void> pumpHome(
    WidgetTester tester,
    AppEnvironment env, {
    String? ssid,
    RecognitionRecord? last,
  }) async {
    tester.view.physicalSize = const Size(360, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final recognitions = InMemoryRecognitionRepository();

    if (last != null) await recognitions.add(last);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(env),
          ttsProvider.overrideWithValue(FakeTts()),
          hapticProvider.overrideWithValue(FakeHaptic()),
          frameSourceProvider.overrideWithValue(FakeFrameSource()),
          distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
          objectDetectorProvider.overrideWithValue(FakeDetector()),
          deviceConnectionProvider.overrideWithValue(FakeConnection()),
          signalSourceProvider.overrideWithValue(FakeSignalSource()),
          textReaderProvider.overrideWithValue(FakeTextReader()),
          metricsLogProvider.overrideWithValue((_) {}),
          pairedSsidProvider.overrideWith((ref) async => ssid),
          recognitionRepositoryProvider.overrideWithValue(recognitions),
        ],
        child: const MaterialApp(home: HomePage()),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  group('activity text', () {
    EventLogEntry obstacle(Map<String, Object?> payload) => EventLogEntry(
      at: DateTime(2026, 5, 1, 14, 5),
      type: EventType.obstacle,
      severity: EventSeverity.info,
      payload: payload,
    );

    test('engel satırında mevcut mesafe yazılır', () {
      expect(
        describeEvent(
          obstacle({
            'direction': 'left',
            'class': 'sandalye',
            'distanceMm': 1400,
          }),
        ),
        'Engel: solda sandalye, 1,5 metre',
      );
      expect(
        describeEvent(obstacle({'direction': 'center', 'distanceMm': 600})),
        'Engel: önde, 60 santim',
      );
      expect(describeEvent(obstacle({'direction': 'center'})), 'Engel: önde');
    });

    test('kaynak etiketi: gözlük / telefon / bilinmiyor', () {
      expect(
        recognitionSourceLabel(RecognitionTrigger.buttonSingle),
        'Gözlükten başlatıldı',
      );
      expect(
        recognitionSourceLabel(RecognitionTrigger.buttonDouble),
        'Gözlükten başlatıldı',
      );
      expect(
        recognitionSourceLabel(RecognitionTrigger.ui),
        'Telefondan başlatıldı',
      );
      expect(recognitionSourceLabel(RecognitionTrigger.saver), isNull);
    });
  });

  group('ana ekran', () {
    testWidgets('gözlük durum kartında Wi-Fi adı görünür ve okunur', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();

      await pumpHome(tester, AppEnvironment.device, ssid: 'EyeCon-01A4');

      expect(find.text('Wi-Fi: EyeCon-01A4'), findsOneWidget);
      expect(
        screenReaderStops(tester).where((l) => l.startsWith('Gözlük durumu')),
        [
          'Gözlük durumu. Bağlı değil. Pil bilinmiyor. Sinyal bilinmiyor. '
              'Gözlük ağı: EyeCon-01A4',
        ],
      );

      handle.dispose();
    });

    testWidgets('eşleşmiş gözlük yoksa Wi-Fi satırı yok', (tester) async {
      await pumpHome(tester, AppEnvironment.device);

      expect(find.textContaining('Wi-Fi:'), findsNothing);
    });

    testWidgets('Son sonuç: kaynak etiketi gözlük', (tester) async {
      await pumpHome(
        tester,
        AppEnvironment.device,
        last: _record(RecognitionTrigger.buttonSingle),
      );

      expect(find.text('Gözlükten başlatıldı'), findsOneWidget);
    });

    testWidgets('Son sonuç: kaynak etiketi telefon', (tester) async {
      await pumpHome(
        tester,
        AppEnvironment.phone,
        last: _record(RecognitionTrigger.ui),
      );

      expect(find.text('Telefondan başlatıldı'), findsOneWidget);
    });

    testWidgets('Tekrar oku >= 56 dp; bölümler başlık', (tester) async {
      final handle = tester.ensureSemantics();

      await pumpHome(
        tester,
        AppEnvironment.device,
        last: _record(RecognitionTrigger.buttonSingle),
      );

      final button = find.ancestor(
        of: find.text('Tekrar oku'),
        matching: find.byType(FilledButton),
      );

      expect(button, findsOneWidget);
      expect(tester.getSize(button).height, greaterThanOrEqualTo(56));

      final labels = find.semantics
          .byPredicate((n) => n.getSemanticsData().flagsCollection.isHeader)
          .evaluate()
          .map((n) => n.getSemanticsData().label)
          .toList();

      expect(labels.any((l) => l.startsWith('Son sonuç')), isTrue);
      expect(labels.any((l) => l.startsWith('Gözlük durumu')), isTrue);

      handle.dispose();
    });

    for (final env in [AppEnvironment.device, AppEnvironment.phone]) {
      testWidgets('ekran okuyucu durak sayısı sınırı ($env)', (tester) async {
        final handle = tester.ensureSemantics();

        await pumpHome(tester, env);

        // Ölçüm (başlık ve Ayarlar düğmesi dahil): önce 13 / 12.
        expect(screenReaderStops(tester).length, lessThanOrEqualTo(11));

        handle.dispose();
      });
    }
  });
}
