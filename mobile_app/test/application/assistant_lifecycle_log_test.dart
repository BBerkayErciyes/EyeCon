import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';

import '../fakes/fakes.dart';

void main() {
  late FakeTts tts;
  late FakeSignalSource source;
  late List<String> logLines;
  late ProviderContainer container;

  AssistantController controller() =>
      container.read(assistantControllerProvider.notifier);

  List<String> lifecycle() =>
      logLines.where((l) => l.startsWith('[ASSISTANT]')).toList();

  setUp(() {
    tts = FakeTts();
    source = FakeSignalSource();
    logLines = [];
    container = ProviderContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
        ttsProvider.overrideWithValue(tts),
        hapticProvider.overrideWithValue(FakeHaptic()),
        frameSourceProvider.overrideWithValue(FakeFrameSource()),
        distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
        objectDetectorProvider.overrideWithValue(
          FakeDetector()..autoResult = [],
        ),
        deviceConnectionProvider.overrideWithValue(FakeConnection()),
        signalSourceProvider.overrideWithValue(source),
        metricsLogProvider.overrideWithValue(logLines.add),
      ],
    );
  });

  tearDown(() => container.dispose());

  test('start logs basladi; user stop logs neden=user', () async {
    await controller().start();
    await pumpEventQueue();

    expect(lifecycle(), ['[ASSISTANT] basladi']);

    await controller().stop();

    expect(lifecycle(), [
      '[ASSISTANT] basladi',
      '[ASSISTANT] durdu neden=user',
    ]);
  });

  test('source finishing logs neden=sourceFinished', () async {
    await controller().start();
    tts.finishCurrent();
    source.finish();
    await pumpEventQueue();

    expect(lifecycle().last, '[ASSISTANT] durdu neden=sourceFinished');
  });

  test('failed start logs neden=error and no basladi', () async {
    source.failOnStart = StateError('secret detail');

    await controller().start();

    expect(lifecycle(), ['[ASSISTANT] durdu neden=error']);
    expect(
      logLines.where((l) => l.startsWith('[ASSISTANT]')).join(),
      isNot(contains('secret')),
    );
  });
}
