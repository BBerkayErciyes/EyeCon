import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/resilience_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/application/resilience/failure_reporter.dart';
import 'package:mobile_app/domain/entities/failure.dart';

import '../fakes/fakes.dart';

class _InstantTts extends FakeTts {
  @override
  Future<void> speak(String text) {
    spoken.add(text);

    return Future<void>.value();
  }
}

void main() {
  late _InstantTts tts;
  late FakeDetector detector;
  late ProviderContainer container;

  ProviderContainer make({bool degraded = false}) {
    return ProviderContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
        ttsProvider.overrideWithValue(tts),
        hapticProvider.overrideWithValue(FakeHaptic()),
        frameSourceProvider.overrideWithValue(FakeFrameSource()),
        distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
        objectDetectorProvider.overrideWithValue(detector),
        deviceConnectionProvider.overrideWithValue(FakeConnection()),
        signalSourceProvider.overrideWithValue(FakeSignalSource()),
        metricsLogProvider.overrideWithValue((_) {}),
        persistenceDegradedProvider.overrideWithValue(degraded),
      ],
    );
  }

  setUp(() {
    tts = _InstantTts();
    detector = FakeDetector()..autoResult = [];
  });

  tearDown(() => container.dispose());

  test(
    'model load failure: still running, one announcement, no leak',
    () async {
      detector.failInitialize = StateError('/data/user/0/app/model.tflite bad');
      container = make();

      await container.read(assistantControllerProvider.notifier).start();
      await pumpEventQueue();

      final state = container.read(assistantControllerProvider);
      final text = FailureReporter.unavailableText[FailureComponent.detector];

      expect(state.phase, AssistantPhase.running);
      expect(state.issues, contains(AssistantIssue.visionModelUnavailable));
      expect(tts.spoken.where((t) => t == text), hasLength(1));
      expect(tts.spoken.join(' '), isNot(contains('model.tflite')));
      expect(container.read(failureReporterProvider).unavailable, {
        FailureComponent.detector,
      });
    },
  );

  test(
    'database open failure: issue shown, one notice, still running',
    () async {
      container = make(degraded: true);

      await container.read(assistantControllerProvider.notifier).start();
      await pumpEventQueue();

      final text = FailureReporter.unavailableText[FailureComponent.database];

      expect(
        container.read(assistantControllerProvider).phase,
        AssistantPhase.running,
      );
      expect(
        container.read(assistantControllerProvider).issues,
        contains(AssistantIssue.persistenceUnavailable),
      );
      expect(tts.spoken.where((t) => t == text), hasLength(1));
    },
  );

  test('healthy start announces no failure', () async {
    container = make();

    await container.read(assistantControllerProvider.notifier).start();
    await pumpEventQueue();

    expect(container.read(failureReporterProvider).unavailable, isEmpty);
    expect(tts.spoken, ['Asistan hazır.']);
  });
}
