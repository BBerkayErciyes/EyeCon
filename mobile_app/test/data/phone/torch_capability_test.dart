import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/phone/jpeg_normalizer.dart';
import 'package:mobile_app/data/phone/phone_camera_adapter.dart';
import 'package:mobile_app/domain/ports/torch_port.dart';

class _Driver implements PhoneCameraDriver {
  @override
  CameraController? get previewController => null;
  @override
  int get width => 640;
  @override
  int get height => 480;
  @override
  int get sensorOrientation => 90;

  @override
  Future<void> open() async {}

  @override
  Future<Uint8List> capture() async => Uint8List.fromList([1]);

  @override
  Future<void> close() async {}
}

class _TorchDriver extends _Driver implements TorchControl {
  final List<bool> calls = [];

  @override
  Future<void> setTorch(bool on) async => calls.add(on);
}

PhoneCameraAdapter _adapter(PhoneCameraDriver driver) => PhoneCameraAdapter(
  driver: driver,
  pollInterval: const Duration(hours: 1),
  normalizer: (jpeg) async => UprightJpeg(bytes: jpeg, width: 480, height: 640),
);

void main() {
  test('the phone adapter is a TorchPort', () {
    expect(_adapter(_Driver()), isA<TorchPort>());
  });

  test(
    'a driver without a torch: not supported, setTorch does nothing',
    () async {
      final adapter = _adapter(_Driver());

      await adapter.start();

      expect(adapter.torchSupported, isFalse);
      await adapter.setTorch(true);
      await adapter.dispose();
    },
  );

  test(
    'a driver with a torch: supported and switched through the adapter',
    () async {
      final driver = _TorchDriver();
      final adapter = _adapter(driver);

      await adapter.start();

      expect(adapter.torchSupported, isTrue);

      await adapter.setTorch(true);
      await adapter.setTorch(false);

      expect(driver.calls, [true, false]);
      await adapter.dispose();
    },
  );

  test('the torch is not touched while the camera is stopped', () async {
    final driver = _TorchDriver();
    final adapter = _adapter(driver);

    await adapter.setTorch(true);

    expect(driver.calls, isEmpty);
    await adapter.dispose();
  });

  test('the real camera driver offers the torch', () {
    expect(CameraPackageDriver(), isA<TorchControl>());
  });
}
