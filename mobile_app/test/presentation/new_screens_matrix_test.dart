import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/app_theme.dart';
import 'package:mobile_app/app/navigation/navigation_coordinator.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/activity/recent_activity_controller.dart';
import 'package:mobile_app/application/sos/sos_controller.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/presentation/pages/object_recognition_page.dart';
import 'package:mobile_app/presentation/pages/sos_page.dart';
import 'package:mobile_app/presentation/pages/text_barcode_page.dart';

import '../fakes/fakes.dart';
import '../support/semantics_stops.dart';

/// Matrix for the UI-02..UI-04 screens: text scale 1.0-3.0, portrait and
/// landscape, light/dark/high contrast, reduced motion, tap targets >= 48 dp,
/// screen reader stops <= 10.
class _Activity extends RecentActivityController {
  final ActivityState initial;

  _Activity(this.initial);

  @override
  ActivityState build() => initial;
}

class _Reading extends TextReadingController {
  @override
  TextReadingState build() => const TextReadingState(
    phase: TextReadingPhase.done,
    text: 'Sütlü çikolata. İçindekiler: şeker, süt tozu, kakao.',
    kind: RecognitionKind.text,
  );
}

final _record = RecognitionRecord(
  at: DateTime(2026, 11, 9, 14, 5),
  kind: RecognitionKind.object,
  trigger: RecognitionTrigger.buttonSingle,
  summary: 'Görüntüde: sandalye.',
  payload: {
    'detections': [
      {'class': 'chair', 'confidence': 0.92},
      {'class': 'person', 'confidence': 0.71},
    ],
  },
  tofLeftMm: 1500,
  tofRightMm: 900,
);

Map<String, ThemeData> _themes() {
  final t = AppThemes.resolve(null);

  return {
    'light': t.light,
    'dark': t.dark,
    'high-contrast': t.highContrastLight,
  };
}

const _sizes = {
  'portrait 411x891': Size(411, 891),
  'landscape 891x411': Size(891, 411),
  'small 320x568': Size(320, 568),
};

void main() {
  final pages = <String, Widget>{
    'SOS': const SosPage(),
    'objects': const ObjectRecognitionPage(),
    'text': const TextBarcodePage(),
  };

  for (final MapEntry(key: name, value: page) in pages.entries) {
    group(name, () {
      for (final MapEntry(key: sizeName, value: size) in _sizes.entries) {
        for (final MapEntry(key: themeName, value: theme)
            in _themes().entries) {
          for (final scale in [1.0, 2.0, 3.0]) {
            testWidgets('$sizeName $themeName x$scale, reduced motion', (
              tester,
            ) async {
              final handle = tester.ensureSemantics();
              final sos = StreamController<SosStatus>.broadcast();

              addTearDown(sos.close);
              tester.view.physicalSize = size;
              tester.view.devicePixelRatio = 1.0;
              tester.platformDispatcher.textScaleFactorTestValue = scale;
              addTearDown(tester.view.reset);
              addTearDown(
                tester.platformDispatcher.clearTextScaleFactorTestValue,
              );

              await tester.pumpWidget(
                ProviderScope(
                  overrides: [
                    appEnvironmentProvider.overrideWithValue(
                      AppEnvironment.phone,
                    ),
                    ttsProvider.overrideWithValue(FakeTts()),
                    metricsLogProvider.overrideWithValue((_) {}),
                    sosStatusProvider.overrideWith((ref) => sos.stream),
                    recognitionBusyProvider.overrideWith(
                      (ref) => const Stream<bool>.empty(),
                    ),
                    textReadingControllerProvider.overrideWith(_Reading.new),
                    recentActivityControllerProvider.overrideWith(
                      () => _Activity(ActivityState(lastResult: _record)),
                    ),
                  ],
                  child: MediaQuery(
                    data: MediaQueryData(
                      size: size,
                      textScaler: TextScaler.linear(scale),
                      disableAnimations: true,
                    ),
                    child: MaterialApp(theme: theme, home: page),
                  ),
                ),
              );
              sos.add(
                const SosStatus(
                  phase: SosPhase.placed,
                  episode: 1,
                  contactName: 'Ayşe',
                ),
              );
              await tester.pump();
              await tester.pump();

              expect(tester.takeException(), isNull, reason: 'overflow/error');
              expect(screenReaderStops(tester).length, lessThanOrEqualTo(10));
              await expectLater(
                tester,
                meetsGuideline(androidTapTargetGuideline),
              );
              await expectLater(
                tester,
                meetsGuideline(labeledTapTargetGuideline),
              );

              handle.dispose();
            });
          }
        }
      }
    });
  }
}
