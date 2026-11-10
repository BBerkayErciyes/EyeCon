import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/activity/recent_activity_controller.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/presentation/pages/text_barcode_page.dart';

import '../fakes/fakes.dart';
import '../support/semantics_stops.dart';

class _Reading extends TextReadingController {
  final TextReadingState initial;

  _Reading(this.initial);

  @override
  TextReadingState build() => initial;
}

class _Activity extends RecentActivityController {
  final ActivityState initial;

  _Activity(this.initial);

  @override
  ActivityState build() => initial;
}

RecognitionRecord _last(RecognitionKind kind, RecognitionTrigger trigger) =>
    RecognitionRecord(
      at: DateTime(2026, 11, 9, 14, 5),
      kind: kind,
      trigger: trigger,
      summary: 'özet',
    );

void main() {
  Future<void> pump(
    WidgetTester tester,
    TextReadingState state, {
    RecognitionRecord? last,
  }) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          // The screen as the glasses open it (Prompt 55: phone/mock add the
          // start controls, covered in tab_screens_test.dart).
          appEnvironmentProvider.overrideWithValue(AppEnvironment.device),
          ttsProvider.overrideWithValue(FakeTts()),
          metricsLogProvider.overrideWithValue((_) {}),
          textReadingControllerProvider.overrideWith(() => _Reading(state)),
          recentActivityControllerProvider.overrideWith(
            () => _Activity(ActivityState(lastResult: last)),
          ),
        ],
        child: const MaterialApp(home: TextBarcodePage()),
      ),
    );
    await tester.pump();
  }

  test('textBarcodeStatus', () {
    expect(textBarcodeStatus(const TextReadingState()), isNull);
    expect(
      textBarcodeStatus(
        const TextReadingState(phase: TextReadingPhase.capturing),
      ),
      'Okunuyor…',
    );
    expect(
      textBarcodeStatus(
        const TextReadingState(
          phase: TextReadingPhase.done,
          text: 'merhaba',
          kind: RecognitionKind.text,
        ),
      ),
      'Basılı metin bulundu',
    );
    expect(
      textBarcodeStatus(
        const TextReadingState(
          phase: TextReadingPhase.done,
          text: '8690000000000',
          kind: RecognitionKind.barcode,
        ),
      ),
      'Barkod bulundu',
    );
  });

  testWidgets('no data: title and empty line', (tester) async {
    await pump(tester, const TextReadingState());

    expect(find.text('Metin ve barkod'), findsOneWidget);
    expect(find.text('Henüz okuma yok.'), findsOneWidget);
  });

  testWidgets('printed text: status, source label, body, no invented time', (
    tester,
  ) async {
    await pump(
      tester,
      const TextReadingState(
        phase: TextReadingPhase.done,
        text: 'Sütlü çikolata',
        kind: RecognitionKind.text,
      ),
      last: _last(RecognitionKind.text, RecognitionTrigger.buttonDouble),
    );

    expect(find.text('Basılı metin bulundu'), findsOneWidget);
    expect(find.text('Gözlükten başlatıldı'), findsOneWidget);
    expect(find.text('Sütlü çikolata'), findsOneWidget);
    expect(find.textContaining('0:0'), findsNothing);
  });

  testWidgets('barcode: number visible to the user, product block optional', (
    tester,
  ) async {
    await pump(
      tester,
      const TextReadingState(
        phase: TextReadingPhase.done,
        text: '8690000000000',
        kind: RecognitionKind.barcode,
      ),
      last: _last(RecognitionKind.barcode, RecognitionTrigger.ui),
    );

    expect(find.text('Barkod bulundu'), findsOneWidget);
    expect(find.text('Telefondan başlatıldı'), findsOneWidget);
    expect(find.text('8690000000000'), findsOneWidget);
  });

  testWidgets('nothing found: message and "no barcode in view" line', (
    tester,
  ) async {
    await pump(
      tester,
      const TextReadingState(
        phase: TextReadingPhase.failed,
        message: 'Metin bulunamadı.',
      ),
    );

    expect(find.text('Metin bulunamadı.'), findsOneWidget);
    expect(find.text('Barkod görünmüyor.'), findsOneWidget);
  });

  testWidgets('busy: reading status shown', (tester) async {
    await pump(
      tester,
      const TextReadingState(phase: TextReadingPhase.recognizing),
    );

    expect(find.text('Okunuyor…'), findsOneWidget);
    expect(find.text('Henüz okuma yok.'), findsNothing);
  });

  testWidgets('few screen reader stops', (tester) async {
    final handle = tester.ensureSemantics();

    await pump(
      tester,
      const TextReadingState(
        phase: TextReadingPhase.done,
        text: 'Merhaba dünya',
        kind: RecognitionKind.text,
      ),
      last: _last(RecognitionKind.text, RecognitionTrigger.ui),
    );

    expect(screenReaderStops(tester).length, lessThanOrEqualTo(10));

    handle.dispose();
  });
}
