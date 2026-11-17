import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/resilience/failure_reporter.dart';
import 'package:mobile_app/data/phone/jpeg_normalizer.dart';
import 'package:mobile_app/data/phone/phone_camera_adapter.dart';
import 'package:mobile_app/domain/entities/announcement.dart';
import 'package:mobile_app/domain/entities/failure.dart';

class _Driver implements PhoneCameraDriver {
  bool failCapture = false;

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
  Future<Uint8List> capture() async {
    if (failCapture) throw StateError('çekim hatası');

    return Uint8List.fromList([1]);
  }

  @override
  Future<void> close() async {}
}

void main() {
  late DateTime now;
  late _Driver driver;
  late PhoneCameraAdapter adapter;
  late int stalled;
  late int recovered;

  setUp(() {
    now = DateTime(2026, 11, 17, 12);
    driver = _Driver();
    stalled = 0;
    recovered = 0;
    adapter = PhoneCameraAdapter(
      driver: driver,
      clock: () => now,
      framePeriod: Duration.zero,
      ackTimeout: const Duration(seconds: 2),
      pollInterval: const Duration(hours: 1),
      normalizer: (raw) async =>
          UprightJpeg(bytes: raw, width: 480, height: 640, rotatedBy: 0),
      onStalled: () => stalled++,
      onRecovered: () => recovered++,
    );
  });

  tearDown(() => adapter.dispose());

  Future<void> tickAfter(Duration elapsed) async {
    now = now.add(elapsed);
    await adapter.tick();
    await pumpEventQueue();
  }

  group('kamera donması', () {
    test('tek veya 4 ardışık çekim hatası sessiz kalır', () async {
      await adapter.start();
      driver.failCapture = true;

      for (var i = 0; i < kCameraStallFailures - 1; i++) {
        await tickAfter(const Duration(milliseconds: 100));
      }

      expect(stalled, 0);
      expect(adapter.captureFailures, kCameraStallFailures - 1);
    });

    test('5 ardışık çekim hatasında BİR kez bildirilir', () async {
      await adapter.start();
      driver.failCapture = true;

      for (var i = 0; i < kCameraStallFailures + 3; i++) {
        await tickAfter(const Duration(milliseconds: 100));
      }

      expect(stalled, 1);
    });

    test('araya giren başarılı kare ardışık sayacı sıfırlar', () async {
      await adapter.start();

      for (var round = 0; round < 3; round++) {
        driver.failCapture = true;

        for (var i = 0; i < kCameraStallFailures - 1; i++) {
          await tickAfter(const Duration(milliseconds: 100));
        }

        driver.failCapture = false;
        await tickAfter(const Duration(milliseconds: 100));
        adapter.acknowledge(round + 1);
      }

      expect(stalled, 0);
    });

    test('10 sn kare gelmezse bildirilir; öncesinde değil', () async {
      await adapter.start();
      driver.failCapture = true;

      // Failures are spread out so the failure count alone never reaches 5.
      await tickAfter(kCameraStallAfter - const Duration(seconds: 1));

      expect(stalled, 0);

      await tickAfter(const Duration(seconds: 1));

      expect(stalled, 1);
    });

    test('kareler dönünce bir kez "tekrar çalışıyor"', () async {
      await adapter.start();
      driver.failCapture = true;

      for (var i = 0; i < kCameraStallFailures; i++) {
        await tickAfter(const Duration(milliseconds: 100));
      }

      expect(stalled, 1);
      expect(recovered, 0);

      driver.failCapture = false;
      await tickAfter(const Duration(milliseconds: 100));

      expect(recovered, 1);

      await tickAfter(const Duration(seconds: 3));

      expect(recovered, 1);
      expect(stalled, 1);
    });

    test('sağlıklı kamera hiç bildirmez', () async {
      await adapter.start();

      for (var i = 0; i < 30; i++) {
        await tickAfter(const Duration(seconds: 1));
        adapter.acknowledge(i + 1);
      }

      expect(stalled, 0);
      expect(recovered, 0);
    });
  });

  group('FailureReporter camera metni', () {
    test('donunca "Kamera görüntüsü alınamıyor." bir kez; dönünce bir kez', () {
      final said = <Announcement>[];
      final reporter = FailureReporter(announce: said.add);

      for (var i = 0; i < 3; i++) {
        reporter.report(
          FailureComponent.camera,
          FailureKind.componentUnavailable,
        );
      }

      reporter.recovered(FailureComponent.camera);
      reporter.recovered(FailureComponent.camera);

      expect(said.map((a) => a.text), [
        'Kamera görüntüsü alınamıyor.',
        'Kamera tekrar çalışıyor.',
      ]);
    });
  });
}
