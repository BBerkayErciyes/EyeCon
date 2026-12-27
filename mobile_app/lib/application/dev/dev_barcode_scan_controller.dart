import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/ocr_providers.dart';
import '../../app/providers/phone_providers.dart';
import '../../app/providers/product_providers.dart';
import '../../domain/entities/camera_frame.dart';
import '../../domain/localization/app_language.dart';
import '../../domain/ports/barcode_reader_port.dart';
import '../../domain/ports/dev_camera_port.dart';
import '../assistant/assistant_controller.dart';
import '../assistant/assistant_state.dart';

/// The camera closes by itself when no barcode was read for this long.
const Duration kDevBarcodeScanLimit = Duration(seconds: 30);

/// Deadline of the product lookup (same as the production reading).
const Duration kDevBarcodeLookupLimit = Duration(seconds: 5);

enum DevBarcodeScanStatus {
  idle,

  /// Opening the camera (the platform may show the permission dialog).
  starting,
  scanning,

  /// Barcode read, camera closed, product lookup running.
  lookingUp,
  done,
  notFound,

  /// The assistant or another test uses the camera: nothing was opened.
  busy,
  cameraError,
}

class DevBarcodeScanState {
  final DevBarcodeScanStatus status;

  /// Last frame, for aiming. Memory only: never on disk or in a log.
  final CameraFrame? frame;
  final int frames;
  final BarcodeResult? barcode;

  /// What is spoken once the scan is over (also shown).
  final String? speech;

  /// Reason for [DevBarcodeScanStatus.cameraError].
  final String? message;

  const DevBarcodeScanState({
    this.status = DevBarcodeScanStatus.idle,
    this.frame,
    this.frames = 0,
    this.barcode,
    this.speech,
    this.message,
  });

  bool get isActive =>
      status == DevBarcodeScanStatus.starting ||
      status == DevBarcodeScanStatus.scanning ||
      status == DevBarcodeScanStatus.lookingUp;
}

