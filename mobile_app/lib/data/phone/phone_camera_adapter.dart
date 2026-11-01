import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';

import '../../domain/entities/camera_frame.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/ports/signal_source_port.dart';

/// `camera` paketini saran en ince katman; testlerde sahtesi kullanılır.
abstract class PhoneCameraDriver {
  /// Kamerayı açar. İzin verilmediyse açıklayıcı bir `StateError` fırlatır.
  Future<void> open();

  /// Tek bir JPEG kare çeker.
  Future<Uint8List> capture();

  Future<void> close();

  int get width;
  int get height;

  /// Canlı önizleme için açık kamera denetleyicisi; kamera kapalıysa null.
  CameraController? get previewController;
}

class CameraPackageDriver implements PhoneCameraDriver {
  final ResolutionPreset preset;

  CameraController? _controller;

  CameraPackageDriver({this.preset = ResolutionPreset.medium});

  @override
  int get width => _controller?.value.previewSize?.width.toInt() ?? 0;

  @override
  int get height => _controller?.value.previewSize?.height.toInt() ?? 0;

  @override
  CameraController? get previewController => _controller;

  @override
  Future<void> open() async {
    final cameras = await availableCameras();

    if (cameras.isEmpty) {
      throw StateError('Telefonda kamera bulunamadı.');
    }

    final back = cameras.firstWhere(
      (camera) => camera.lensDirection == CameraLensDirection.back,
      orElse: () => cameras.first,
    );

    final controller = CameraController(
      back,
      preset,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );

    try {
      await controller.initialize();
      await controller.setFlashMode(FlashMode.off);
    } on CameraException catch (error) {
      await controller.dispose();

      if (error.code.startsWith('CameraAccessDenied')) {
        throw StateError(
          'Kamera izni verilmedi. Ayarlardan EyeCon için kamera iznini açın.',
        );
      }

      rethrow;
    }

    _controller = controller;
  }

  @override
  Future<Uint8List> capture() async {
    final controller = _controller;

    if (controller == null) throw StateError('Kamera açık değil.');

    final file = await controller.takePicture();

    return file.readAsBytes();
  }

  @override
  Future<void> close() async {
    final controller = _controller;

    _controller = null;

    await controller?.dispose();
  }
}

/// Telefonun arka kamerasından saniyede ~1-2 kare alıp pipeline'a besleyen
/// `FrameSourcePort`. ESP32 firmware'inin kurallarını taklit eder: aynı anda tek
/// kare uçuşta (onay veya zaman aşımı beklenir), kareler arası en az
/// `framePeriod`. Aynı sınıf, yakalama döngüsünü başlatıp durdurmak için
/// `SignalSourcePort` olarak da kullanılır.
///
/// Not: Görüntü yönü doğrulanmadı. Sol/sağ ayrımı kutunun görüntüdeki yatay
/// konumundan geldiği için telefon, kameranın doğal (yatay) yönünde tutulmalıdır.
class PhoneCameraAdapter implements FrameSourcePort, SignalSourcePort {
  final PhoneCameraDriver _driver;
  final DateTime Function() _clock;

  final Duration framePeriod;
  final Duration ackTimeout;
  final Duration pollInterval;

  final StreamController<CameraFrame> _frames =
      StreamController<CameraFrame>.broadcast();

  Timer? _timer;
  Completer<void> _finished = Completer<void>();

  bool _running = false;
  bool _capturing = false;
  int _sequence = 0;
  DateTime? _lastCaptureAt;
  DateTime? _inFlightSince;
  int? _inFlightSequence;

  int captureFailures = 0;

  /// Kamera açıkken denetleyiciyi, kapalıyken null verir; arayüz canlı
  /// önizleme için dinler.
  final ValueNotifier<CameraController?> previewController =
      ValueNotifier<CameraController?>(null);

  PhoneCameraAdapter({
    required PhoneCameraDriver driver,
    this.framePeriod = const Duration(milliseconds: 600),
    this.ackTimeout = const Duration(seconds: 2),
    this.pollInterval = const Duration(milliseconds: 100),
    DateTime Function()? clock,
  })  : _driver = driver,
        _clock = clock ?? DateTime.now;

  @override
  String get label => 'Telefon kamerası';

  @override
  Stream<CameraFrame> get frames => _frames.stream;

  @override
  Future<void> get finished => _finished.future;

  bool get isRunning => _running;

  @override
  Future<void> start() async {
    if (_running) return;

    await _driver.open();

    previewController.value = _driver.previewController;
    _running = true;
    _sequence = 0;
    _lastCaptureAt = null;
    _inFlightSince = null;
    _inFlightSequence = null;
    _finished = Completer<void>();
    _timer = Timer.periodic(pollInterval, (_) => unawaited(tick()));
  }

  @override
  Future<void> stop() async {
    if (!_running) return;

    _running = false;
    _timer?.cancel();
    _timer = null;

    // Arayüz, kapanmakta olan denetleyiciyi çizmeye devam etmesin.
    previewController.value = null;

    try {
      await _driver.close();
    } finally {
      if (!_finished.isCompleted) _finished.complete();
    }
  }

  /// Yakalama kararını verir; zamanlayıcı çağırır, testlerde elle de çağrılır.
  Future<void> tick() async {
    if (!_running || _capturing) return;

    final now = _clock();
    final inFlight = _inFlightSince;

    if (inFlight != null && now.difference(inFlight) < ackTimeout) return;

    final last = _lastCaptureAt;

    if (last != null && now.difference(last) < framePeriod) return;

    await _captureAndEmit();
  }

  @override
  Future<void> acknowledge(int sequence) async {
    if (sequence == _inFlightSequence) _inFlightSince = null;
  }

  /// Çözünürlük yok sayılır; telefon kamerası tek ayarla çalışır.
  @override
  Future<int?> requestCapture(CaptureResolution resolution) async {
    if (!_running) throw StateError('Telefon kamerası çalışmıyor.');

    if (!_capturing) await _captureAndEmit();

    return null;
  }

  Future<void> _captureAndEmit() async {
    _capturing = true;
    _lastCaptureAt = _clock();

    try {
      final bytes = await _driver.capture();

      // Çekim sürerken durdurulduysa kare artık istenmiyor.
      if (!_running) return;

      final sequence = ++_sequence;
      final now = _clock();

      _inFlightSince = now;
      _inFlightSequence = sequence;

      _frames.add(
        CameraFrame(
          sequence: sequence,
          receivedAt: now,
          jpegBytes: bytes,
          width: _driver.width,
          height: _driver.height,
        ),
      );
    } catch (_) {
      // Tek bir başarısız çekim hattı durdurmamalı; sonraki tick yeniden dener.
      captureFailures++;
    } finally {
      _capturing = false;
    }
  }

  Future<void> dispose() async {
    await stop();
    await _frames.close();

    previewController.dispose();
  }
}
