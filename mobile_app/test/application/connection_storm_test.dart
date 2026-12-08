import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/application/assistant/connection_announcer.dart';
import 'package:mobile_app/application/sos/sos_controller.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

import '../fakes/fakes.dart';
import '../support/test_container.dart';

/// Speaks instantly so announcements never wait for a fake utterance.
class _InstantTts extends FakeTts {
  @override
  Future<void> speak(String text) {
    spoken.add(text);

    return Future<void>.value();
  }
}

class _Harness {
  final FakeTts tts;
  final connection = FakeConnection();
  final source = FakeSignalSource();
  late final ProviderContainer container;
  late final AnnouncementQueue queue;

  _Harness(
    DeviceConnectionState initial,
    DateTime Function() clock, {
    required this.tts,
  }) {
    connection.state = initial;
    queue = AnnouncementQueue(tts: tts, clock: clock, log: (_) {});
    container = makeContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(AppEnvironment.device),
        ttsProvider.overrideWithValue(tts),
        objectDetectorProvider.overrideWithValue(FakeDetector()),
        deviceConnectionProvider.overrideWithValue(connection),
        signalSourceProvider.overrideWithValue(source),
        metricsLogProvider.overrideWithValue((_) {}),
        diagnosticsClockProvider.overrideWithValue(clock),
        announcementQueueProvider.overrideWithValue(queue),
      ],
    );
  }

  AssistantController get assistant =>
      container.read(assistantControllerProvider.notifier);

  AssistantState get state => container.read(assistantControllerProvider);

  int count(String text) => tts.spoken.where((t) => t == text).length;
}

/// SOS_ACK fails while the link is not connected (as on a real dropped link).
class _DroppingDevice extends FakeDeviceEvents {
  final FakeConnection link;
  int ackAttempts = 0;

  _DroppingDevice(this.link);

  @override
  Future<void> ackSos(SosOutcome outcome) async {
    ackAttempts++;

    if (link.state != DeviceConnectionState.connected) {
      throw StateError('not connected');
    }

    await super.ackSos(outcome);
  }
}