/// Developer screen only: phone camera -> production barcode reader -> production
/// product lookup, in every environment (also with the glasses, whose frames it
/// does not use). Writes no assistant state and no history. The camera is opened
/// only by [start] and closed on the first barcode, [stop], the time limit, the
/// assistant starting, or dispose.
class DevBarcodeScanController
    extends AutoDisposeNotifier<DevBarcodeScanState> {
  static final RegExp _productBarcode = RegExp(r'^\d{6,14}$');

  late DevCameraPort _camera;
  StreamSubscription<CameraFrame>? _sub;
  Timer? _limit;
  bool _ownsCamera = false;
  bool _reading = false;

  /// Changes whenever a scan starts or ends; late results of an old one are dropped.
  int _session = 0;

  @override
  DevBarcodeScanState build() {
    ref.onDispose(() {
      _session++;
      unawaited(_closeCamera());
    });

    // Listened, not read: keeps the autoDispose camera alive. A replaced adapter
    // (capture resolution changed) is closed by its provider.
    ref.listen<DevCameraPort>(devPhoneCameraProvider, (previous, next) {
      if (previous != null) stop();
      _camera = next;
    }, fireImmediately: true);

    ref.listen<AssistantPhase>(
      assistantControllerProvider.select((s) => s.phase),
      (_, phase) {
        if (_assistantBusy(phase) && state.isActive) stop();
      },
    );

    return const DevBarcodeScanState();
  }

  static bool _assistantBusy(AssistantPhase phase) =>
      phase == AssistantPhase.starting ||
      phase == AssistantPhase.running ||
      phase == AssistantPhase.stopping;

  Future<void> start() async {
    if (state.isActive) return;

    if (_assistantBusy(ref.read(assistantControllerProvider).phase) ||
        ref.read(sharedPhoneCameraBusyProvider)() ||
        _camera.isRunning) {
      state = const DevBarcodeScanState(status: DevBarcodeScanStatus.busy);
      return;
    }

    final session = ++_session;
    final camera = _camera;

    state = const DevBarcodeScanState(status: DevBarcodeScanStatus.starting);
    _ownsCamera = true;
    _reading = false;
    _sub = camera.frames.listen((frame) => _onFrame(frame, session));

    try {
      await camera.start();
    } catch (error) {
      if (session != _session) return;

      _session++;
      await _closeCamera();
      state = DevBarcodeScanState(
        status: DevBarcodeScanStatus.cameraError,
        message: error is StateError
            ? error.message
            : 'Kamera açılamadı. Kamera iznini kontrol edin.',
      );
      return;
    }

    // Stopped or left while the camera was opening.
    if (session != _session) {
      await camera.stop();
      return;
    }

    state = const DevBarcodeScanState(status: DevBarcodeScanStatus.scanning);
    _limit = Timer(kDevBarcodeScanLimit, () => _onLimit(session));
  }

  /// Closes the camera and forgets the scan. A finished result stays shown.
  void stop() {
    if (!state.isActive) return;

    _session++;
    unawaited(_closeCamera());
    state = const DevBarcodeScanState();
  }

  void _onLimit(int session) {
    if (session != _session) return;

    final frames = state.frames;

    _session++;
    unawaited(_closeCamera());
    state = DevBarcodeScanState(
      status: DevBarcodeScanStatus.notFound,
      frames: frames,
      speech: tr('Barkod bulunamadı.', 'No barcode found.'),
    );
  }

  Future<void> _onFrame(CameraFrame frame, int session) async {
    if (session != _session || _reading) return;

    _reading = true;

    List<BarcodeResult> found;

    try {
      found = await ref.read(barcodeReaderProvider).read(frame.jpegBytes);
    } catch (_) {
      // One unreadable frame must not end the scan.
      found = const [];
    }

    if (session != _session) return;

    _reading = false;

    if (found.isEmpty) {
      state = DevBarcodeScanState(
        status: DevBarcodeScanStatus.scanning,
        frame: frame,
        frames: state.frames + 1,
      );
      unawaited(_camera.acknowledge(frame.sequence));
      return;
    }

    await _finish(found.first, frame);
  }

  Future<void> _finish(BarcodeResult barcode, CameraFrame frame) async {
    final session = ++_session;
    final frames = state.frames + 1;

    unawaited(_closeCamera());
    state = DevBarcodeScanState(
      status: DevBarcodeScanStatus.lookingUp,
      frame: frame,
      frames: frames,
      barcode: barcode,
    );

    final speech = await _speechFor(barcode);

    if (session != _session) return;

    state = DevBarcodeScanState(
      status: DevBarcodeScanStatus.done,
      frame: frame,
      frames: frames,
      barcode: barcode,
      speech: speech,
    );
  }

  Future<String> _speechFor(BarcodeResult barcode) async {
    if (barcode.format == 'qrCode' ||
        !_productBarcode.hasMatch(barcode.value)) {
      return tr(
        'Kod okundu, ürün barkodu değil.',
        'Code read, it is not a product barcode.',
      );
    }

    try {
      final speech = await ref
          .read(productLookupControllerProvider)
          .speechFor(barcode.value)
          .timeout(kDevBarcodeLookupLimit);

      return speech ??
          tr(
            'Barkod okundu. Ürün bilgisi sorgusu kapalı.',
            'Barcode read. Product lookup is off.',
          );
    } catch (_) {
      return tr(
        'Ürün bilgisi alınamadı.',
        'Could not get product information.',
      );
    }
  }

  Future<void> _closeCamera() async {
    final sub = _sub;
    final owned = _ownsCamera;

    _limit?.cancel();
    _limit = null;
    _sub = null;
    _ownsCamera = false;
    unawaited(sub?.cancel());

    if (!owned) return;

    try {
      await _camera.stop();
    } catch (_) {
      // A failed close must not break leaving the screen.
    }
  }
}

final devBarcodeScanProvider =
    AutoDisposeNotifierProvider<DevBarcodeScanController, DevBarcodeScanState>(
      DevBarcodeScanController.new,
    );
