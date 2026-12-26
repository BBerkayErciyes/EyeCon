import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show DeviceOrientation;

import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/model_profile.dart';
import '../../domain/ports/dev_camera_port.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/ports/signal_source_port.dart';
import '../../domain/ports/torch_port.dart';
import '../../domain/services/image_orientation.dart';
import 'jpeg_normalizer.dart';

/// Ayardaki çözünürlüğün `camera` paketi karşılığı.
ResolutionPreset resolutionFor(CapturePreset preset) {
  switch (preset) {
    case CapturePreset.medium:
      return ResolutionPreset.medium;
    case CapturePreset.high:
      return ResolutionPreset.high;
  }
}

/// `camera` paketini saran en ince katman; testlerde sahtesi kullanılır.
abstract class PhoneCameraDriver {
  /// Kamerayı açar. İzin verilmediyse açıklayıcı bir `StateError` fırlatır.
  Future<void> open();

  /// Tek bir JPEG kare çeker.
  Future<Uint8List> capture();

  Future<void> close();

  int get width;
  int get height;

  /// Kamera sensörünün doğal yönü (derece, telefonlarda genelde 90).
  int get sensorOrientation;

  /// Canlı önizleme için açık kamera denetleyicisi; kamera kapalıysa null.
  CameraController? get previewController;
}

/// Optional driver capability: put the camera in auto focus / auto exposure and
/// give it a moment to settle before a still that must be sharp (text/barcode).
abstract class FocusSettling {
  Future<void> settleFocus();
}

/// Optional driver capability: one large still for reading text. The camera is
/// left open at the large size; the caller goes back with [PhoneCameraDriver.open].
abstract class LargeStillCapture {
  Future<Uint8List> captureLarge();
}

/// Optional driver capability: the camera torch.
abstract class TorchControl {
  Future<void> setTorch(bool on);
}

/// Consecutive failed captures (while running) after which the camera counts
/// as stalled. A single failed capture stays silent.
const int kCameraStallFailures = 5;

/// No frame for this long while running also counts as stalled.
const Duration kCameraStallAfter = Duration(seconds: 10);

/// How long the camera gets to refocus before a text/barcode still.
const Duration kFocusSettleTime = Duration(milliseconds: 300);

/// Same for the large still: the camera was just opened, so focus and exposure
/// start from scratch. Start value, not measured.
const Duration kLargeStillSettleTime = Duration(milliseconds: 600);

/// 1920x1080. The 480p default leaves the letters of a label about 10 px high,
/// too small for the OCR.
const ResolutionPreset kLargeStillPreset = ResolutionPreset.veryHigh;

