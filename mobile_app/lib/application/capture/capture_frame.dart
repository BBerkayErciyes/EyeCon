import 'dart:async';

import '../../domain/entities/camera_frame.dart';
import '../../domain/ports/device_ports.dart';

/// Frame wait timeout of the object recognition flow (SRS UC-03 alt flow 2a).
/// Aligned with the SRS 2 s transfer target; NOT measured on hardware yet.
const Duration kAppCaptureTimeout = Duration(seconds: 2);

/// Frame wait timeout of the text/barcode reading flow (UC-04). Kept at the
/// previous 4 s; independent of [kAppCaptureTimeout].
const Duration kTextCaptureTimeout = Duration(seconds: 4);

/// SRS'in tek yakalama aktarımı hedefi (`docs/srs_v1_1_notes.md`).
const Duration kSrsCaptureTarget = Duration(seconds: 2);

/// Salt gözlem kancası (geliştirici ekranı): her yakalamanın süresi ve zaman aşımı
/// olup olmadığı. Davranışı etkilemez; null ise hiçbir şey yapılmaz.
void Function(Duration elapsed, bool timedOut)? captureObserver;

/// The analysis a captured frame is sent into.
enum CaptureMode {
  /// Text reading (OCR; the same frame is first checked for a barcode).
  text,

  /// Guided barcode scan.
  barcode,

  /// Object recognition.
  object,
}

/// Developer-mode observation hook: every frame [captureFrame] hands to an analysis that
/// named its [CaptureMode]. Installed only while developer mode is on
/// (`LastCaptureController`); kept in memory there, never logged or written to disk.
void Function(CameraFrame frame, CaptureMode mode)? capturedFrameObserver;

/// İstenen tek kareyi yakalar.
///
/// Kaynak istek kimliği döndürüyorsa (gözlük, protokol v2) yalnızca o kimliği
/// taşıyan kare kabul edilir; böylece Full modda akan bir kare yanlışlıkla
/// OCR/tanıma girdisi olmaz. Kimlik kullanmayan kaynaklarda (telefon kamerası,
/// mock) istekten sonra gelen ilk kare alınır.
///
/// Kare isteğin cevabı dönmeden de gelebileceğinden dinleme istekten ÖNCE
/// başlar ve erken kareler saklanır. Süre dolarsa `TimeoutException`, istek
/// hata verirse o hata fırlatılır.
Future<CameraFrame> captureFrame(
  FrameSourcePort source,
  CaptureResolution resolution, {
  required Duration timeout,
  CaptureMode? mode,
}) async {
  final completer = Completer<CameraFrame>();
  final early = <CameraFrame>[];
  final watch = Stopwatch()..start();

  int? wanted;
  var requested = false;

  bool matches(CameraFrame frame) =>
      wanted == null || frame.requestId == wanted;

  final subscription = source.frames.listen((frame) {
    if (completer.isCompleted) return;

    if (!requested) {
      early.add(frame);
    } else if (matches(frame)) {
      completer.complete(frame);
    }
  });

  try {
    wanted = await source.requestCapture(resolution);
    requested = true;

    for (final frame in early) {
      if (!completer.isCompleted && matches(frame)) completer.complete(frame);
    }

    final result = await completer.future.timeout(timeout);

    captureObserver?.call(watch.elapsed, false);
    if (mode != null) capturedFrameObserver?.call(result, mode);

    return result;
  } on TimeoutException {
    captureObserver?.call(watch.elapsed, true);
    rethrow;
  } finally {
    unawaited(subscription.cancel());
  }
}
