import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/navigation/navigation_coordinator.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/activity/recent_activity_controller.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/presentation/pages/object_recognition_page.dart';

import '../fakes/fakes.dart';
import '../support/semantics_stops.dart';

class _Activity extends RecentActivityController {
  final ActivityState initial;

  _Activity(this.initial);

  @override
  ActivityState build() => initial;
}

RecognitionRecord _record({
  RecognitionTrigger trigger = RecognitionTrigger.buttonSingle,
  RecognitionKind kind = RecognitionKind.object,
  Map<String, Object?>? payload,
  int? left,
  int? right,
}) => RecognitionRecord(
  at: DateTime(2026, 11, 9, 14, 5),
  kind: kind,
  trigger: trigger,
  summary: 'Görüntüde: sandalye.',
  payload:
      payload ??
      {
        'detections': [
          {'class': 'chair', 'confidence': 0.92},
          {'class': 'person', 'confidence': 0.71},
        ],
      },
  tofLeftMm: left,
  tofRightMm: right,
);

void main() {
  late FakeTts tts;

  setUp(() => tts = FakeTts());

  Future<void> pump(
    WidgetTester tester, {
    RecognitionRecord? record,
    AppEnvironment env = AppEnvironment.phone,
    Stream<bool>? busy,
  }) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(env),
          ttsProvider.overrideWithValue(tts),
          metricsLogProvider.overrideWithValue((_) {}),
          recentActivityControllerProvider.overrideWith(
            () => _Activity(ActivityState(lastResult: record)),
          ),
          recognitionBusyProvider.overrideWith(
            (ref) => busy ?? const Stream<bool>.empty(),
          ),
        ],
        child: const MaterialApp(home: ObjectRecognitionPage()),
      ),
    );
    await tester.pump();
  }

  test('objectRows: parses detections, ignores other kinds and bad rows', () {
    expect(objectRows(null), isEmpty);
    expect(objectRows(_record(kind: RecognitionKind.text)), isEmpty);
    expect(objectRows(_record(payload: {'detections': 'x'})), isEmpty);
    expect(
      objectRows(
        _record(
          payload: {
            'detections': [
              {'class': 'chair', 'confidence': 0.92},
              {'class': 1},
              'junk',
            ],
          },
        ),
      ),
      hasLength(1),
    );
  });

  testWidgets('no data: title, empty text, repeat button disabled', (
    tester,
  ) async {
    await pump(tester);

    expect(find.text('Nesne tanıma'), findsOneWidget);
    expect(find.text('Henüz sonuç yok.'), findsOneWidget);
    expect(find.textContaining('Gözlükten başlatıldı'), findsNothing);

    final button = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('SON SONUCU TEKRARLA'),
        matching: find.byType(FilledButton),
      ),
    );

    expect(button.onPressed, isNull);
  });

  testWidgets('with data: label, rows with confidence, distances', (
    tester,
  ) async {
    await pump(tester, record: _record(left: 1500, right: 900));

    expect(find.text('Gözlükten başlatıldı'), findsOneWidget);
    expect(find.text('sandalye · %92'), findsOneWidget);
    expect(find.text('insan · %71'), findsOneWidget);
    expect(find.textContaining('Mesafe: solda'), findsOneWidget);
    expect(find.textContaining('sağda'), findsOneWidget);
  });

  testWidgets('analysing shows the progress line', (tester) async {
    final busy = StreamController<bool>();

    addTearDown(busy.close);
    await pump(tester, busy: busy.stream);
    busy.add(true);
    await tester.pump();
    await tester.pump();

    expect(find.text('Analiz ediliyor…'), findsOneWidget);
  });

  testWidgets('repeat button speaks the last summary', (tester) async {
    await pump(tester, record: _record());

    await tester.tap(find.text('SON SONUCU TEKRARLA'));
    await tester.pump();

    expect(tts.spoken, ['Görüntüde: sandalye.']);
  });

  testWidgets('device environment shows no phone camera panel', (tester) async {
    await pump(tester, record: _record(), env: AppEnvironment.device);

    expect(find.textContaining('yalnızca telefon modunda'), findsNothing);
  });

  testWidgets('few screen reader stops', (tester) async {
    final handle = tester.ensureSemantics();

    await pump(tester, record: _record(left: 1500));

    expect(screenReaderStops(tester).length, lessThanOrEqualTo(10));

    handle.dispose();
  });
}