/// B) Connection storm and Start/Stop lifecycle on fake time (no real clock).
void main() {
  const dropped =
      'Gözlük bağlantısı koptu. Engel titreşimi gözlükte çalışmaya devam ediyor.';
  const connected = 'Gözlük bağlandı.';

  void run(
    DeviceConnectionState initial,
    void Function(_Harness h, FakeAsync async) body, {
    FakeTts? tts,
  }) {
    fakeAsync((async) {
      final base = DateTime(2026, 11, 18, 12);
      final h = _Harness(
        initial,
        () => base.add(async.elapsed),
        tts: tts ?? _InstantTts(),
      );

      unawaited(h.assistant.start());
      async.flushMicrotasks();

      body(h, async);
    });
  }

  int cycle(_Harness h, FakeAsync async, int maxPending) {
    h.connection.emit(DeviceConnectionState.listening);
    async.flushMicrotasks();

    var max = maxPending < h.queue.pendingCount
        ? h.queue.pendingCount
        : maxPending;

    async.elapse(const Duration(milliseconds: 3500));
    h.connection.emit(DeviceConnectionState.connected);
    async.flushMicrotasks();

    max = max < h.queue.pendingCount ? h.queue.pendingCount : max;
    async.elapse(const Duration(milliseconds: 4000));

    return max;
  }

  test('40 connect/drop cycles in 5 min: bounded, one "kararsız", one '
      '"bağlandı" after 30 s steady', () {
    run(DeviceConnectionState.connected, (h, async) {
      var maxPending = 0;

      for (var i = 0; i < 40; i++) {
        maxPending = cycle(h, async, maxPending);
      }

      expect(async.elapsed, greaterThanOrEqualTo(const Duration(minutes: 5)));
      expect(h.count(kGlassesUnstableText), 1);
      // Only the drops before the limit are spoken (<= kFlapMaxDrops).
      expect(h.count(dropped), lessThanOrEqualTo(kFlapMaxDrops));
      expect(h.count(connected), lessThanOrEqualTo(kFlapMaxDrops));
      expect(maxPending, lessThanOrEqualTo(3));

      // The link is connected now: 25 s of steady connection say nothing...
      final before = h.count(connected);

      async.elapse(const Duration(seconds: 25));

      expect(h.count(connected), before);

      // ...and the 30th second says "bağlandı" exactly once.
      async.elapse(const Duration(seconds: 10));

      expect(h.count(connected), before + 1);

      async.elapse(const Duration(minutes: 2));

      expect(h.count(connected), before + 1);
      expect(h.count(kGlassesUnstableText), 1);
    });
  });

  test('storm with a stuck speech engine: the queue length stays bounded', () {
    run(DeviceConnectionState.connected, tts: FakeTts(), (h, async) {
      var maxPending = 0;

      for (var i = 0; i < 40; i++) {
        maxPending = cycle(h, async, maxPending);
      }

      expect(maxPending, lessThanOrEqualTo(6));
    });
  });

  test('Start -> Stop -> Start x10: nothing is left from finished rounds', () {
    run(DeviceConnectionState.listening, (h, async) {
      for (var i = 0; i < 10; i++) {
        async.elapse(const Duration(seconds: 5));
        unawaited(h.assistant.stop());
        async.flushMicrotasks();

        // Events after Stop reach nobody; the old round's watch is gone.
        expect(h.connection.controller.hasListener, isFalse);

        h.connection.emit(DeviceConnectionState.connected);
        h.connection.emit(DeviceConnectionState.listening);
        async.flushMicrotasks();
        async.elapse(const Duration(minutes: 1));

        expect(h.count(kGlassesUnreachableText), 0);
        expect(h.count(connected), 0);
        expect(h.count(dropped), 0);

        unawaited(h.assistant.start());
        async.flushMicrotasks();
      }

      // The last round is a normal one: exactly one notice after 20 s.
      async.elapse(kGlassesConnectGiveUpAfter);

      expect(h.count(kGlassesUnreachableText), 1);
    });
  });

  test('Stop cancels the 20 s "bağlanılamadı" watch', () {
    run(DeviceConnectionState.listening, (h, async) {
      async.elapse(const Duration(seconds: 19));
      unawaited(h.assistant.stop());
      async.flushMicrotasks();
      async.elapse(const Duration(minutes: 5));

      expect(h.count(kGlassesUnreachableText), 0);
      expect(h.state.glassesUnreachable, isFalse);
    });
  });

  group('SOS_EVENT during connect/drop', () {
    late _DroppingDevice device;
    late FakeConnection link;
    late FakeEmergencyCall call;
    late _InstantTts tts;
    late AnnouncementQueue queue;
    late SosController sos;

    setUp(() {
      link = FakeConnection();
      device = _DroppingDevice(link);
      call = FakeEmergencyCall();
      tts = _InstantTts();
      queue = AnnouncementQueue(tts: tts, log: (_) {});
      sos = SosController(
        events: device.sosEvents,
        device: device,
        call: call,
        settings: InMemorySettingsRepository(
          UserSettings(
            emergencyName: 'Ayşe',
            emergencyNumber: '+905551112233',
            emergencyVerifiedAt: DateTime(2026, 1, 1),
          ),
        ),
        announcements: queue,
        connection: link,
      )..start();
    });

    tearDown(() async {
      await sos.stop();
      await queue.dispose();
    });

    test(
      'SOS while dropped: the call is placed and the user is told; the '
      'retransmission after reconnect gets the ACK, no second call',
      () async {
        link.emit(DeviceConnectionState.listening);
        await pumpEventQueue();

        device.sos();
        await pumpEventQueue();

        // The ACK could not leave (link down) but the SOS is not silent.
        expect(device.ackAttempts, 1);
        expect(device.acks, isEmpty);
        expect(call.calls, hasLength(1));
        expect(tts.spoken, contains('Arama başlatıldı.'));

        link.emit(DeviceConnectionState.connected);
        await pumpEventQueue();

        device.sos(1);
        await pumpEventQueue();

        expect(device.acks, [SosOutcome.callPlaced]);
        expect(call.calls, hasLength(1));
      },
    );

    test(
      'SOS while connected, then a drop: ACK was already sent once',
      () async {
        link.emit(DeviceConnectionState.connected);
        await pumpEventQueue();

        device.sos();
        await pumpEventQueue();
        link.emit(DeviceConnectionState.listening);
        await pumpEventQueue();

        expect(device.acks, [SosOutcome.callPlaced]);
        expect(call.calls, hasLength(1));
      },
    );

    test('failed call during a drop still ends in a spoken failure', () async {
      call.result = SosOutcome.failed;
      link.emit(DeviceConnectionState.listening);
      await pumpEventQueue();

      device.sos();
      await pumpEventQueue();

      expect(tts.spoken, contains('SOS. Arama başlatılamadı.'));

      link.emit(DeviceConnectionState.connected);
      await pumpEventQueue();
      device.sos(1);
      await pumpEventQueue();

      expect(device.acks, [SosOutcome.failed]);
    });
  });
}
