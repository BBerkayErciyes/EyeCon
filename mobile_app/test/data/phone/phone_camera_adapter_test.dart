import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/phone/jpeg_normalizer.dart';
import 'package:mobile_app/data/phone/phone_camera_adapter.dart';
import 'package:mobile_app/domain/entities/camera_frame.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

class _FakeDriver implements PhoneCameraDriver {
  int openCount = 0;
  int closeCount = 0;
  int captureCount = 0;

  Object? failOpen;
  bool failCapture = false;

  /// Doluysa `capture` bu tamamlanana kadar bekler.
  Completer<void>? gate;

  @override
  CameraController? get previewController => null;

  @override
  int get width => 640;

  @override
  int get height => 480;

  @override
  int get sensorOrientation => 90;

  @override
  Future<void> open() async {
    openCount++;

    final error = failOpen;

    if (error != null) throw error;
  }

  @override
  Future<Uint8List> capture() async {
    captureCount++;

    await gate?.future;

    if (failCapture) throw StateError('çekim hatası');

    return Uint8List.fromList([captureCount]);
  }

  @override
  Future<void> close() async => closeCount++;
}

void main() {
  var now = DateTime(2026, 1, 1, 12);
  late _FakeDriver driver;
  late PhoneCameraAdapter adapter;
  late List<CameraFrame> frames;

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    driver = _FakeDriver();
    adapter = PhoneCameraAdapter(
      driver: driver,
      clock: () => now,
      framePeriod: const Duration(milliseconds: 600),
      ackTimeout: const Duration(seconds: 2),
      // Gerçek zamanlayıcı testte tetiklenmesin; tick() elle çağrılır.
      pollInterval: const Duration(hours: 1),
    );
    frames = [];

    adapter.frames.listen(frames.add);
  });

  tearDown(() => adapter.dispose());

  Future<void> tickAfter(Duration elapsed) async {
    now = now.add(elapsed);
    await adapter.tick();
    await pumpEventQueue();
  }

  test('kare dik hale getirilir: bayt, boyut ve [FRAME] günlüğü', () async {
    final upright = Uint8List.fromList([9, 9, 9]);
    final logs = <String>[];
    final other = PhoneCameraAdapter(
      driver: driver,
      clock: () => now,
      pollInterval: const Duration(hours: 1),
      log: logs.add,
      normalizer: (raw) async => UprightJpeg(
        bytes: upright,
        width: 480,
        height: 640,
        rotatedBy: 90,
        exifOrientation: 6,
      ),
    );
    final got = <CameraFrame>[];

    other.frames.listen(got.add);
    await other.start();
    await other.tick();
    await pumpEventQueue();

    expect(got.single.jpegBytes, upright);
    expect((got.single.width, got.single.height), (480, 640));
    expect(logs.single, contains('exif=6'));
    expect(logs.single, contains('döndürülen=90°'));
    expect(logs.single, contains('dik=480x640'));

    await other.dispose();
  });

  test('normalizer boyut bilmiyorsa (0) sürücü boyutuna düşülür', () async {
    await adapter.start();
    await tickAfter(Duration.zero);

    expect((frames.single.width, frames.single.height), (640, 480));
  });

  test('start kamerayı açar; ilk tick bir kare üretir', () async {
    await adapter.start();

    expect(driver.openCount, 1);

    await tickAfter(Duration.zero);

    expect(frames, hasLength(1));
    expect(frames.single.sequence, 1);
    expect(frames.single.jpegBytes, [1]);
    expect(frames.single.receivedAt, now);
    expect(frames.single.width, 640);
    expect(frames.single.height, 480);
  });

  test('çalışmıyorken tick kare üretmez', () async {
    await tickAfter(const Duration(seconds: 5));

    expect(frames, isEmpty);
    expect(driver.captureCount, 0);
  });

  test(
    'geri basınç: onay gelmeden yeni kare çekilmez, onayla çekilir',
    () async {
      await adapter.start();
      await tickAfter(Duration.zero);

      await tickAfter(const Duration(milliseconds: 700));
      expect(frames, hasLength(1));

      await adapter.acknowledge(1);
      await tickAfter(Duration.zero);

      expect(frames, hasLength(2));
      expect(frames.last.sequence, 2);
    },
  );

  test('onay gelse bile kare aralığı dolmadan yeni kare çekilmez', () async {
    await adapter.start();
    await tickAfter(Duration.zero);
    await adapter.acknowledge(1);

    await tickAfter(const Duration(milliseconds: 300));
    expect(frames, hasLength(1));

    await tickAfter(const Duration(milliseconds: 300));
    expect(frames, hasLength(2));
  });

  test('onay hiç gelmezse zaman aşımından sonra devam eder', () async {
    await adapter.start();
    await tickAfter(Duration.zero);

    await tickAfter(const Duration(milliseconds: 1900));
    expect(frames, hasLength(1));

    await tickAfter(const Duration(milliseconds: 200));
    expect(frames, hasLength(2));
  });

  test(
    'yanlış sıra numarasının onayı uçuştaki kareyi serbest bırakmaz',
    () async {
      await adapter.start();
      await tickAfter(Duration.zero);

      await adapter.acknowledge(99);
      await tickAfter(const Duration(milliseconds: 700));

      expect(frames, hasLength(1));
    },
  );

  test('requestCapture uçuşta kare olsa da anında kare üretir', () async {
    await adapter.start();
    await tickAfter(Duration.zero);

    await adapter.requestCapture(CaptureResolution.svga);
    await pumpEventQueue();

    expect(frames, hasLength(2));
  });

  test('requestCapture çalışmıyorken hata verir', () async {
    await expectLater(
      adapter.requestCapture(CaptureResolution.vga),
      throwsStateError,
    );
  });

  test('çekim hatası sayılır ama döngüyü durdurmaz', () async {
    await adapter.start();

    driver.failCapture = true;
    await tickAfter(Duration.zero);

    expect(adapter.captureFailures, 1);
    expect(frames, isEmpty);

    driver.failCapture = false;
    await tickAfter(const Duration(milliseconds: 700));

    expect(frames, hasLength(1));
    expect(adapter.isRunning, isTrue);
  });

  test('kamera açılamazsa start hata verir ve çalışır duruma geçmez', () async {
    driver.failOpen = StateError('Kamera izni verilmedi.');

    await expectLater(adapter.start(), throwsStateError);

    expect(adapter.isRunning, isFalse);
  });

  test(
    'stop kamerayı kapatır, finished tamamlanır, yeniden başlatılabilir',
    () async {
      await adapter.start();
      await tickAfter(Duration.zero);

      await adapter.stop();
      await adapter.finished;

      expect(driver.closeCount, 1);
      expect(adapter.isRunning, isFalse);

      await tickAfter(const Duration(seconds: 5));
      expect(frames, hasLength(1));

      await adapter.start();
      await tickAfter(Duration.zero);

      expect(driver.openCount, 2);
      expect(frames.last.sequence, 1);
    },
  );

  test('çekim sürerken durdurulursa kare yayınlanmaz', () async {
    await adapter.start();

    driver.gate = Completer<void>();

    final pending = adapter.tick();

    await adapter.stop();
    driver.gate!.complete();
    await pending;
    await pumpEventQueue();

    expect(frames, isEmpty);
  });
}
