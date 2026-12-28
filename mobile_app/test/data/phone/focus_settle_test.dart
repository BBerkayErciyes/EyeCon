import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/phone/jpeg_normalizer.dart';
import 'package:mobile_app/data/phone/phone_camera_adapter.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

class _Driver implements PhoneCameraDriver, FocusSettling {
  final List<String> calls = [];

  @override
  CameraController? get previewController => null;
  @override
  int get width => 640;
  @override
  int get height => 480;
  @override
  int get sensorOrientation => 90;

  @override
  Future<void> open() async => calls.add('open');

  @override
  Future<void> settleFocus() async => calls.add('settle');

  @override
  Future<Uint8List> capture() async {
    calls.add('capture');

    return Uint8List.fromList([1]);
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
      pollInterval: const Duration(hours: 1),
      normalizer: (jpeg) async =>
          UprightJpeg(bytes: jpeg, width: 480, height: 640),
    );
    await adapter.start();
    driver.calls.clear();
  });

  tearDown(() => adapter.dispose());

  test(
    'text/barcode request (svga) lets the camera settle BEFORE the still',
    () async {
      await adapter.requestCapture(CaptureResolution.svga);

      expect(driver.calls, ['settle', 'capture']);
    },
  );

  test('large text request (uxga) settles too', () async {
    await adapter.requestCapture(CaptureResolution.uxga);

    expect(driver.calls, ['settle', 'capture']);
  });

  test('object recognition request (vga) does not wait for focus', () async {
    await adapter.requestCapture(CaptureResolution.vga);

    expect(driver.calls, ['capture']);
  });

  test('settle time is 300 ms', () {
    expect(kFocusSettleTime, const Duration(milliseconds: 300));
  });
}
