import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/app_theme.dart';
import 'package:mobile_app/app/navigation/navigation_coordinator.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/activity/recent_activity_controller.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/localization/app_language.dart';
import 'package:mobile_app/domain/services/detection_policy.dart';
import 'package:mobile_app/domain/services/recognition_summary.dart';
import 'package:mobile_app/presentation/pages/object_recognition_page.dart';

import '../fakes/fakes.dart';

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
}) => RecognitionRecord(
  at: DateTime(2026, 11, 9, 14, 5),
  kind: kind,
  trigger: trigger,
  summary: 'İki nesne. Önde masa, 2 metre. Solda sandalye.',
  payload:
      payload ??
      {
        'objects': [
          {
            'class': 'dining table',
            'confidence': 0.92,
            'hedged': false,
            'direction': 'center',
            'distanceMm': 2000,
          },
          {
            'class': 'chair',
            'confidence': 0.5,
            'hedged': true,
            'direction': 'left',
          },
        ],
      },
);

void main() {
  late FakeTts tts;

  setUp(() => tts = FakeTts());

  Future<void> pump(
    WidgetTester tester, {
    RecognitionRecord? record,
    AppEnvironment env = AppEnvironment.device,
    Stream<bool>? busy,
    String? failure,
    bool pushed = true,
    ThemeData? theme,
    Size size = const Size(411, 891),
    double scale = 1,
  }) async {
    final key = GlobalKey<NavigatorState>();

    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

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
          recognitionFailureProvider.overrideWith((ref) => failure),
        ],
        child: MaterialApp(
          navigatorKey: key,
          theme: theme ?? AppThemes.dark,
          home: pushed
              ? const Scaffold(body: Text('ana'))
              : const ObjectRecognitionPage(),
        ),
      ),
    );

    if (pushed) {
      unawaited(
        key.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => const ObjectRecognitionPage(),
          ),
        ),
      );
    }
    await tester.pumpAndSettle();
  }

  /// Labels in the order the screen reader visits them.
  List<String> order(WidgetTester tester) => [
    for (final node in tester.semantics.simulatedAccessibilityTraversal())
      if (node.getSemanticsData().label case final label when label.isNotEmpty)
        label,
  ];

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

  test('objectRows: an old record shows only what was spoken', () {
    final rows = objectRows(
      _record(
        payload: {
          'detections': [
            {'class': 'chair', 'confidence': 0.92},
            {'class': 'person', 'confidence': 0.26},
          ],
        },
      ),
    );

    expect(rows.map((r) => r.rowText), ['Sandalye']);
  });

  group('recognisedObjects', () {
    Detection at(String name, double left, double right, [double c = 0.9]) =>
        Detection(
          className: name,
          confidence: c,
          box: BoundingBox(left: left, top: 0, right: right, bottom: 1),
        );

    List<RecognisedObject> find(
      List<Detection> detections, {
      int? left,
      int? right,
    }) => recognisedObjects(
      detections,
      policy: DetectionPolicy.defaults,
      tofLeftMm: left,
      tofRightMm: right,
    );

    test('direction comes from the box, no ToF means no distance', () {
      final objects = find([
        at('chair', 0, 0.2),
        at('bed', 0.4, 0.6),
        at('tv', 0.8, 1),
      ]);

      expect(
        {for (final o in objects) o.className: o.direction},
        {
          'chair': Direction.left,
          'bed': Direction.center,
          'tv': Direction.right,
        },
      );
      expect(objects.map((o) => o.distanceMm), everyElement(isNull));
    });

    test('one ToF reading goes to one object; out of range is ignored', () {
      final objects = find(
        [at('chair', 0, 0.2), at('couch', 0, 0.3)],
        left: 1500,
        right: 9000,
      );

      expect(objects.first.className, 'couch');
      expect(objects.first.distanceMm, 1500);
      expect(objects.last.distanceMm, isNull);
    });

    test('an object in both cones gets the nearer distance', () {
      expect(
        find([at('bed', 0.1, 0.9)], left: 1500, right: 900).single.distanceMm,
        900,
      );
    });

    test('equal objects on one side are grouped', () {
      expect(
        recognitionSummary(
          find([at('person', 0, 0.1), at('person', 0, 0.3)], left: 1000),
        ),
        'İki nesne. Solda 2 insan, en yakını 1 metre.',
      );
    });

    test('English', () {
      L10n.current = AppLanguage.en;
      addTearDown(() => L10n.current = AppLanguage.tr);

      expect(
        recognitionSummary(
          find([at('chair', 0, 0.2), at('bed', 0.8, 1)], left: 1000),
        ),
        'Two objects. Chair on the left, 1 meter. Bed on the right.',
      );
      expect(recognitionSummary([]), 'No objects recognized.');
    });
  });

  testWidgets('reading order of a result', (tester) async {
    final handle = tester.ensureSemantics();

    await pump(tester, record: _record());

    expect(order(tester), [
      'Geri, Ana ekran',
      'Nesne tanıma',
      '2 nesne, gözlükten, 14:05',
      'Masa, önde, yaklaşık 2 metre',
      'Muhtemelen sandalye, solda',
      'Tekrar oku',
      'Yeniden tanı',
      'Ana ekrana dön',
    ]);
    expect(find.text('Güven %92'), findsOneWidget, reason: 'on screen only');

    handle.dispose();
  });

  testWidgets('no live region anywhere', (tester) async {
    final handle = tester.ensureSemantics();

    await pump(tester, record: _record());

    expect(
      find.semantics.byPredicate(
        (n) => n.getSemanticsData().flagsCollection.isLiveRegion,
      ),
      findsNothing,
    );

    handle.dispose();
  });

  testWidgets('no data: recognise is the first action, nothing to repeat', (
    tester,
  ) async {
    await pump(tester);

    expect(find.text('Henüz sonuç yok'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Nesne tanı'), findsOneWidget);
    expect(find.text('Tekrar oku'), findsNothing);
  });

  testWidgets('a failed attempt hides the old result, retry comes first', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pump(
      tester,
      record: _record(),
      failure: 'Görüntü alınamadı. Tekrar deneyin.',
    );

    expect(order(tester), [
      'Geri, Ana ekran',
      'Nesne tanıma',
      'Görüntü alınamadı. Tekrar deneyin.',
      'Yeniden tanı',
      'Tekrar oku',
      'Ana ekrana dön',
    ]);

    handle.dispose();
  });

  testWidgets('nothing recognised', (tester) async {
    await pump(tester, record: _record(payload: {'objects': <Object?>[]}));

    expect(find.text('Tanınan nesne yok, gözlükten, 14:05'), findsOneWidget);
  });

  testWidgets('analysing: says so and shows no old rows', (tester) async {
    final busy = StreamController<bool>();

    addTearDown(busy.close);
    await pump(tester, record: _record(), busy: busy.stream);
    busy.add(true);
    await tester.pump();
    await tester.pump();

    expect(find.text('Tanınıyor…'), findsOneWidget);
    expect(find.textContaining('Masa'), findsNothing);
  });

  testWidgets('Tekrar oku speaks the result again', (tester) async {
    await pump(tester, record: _record());
    await tester.tap(find.text('Tekrar oku'));
    await tester.pump();

    expect(tts.spoken, [
      'Tekrar: İki nesne. Önde masa, 2 metre. Solda sandalye.',
    ]);
  });

  testWidgets('Yeniden tanı before Start says what is missing', (tester) async {
    await pump(tester, record: _record());
    await tester.tap(find.text('Yeniden tanı'));
    await tester.pump();

    expect(tts.spoken, ["Önce Başlat'a basın."]);
  });

  for (final label in ['Geri', 'Ana ekrana dön']) {
    testWidgets('"$label" goes home', (tester) async {
      await pump(tester, record: _record());
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();

      expect(find.byType(ObjectRecognitionPage), findsNothing);
      expect(find.text('ana'), findsOneWidget);
    });
  }

  testWidgets('phone tab: no back buttons, the camera is not read', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pump(
      tester,
      record: _record(trigger: RecognitionTrigger.ui),
      env: AppEnvironment.phone,
      pushed: false,
    );

    expect(order(tester), [
      'Nesne tanıma',
      '2 nesne, telefondan, 14:05',
      'Masa, önde, yaklaşık 2 metre',
      'Muhtemelen sandalye, solda',
      'Tekrar oku',
      'Yeniden tanı',
    ]);

    handle.dispose();
  });

  for (final (name, theme) in [
    ('dark', AppThemes.dark),
    ('light', AppThemes.light),
  ]) {
    for (final failure in [null, 'Görüntü alınamadı. Tekrar deneyin.']) {
      testWidgets('$name, failure $failure: accessibility guidelines', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();

        await pump(tester, record: _record(), theme: theme, failure: failure);

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));

        handle.dispose();
      });
    }

    for (final scale in [2.0, 3.0]) {
      testWidgets('$name x$scale on 320x568: nothing overflows', (
        tester,
      ) async {
        await pump(
          tester,
          record: _record(),
          theme: theme,
          size: const Size(320, 568),
          scale: scale,
        );

        expect(tester.takeException(), isNull);
      });
    }
  }
}
