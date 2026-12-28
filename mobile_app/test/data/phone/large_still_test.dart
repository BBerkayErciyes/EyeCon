import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/capture/capture_frame.dart';
import 'package:mobile_app/data/phone/jpeg_normalizer.dart';
import 'package:mobile_app/data/phone/phone_camera_adapter.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

class _Driver implements PhoneCameraDriver, LargeStillCapture {
  final List<String> calls = [];
  Completer<void>? smallGate;
  Completer<void>? largeGate;
  Object? failLarge;
  int failOpens = 0;

  @override
  CameraController? get previewController => null;
  @override
  int get width => 720;
  @override
  int get height => 480;
  @override
  int get sensorOrientation => 90;

  @override
  Future<void> open() async {
    calls.add('open');

    if (failOpens > 0) {
      failOpens--;
      throw StateError('busy');
    }
  }

  @override
  Future<Uint8List> capture() async {
    calls.add('small');
    await smallGate?.future;

    return Uint8List.fromList([1]);
  }

  @override
  Future<Uint8List> captureLarge() async {
    calls.add('large');
    await largeGate?.future;

    final error = failLarge;

    if (error != null) throw error;

    return Uint8List.fromList([2]);
  }

  @override
  Future<void> close() async => calls.add('close');
}

void main() {
  late _Driver driver;
  late PhoneCameraAdapter adapter;

  setUp(() async {
    driver = _Driver();
    adapter = PhoneCameraAdapter(
      driver: driver,
      framePeriod: Duration.zero,
      ackTimeout: Duration.zero,
      pollInterval: const Duration(hours: 1),
      normalizer: (jpeg) async =>
          UprightJpeg(bytes: jpeg, width: 480, height: 720),
    );
    await adapter.start();
    driver.calls.clear();
  });

  tearDown(() => adapter.dispose());

  Future<List<int>> large() async => (await captureFrame(
    adapter,
    CaptureResolution.uxga,
    timeout: const Duration(seconds: 1),
  )).jpegBytes;

  test('uxga: large still, then the camera goes back to its size', () async {
    expect(await large(), [2]);
    await pumpEventQueue();
    expect(driver.calls, ['large', 'open']);

    await adapter.tick();
    expect(driver.calls, ['large', 'open', 'small']);
  });

  test('a small capture already running is not taken for the answer', () async {
    driver.smallGate = Completer<void>();

    final tick = adapter.tick();
    final frame = large();

    await pumpEventQueue();
    expect(driver.calls, ['small'], reason: 'one capture at a time');
    driver.smallGate!.complete();

    expect(await frame, [2]);
    await tick;
  });

  test('no small capture while the camera is at the large size', () async {
    driver.largeGate = Completer<void>();

    final frame = large();

    await pumpEventQueue();
    await adapter.tick();
    expect(driver.calls, ['large']);
    driver.largeGate!.complete();
    await frame;
  });

  test('failed still: error for the fallback, camera is back', () async {
    driver.failLarge = StateError('x');

    await expectLater(large(), throwsStateError);
    await pumpEventQueue();
    expect(driver.calls, ['large', 'open']);

    await adapter.tick();
    expect(driver.calls.last, 'small');
  });

  test('reopening is tried a second time', () async {
    driver.failOpens = 1;
    await large();
    await Future<void>.delayed(const Duration(milliseconds: 600));

    expect(driver.calls, ['large', 'open', 'open']);
  });

  test('stop during the still: closed last, never reopened', () async {
    driver.largeGate = Completer<void>();

    final frame = large();
    final failed = expectLater(frame, throwsStateError);

    await pumpEventQueue();

    final stop = adapter.stop();

    await pumpEventQueue();
    expect(driver.calls, ['large']);
    driver.largeGate!.complete();
    await stop;
    await failed;

    expect(driver.calls, ['large', 'close']);
  });
}