class CameraPackageDriver
    implements
        PhoneCameraDriver,
        FocusSettling,
        TorchControl,
        LargeStillCapture {
  final ResolutionPreset preset;

  CameraController? _controller;

  CameraPackageDriver({this.preset = ResolutionPreset.medium});

  @override
  int get width => _controller?.value.previewSize?.width.toInt() ?? 0;

  @override
  int get height => _controller?.value.previewSize?.height.toInt() ?? 0;

  @override
  CameraController? get previewController => _controller;

  int _sensorOrientation = 90;

  @override
  int get sensorOrientation => _sensorOrientation;

  @override
  Future<void> open() => _openWith(preset);

  @override
  Future<Uint8List> captureLarge() async {
    await _openWith(kLargeStillPreset);
    await Future<void>.delayed(kLargeStillSettleTime);

    return capture();
  }

  /// A controller keeps its size for life, so a new size needs a new one.
  Future<void> _openWith(ResolutionPreset preset) async {
    await close();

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

      // Uygulama dikeye kilitlidir; çekim yönü telefonun fiziksel eğimine göre
      // değil ekranla aynı (dikey) yönde sabitlenir. Böylece EXIF/piksel yönü
      // her zaman öngörülebilir olur.
      await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
      await _autoFocusAndExposure(controller);
    } on CameraException catch (error) {
      await controller.dispose();

      if (error.code.startsWith('CameraAccessDenied')) {
        throw StateError(
          'Kamera izni verilmedi. Ayarlardan EyeCon için kamera iznini açın.',
        );
      }

      rethrow;
    }

    _sensorOrientation = back.sensorOrientation;
    _controller = controller;
  }

  /// Auto focus + auto exposure, set explicitly. A device that does not support
  /// a mode keeps its default (the call is skipped, nothing fails).
  static Future<void> _autoFocusAndExposure(CameraController controller) async {
    try {
      await controller.setFocusMode(FocusMode.auto);
    } catch (_) {}

    try {
      await controller.setExposureMode(ExposureMode.auto);
    } catch (_) {}
  }

  @override
  Future<void> settleFocus() async {
    final controller = _controller;

    if (controller == null) return;

    await _autoFocusAndExposure(controller);
    await Future<void>.delayed(kFocusSettleTime);
  }

  @override
  Future<void> setTorch(bool on) async {
    final controller = _controller;

    if (controller == null) return;

    await controller.setFlashMode(on ? FlashMode.torch : FlashMode.off);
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
/// Yön: her kare, YOLO ve ML Kit'e gitmeden önce piksel olarak dik hale
/// getirilir (`jpegNormalizer`); `CameraFrame.width/height` dik karenin
/// boyutudur. Sol/sağ ayrımı kutunun görüntüdeki yatay konumundan gelir.
class PhoneCameraAdapter
    implements FrameSourcePort, SignalSourcePort, TorchPort, DevCameraPort {
  final PhoneCameraDriver _driver;
  final DateTime Function() _clock;

  final Duration framePeriod;
  final Duration ackTimeout;
  final Duration pollInterval;
  final FrameNormalizer _normalizer;
  final void Function(String message)? _log;

  /// Called once when the camera stalls ([kCameraStallFailures] failed captures
  /// in a row or no frame for [kCameraStallAfter]) and once when frames return.
  final void Function()? _onStalled;
  final void Function()? _onRecovered;

  final StreamController<CameraFrame> _frames =
      StreamController<CameraFrame>.broadcast();

  Timer? _timer;
  Completer<void> _finished = Completer<void>();

  bool _running = false;
  bool _capturing = false;

  /// The running normal capture; completes when it is over.
  Future<void> _work = Future.value();

  /// Completes when a large still is over and the camera is back at its size.
  Future<void> _large = Future.value();
  int _largeId = 0;
  int _sequence = 0;
  DateTime? _lastCaptureAt;
  DateTime? _inFlightSince;
  int? _inFlightSequence;

  int captureFailures = 0;
  int _failuresInARow = 0;
  DateTime? _lastFrameAt;
  bool _stalled = false;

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
    FrameNormalizer? normalizer,
    void Function(String message)? log,
    void Function()? onStalled,
    void Function()? onRecovered,
  }) : _driver = driver,
       _normalizer =
           normalizer ??
           jpegNormalizer(
             sensorRotation: sensorRotationToUpright(
               sensorOrientation: driver.sensorOrientation,
               deviceDegrees: 0,
             ),
           ),
       _log = log,
       _onStalled = onStalled,
       _onRecovered = onRecovered,
       _clock = clock ?? DateTime.now;

  @override
  bool get torchSupported => _driver is TorchControl;

  @override
  Future<void> setTorch(bool on) async {
    final driver = _driver;

    if (driver is TorchControl && _running) {
      await (driver as TorchControl).setTorch(on);
    }
  }

  @override
  String get label => 'Telefon kamerası';

  @override
  Stream<CameraFrame> get frames => _frames.stream;

  @override
  Future<void> get finished => _finished.future;

  @override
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
    _failuresInARow = 0;
    _lastFrameAt = _clock();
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

    // A large still in progress must not reopen the camera after this.
    await _large;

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
    final lastFrame = _lastFrameAt;

    if (lastFrame != null && now.difference(lastFrame) >= kCameraStallAfter) {
      _markStalled();
    }

    final inFlight = _inFlightSince;

    if (inFlight != null && now.difference(inFlight) < ackTimeout) return;

    final last = _lastCaptureAt;

    if (last != null && now.difference(last) < framePeriod) return;

    await (_work = _captureAndEmit());
  }

  @override
  Future<void> acknowledge(int sequence) async {
    if (sequence == _inFlightSequence) _inFlightSince = null;
  }

  /// `uxga` takes one large still ([LargeStillCapture]); the other sizes are
  /// ignored, the phone camera runs with one setting.
  @override
  Future<int?> requestCapture(CaptureResolution resolution) async {
    if (!_running) throw StateError('Telefon kamerası çalışmıyor.');

    // Text/barcode stills (svga and up) get a short refocus first; object
    // recognition (vga) does not wait.
    final driver = _driver;

    if (resolution == CaptureResolution.uxga && driver is LargeStillCapture) {
      return _captureLarge(driver as LargeStillCapture);
    }

    if (resolution.index >= CaptureResolution.svga.index &&
        driver is FocusSettling) {
      await (driver as FocusSettling).settleFocus();

      if (!_running) throw StateError('Telefon kamerası çalışmıyor.');
    }

    if (!_capturing) await (_work = _captureAndEmit());

    return null;
  }

  /// The frame carries the returned id, so a small frame is never taken for it.
  /// Throws when the still fails; the caller falls back to a small frame.
  Future<int> _captureLarge(LargeStillCapture driver) async {
    while (_capturing) {
      await Future.wait([_work, _large]);
    }

    if (!_running) throw StateError('Telefon kamerası çalışmıyor.');

    final id = _largeId = _largeId % 0xFFFF + 1;
    final done = Completer<void>();

    _capturing = true;
    _large = done.future;
    // The old controller is about to close; the preview must not draw it.
    previewController.value = null;

    try {
      final raw = await driver.captureLarge();

      if (_running) await _emit(raw, requestId: id);
      if (!_running) throw StateError('Telefon kamerası çalışmıyor.');

      return id;
    } finally {
      // Not awaited: the text is read while the camera goes back.
      unawaited(_restore(done));
    }
  }

  /// Back to the normal size. A second try covers a camera that is still busy;
  /// after that the usual stall report tells the user.
  Future<void> _restore(Completer<void> done) async {
    for (var attempt = 1; _running && attempt <= 2; attempt++) {
      try {
        await _driver.open();

        if (_running) previewController.value = _driver.previewController;
        break;
      } catch (error) {
        _log?.call('[FRAME] kamera geri açılamadı: ${error.runtimeType}');

        if (attempt == 1) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
    }

    _lastCaptureAt = _clock();
    _capturing = false;
    done.complete();
  }

  Future<void> _captureAndEmit() async {
    _capturing = true;
    _lastCaptureAt = _clock();

    try {
      final raw = await _driver.capture();

      // Çekim sürerken durdurulduysa kare artık istenmiyor.
      if (!_running) return;

      await _emit(raw);
    } catch (_) {
      // Tek bir başarısız çekim hattı durdurmamalı; sonraki tick yeniden dener.
      captureFailures++;
      _failuresInARow++;

      if (_failuresInARow >= kCameraStallFailures) _markStalled();
    } finally {
      _capturing = false;
    }
  }

  Future<void> _emit(Uint8List raw, {int? requestId}) async {
    final upright = await _normalizer(raw);

    if (!_running) return;

    final bytes = upright.bytes;
    final sequence = ++_sequence;
    final now = _clock();

    // Yön kanıtı: ilk kareler ve her 20 karede bir.
    if (sequence <= 5 || sequence % 20 == 0 || requestId != null) {
      _log?.call(
        '[FRAME] #$sequence ham=${raw.length}B exif=${upright.exifOrientation ?? '-'} '
        'sensör=${_driver.sensorOrientation}° döndürülen=${upright.rotatedBy}° '
        'dik=${upright.width}x${upright.height} önizleme=${_driver.width}x${_driver.height}',
      );
    }

    _inFlightSince = now;
    _inFlightSequence = sequence;
    _lastFrameAt = now;
    _failuresInARow = 0;

    if (_stalled) {
      _stalled = false;
      _onRecovered?.call();
    }

    _frames.add(
      CameraFrame(
        sequence: sequence,
        receivedAt: now,
        jpegBytes: bytes,
        width: upright.width > 0 ? upright.width : _driver.width,
        height: upright.height > 0 ? upright.height : _driver.height,
        requestId: requestId,
      ),
    );
  }

  void _markStalled() {
    if (_stalled) return;

    _stalled = true;
    _onStalled?.call();
  }

  Future<void> dispose() async {
    await stop();
    await _frames.close();

    previewController.dispose();
  }
}
