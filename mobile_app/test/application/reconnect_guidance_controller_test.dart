import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/device_ui_providers.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/connection_announcer.dart';
import 'package:mobile_app/application/assistant/reconnect_guidance.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

import '../fakes/fakes.dart';
import '../support/test_container.dart';

class _InstantTts extends FakeTts {
  @override
  Future<void> speak(String text) {
    spoken.add(text);

    return Future<void>.value();
  }
}

class _Harness {
  final tts = _InstantTts();
  final connection = FakeConnection();
  final source = FakeSignalSource();
  final streak = StreamController<int>.broadcast();
  DateTime now = DateTime(2026, 5, 1, 12);
  late final ProviderContainer container;

  _Harness(AppEnvironment environment) {
    connection.state = DeviceConnectionState.listening;

    DateTime clock() => now;

    container = makeContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(environment),
        ttsProvider.overrideWithValue(tts),
        objectDetectorProvider.overrideWithValue(FakeDetector()),
        deviceConnectionProvider.overrideWithValue(connection),
        signalSourceProvider.overrideWithValue(source),
        deviceJoinFailureStreakProvider.overrideWithValue(
          environment == AppEnvironment.device ? streak.stream : null,
        ),
        metricsLogProvider.overrideWithValue((_) {}),
        diagnosticsClockProvider.overrideWithValue(clock),
        announcementQueueProvider.overrideWithValue(
          AnnouncementQueue(tts: tts, clock: clock, log: (_) {}),
        ),
      ],
    );
  }

  AssistantController get assistant =>
      container.read(assistantControllerProvider.notifier);

  int count(String text) => tts.spoken.where((t) => t == text).length;
}

void main() {
  void run(
    AppEnvironment environment,
    void Function(_Harness h, FakeAsync async) body,
  ) {
    fakeAsync((async) {
      final h = _Harness(environment);

      unawaited(h.assistant.start());
      async.flushMicrotasks();

      body(h, async);
    });
  }

  test('2 failed attempts: the guidance is spoken, once, with no duplicate '
      'never-connected sentence', () {
    run(AppEnvironment.device, (h, async) {
      h.streak.add(1);
      async.flushMicrotasks();
      expect(h.count(kReconnectGuidanceText), 0);

      h.streak.add(2);
      async.flushMicrotasks();
      async.elapse(kGlassesConnectGiveUpAfter);

      expect(h.count(kReconnectGuidanceText), 1);
      expect(
        h.count(kGlassesUnreachableText),
        0,
        reason: 'the guidance already told the user',
      );
    });
  });

  test('repeats every 60 s, at most 5 times, then silent', () {
    run(AppEnvironment.device, (h, async) {
      h.streak.add(2);
      async.flushMicrotasks();

      for (var i = 0; i < 12; i++) {
        h.now = h.now.add(const Duration(seconds: 60));
        async.elapse(const Duration(seconds: 60));
      }

      expect(h.count(kReconnectGuidanceText), 6, reason: 'first + 5 repeats');
    });
  });

  test('connecting stops the repeats and "Gözlük bağlandı." is spoken', () {
    run(AppEnvironment.device, (h, async) {
      h.streak.add(2);
      async.flushMicrotasks();

      h.connection.emit(DeviceConnectionState.connected);
      h.streak.add(0);
      async.flushMicrotasks();
      async.elapse(const Duration(minutes: 10));

      expect(h.count(kGlassesFirstConnectedText), 1);
      expect(h.count(kReconnectGuidanceText), 1);
    });
  });

  test('stopping the assistant cancels pending repeats', () {
    run(AppEnvironment.device, (h, async) {
      h.streak.add(2);
      async.flushMicrotasks();

      unawaited(h.assistant.stop());
      async.flushMicrotasks();
      async.elapse(const Duration(minutes: 10));

      expect(h.count(kReconnectGuidanceText), 1);
    });
  });

  test('phone and mock environments never speak the guidance', () {
    for (final environment in [AppEnvironment.phone, AppEnvironment.mock]) {
      run(environment, (h, async) {
        h.streak.add(2);
        async.flushMicrotasks();
        async.elapse(const Duration(minutes: 5));

        expect(h.count(kReconnectGuidanceText), 0, reason: environment.name);
      });
    }
  });
}
