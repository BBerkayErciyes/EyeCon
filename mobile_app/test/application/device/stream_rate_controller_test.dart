import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/dev_providers.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/application/device/stream_rate_controller.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/domain/ports/mode_ports.dart';

import '../../fakes/fakes.dart';
import '../../support/test_container.dart';

typedef _Sent = ({bool paused, int fps, int quality});

class _Control implements StreamControlPort {
  final List<_Sent> sent = [];
  bool accept = true;

  @override
  bool setStream({
    required bool paused,
    required int fpsMax,
    required int jpegQuality,
  }) {
    if (!accept) return false;
    sent.add((paused: paused, fps: fpsMax, quality: jpegQuality));

    return true;
  }
}

class _States implements StreamStatePort {
  final StreamController<DeviceStreamState> controller =
      StreamController<DeviceStreamState>.broadcast();

  @override
  Stream<DeviceStreamState> get streamStates => controller.stream;
}

class _Modes implements ModePort {
  final StreamController<ModeState> controller =
      StreamController<ModeState>.broadcast();

  @override
  ModeState state = const ModeState();

  void emit(ModeState next) {
    state = next;
    controller.add(next);
  }

  @override
  Stream<ModeState> get states => controller.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _critical = ModeState(overrideKind: ModeOverride.critical);

void main() {
  late _Control control;
  late _States states;
  late FakeConnection connection;
  late _Modes modes;
  late int requested;
  late StreamRateController controller;

  void build() {
    controller = StreamRateController(
      control: control,
      states: states,
      connection: connection,
      modes: modes,
      requestedFps: () => requested,
    );
  }

  setUp(() {
    control = _Control();
    states = _States();
    connection = FakeConnection()..state = DeviceConnectionState.listening;
    modes = _Modes();
    requested = kDefaultStreamFps;
    build();
  });

  test('default request is 15 fps', () {
    expect(kDefaultStreamFps, 15);
    expect(kStreamFpsChoices, [5, 10, 15]);
  });

  test('on connect: sent once with the quality STREAM_STATE reported', () {
    fakeAsync((async) {
      controller.start();
      connection.emit(DeviceConnectionState.connected);
      async.flushMicrotasks();
      expect(control.sent, isEmpty, reason: 'waits for STREAM_STATE');

      states.controller.add(
        const DeviceStreamState(active: true, fpsMax: 10, jpegQuality: 20),
      );
      async.flushMicrotasks();

      expect(control.sent, [(paused: false, fps: 15, quality: 20)]);

      async.elapse(const Duration(seconds: 5));
      expect(control.sent, hasLength(1), reason: 'no fallback after a send');
    });
  });

  test('no STREAM_STATE: fallback with the glasses default quality', () {
    fakeAsync((async) {
      controller.start();
      connection.emit(DeviceConnectionState.connected);
      async.elapse(kStreamStateWait - const Duration(milliseconds: 1));
      expect(control.sent, isEmpty);

      async.elapse(const Duration(milliseconds: 1));
      expect(control.sent, [
        (paused: false, fps: 15, quality: kGlassesDefaultJpegQuality),
      ]);
    });
  });

  test('already connected at start: sent like a fresh connection', () {
    fakeAsync((async) {
      connection.state = DeviceConnectionState.connected;
      controller.start();
      async.elapse(kStreamStateWait);

      expect(control.sent, hasLength(1));
    });
  });

  test('no loop: later STREAM_STATEs (thermal cap) are not answered', () {
    fakeAsync((async) {
      controller.start();
      connection.emit(DeviceConnectionState.connected);
      states.controller.add(
        const DeviceStreamState(active: true, fpsMax: 10, jpegQuality: 12),
      );
      async.flushMicrotasks();

      for (var i = 0; i < 20; i++) {
        states.controller.add(
          const DeviceStreamState(active: true, fpsMax: 5, jpegQuality: 12),
        );
        async.flushMicrotasks();
      }
      async.elapse(const Duration(minutes: 1));

      expect(control.sent, hasLength(1));
    });
  });

  test('each reconnection sends once more', () {
    fakeAsync((async) {
      controller.start();
      for (var i = 0; i < 3; i++) {
        connection.emit(DeviceConnectionState.connected);
        async.elapse(kStreamStateWait);
        connection.emit(DeviceConnectionState.listening);
        async.elapse(const Duration(seconds: 3));
      }

      expect(control.sent, hasLength(3));
    });
  });

  test('a user change is sent at once, with the last known quality', () {
    fakeAsync((async) {
      controller.start();
      connection.emit(DeviceConnectionState.connected);
      states.controller.add(
        const DeviceStreamState(active: true, fpsMax: 15, jpegQuality: 18),
      );
      async.flushMicrotasks();

      requested = 5;
      controller.requestedChanged();

      expect(control.sent.last, (paused: false, fps: 5, quality: 18));
      expect(control.sent, hasLength(2));
    });
  });

  test('a change while disconnected waits for the next connection', () {
    fakeAsync((async) {
      controller.start();
      requested = 10;
      controller.requestedChanged();
      expect(control.sent, isEmpty);

      connection.emit(DeviceConnectionState.connected);
      async.elapse(kStreamStateWait);
      expect(control.sent.single.fps, 10);
    });
  });

  test('Critical window: nothing is sent; sent once when it closes', () {
    fakeAsync((async) {
      modes.state = _critical;
      controller.start();
      connection.emit(DeviceConnectionState.connected);
      states.controller.add(
        const DeviceStreamState(active: false, fpsMax: 10, jpegQuality: 12),
      );
      async.elapse(const Duration(seconds: 5));

      requested = 5;
      controller.requestedChanged();
      async.flushMicrotasks();
      expect(control.sent, isEmpty);

      modes.emit(const ModeState());
      async.flushMicrotasks();
      expect(control.sent, [(paused: false, fps: 5, quality: 12)]);

      modes.emit(const ModeState());
      async.flushMicrotasks();
      expect(control.sent, hasLength(1));
    });
  });

  test('entering Critical after a send changes nothing', () {
    fakeAsync((async) {
      controller.start();
      connection.emit(DeviceConnectionState.connected);
      async.elapse(kStreamStateWait);
      modes.emit(_critical);
      modes.emit(const ModeState());
      async.flushMicrotasks();

      expect(control.sent, hasLength(1));
    });
  });

  test('stop: nothing is sent afterwards', () {
    fakeAsync((async) {
      controller.start();
      connection.emit(DeviceConnectionState.connected);
      unawaited(controller.stop());
      async.elapse(const Duration(seconds: 5));
      states.controller.add(
        const DeviceStreamState(active: true, fpsMax: 10, jpegQuality: 12),
      );
      async.flushMicrotasks();

      expect(control.sent, isEmpty);
    });
  });

  group('provider', () {
    test('null outside the device environment', () {
      final container = makeContainer(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
        ],
      );

      expect(container.read(streamRateControllerProvider), isNull);
    });

    test('device: a selector change reaches the glasses', () {
      fakeAsync((async) {
        connection.state = DeviceConnectionState.connected;
        final container = makeContainer(
          overrides: [
            appEnvironmentProvider.overrideWithValue(AppEnvironment.device),
            streamControlPortProvider.overrideWithValue(control),
            streamStatePortProvider.overrideWithValue(states),
            deviceConnectionProvider.overrideWithValue(connection),
            modePortProvider.overrideWithValue(modes),
          ],
        );

        container.read(streamRateControllerProvider)!.start();
        async.elapse(kStreamStateWait);
        expect(control.sent.single.fps, 15);

        container.read(requestedStreamFpsProvider.notifier).state = 10;
        async.flushMicrotasks();
        expect(control.sent.last.fps, 10);
        expect(control.sent, hasLength(2));

        container.dispose();
      });
    });
  });
}
