import 'dart:async';

import '../../domain/entities/announcement.dart';
import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/detection.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/ports/mode_ports.dart';
import '../../domain/ports/object_detector_port.dart';
import '../../domain/ports/repositories.dart';
import '../../domain/services/detection_policy.dart';
import '../../domain/services/recognition_summary.dart';
import '../capture/capture_frame.dart';
import '../speech/announcement_keys.dart';
import '../speech/announcement_queue.dart';
import '../../domain/localization/app_language.dart';

export '../../domain/services/recognition_summary.dart' show englishPlural;

/// "Tanı" (tek basış): o anki kareyi yakalar, nesneleri bulur, özetini sesli
/// okur ve `RecognitionResult` olarak kaydeder.
class RecognitionController {
  static const int maxSpokenGroups = 5;

  final FrameSourcePort _frames;
  final ObjectDetectorPort _detector;
  final AnnouncementQueue _announcements;
  final RecognitionRepository? _repository;
  final ModePort? _mode;
  final DateTime Function() _clock;
  final AnnouncementKeyFactory _keys;
  final Duration frameTimeout;

  /// Güven katmanları: medium altındaki tespit söylenmez, medium..high arası
  /// "muhtemelen" ile söylenir (ham düşük güvenli tespitler asla okunmaz).
  final DetectionPolicy _policy;

  bool _busy = false;
  final StreamController<bool> _busyChanges =
      StreamController<bool>.broadcast();

  RecognitionController({
    required FrameSourcePort frames,
    required ObjectDetectorPort detector,
    required AnnouncementQueue announcements,
    RecognitionRepository? repository,
    ModePort? mode,
    DateTime Function()? clock,
    AnnouncementKeyFactory? keys,
    this.frameTimeout = kAppCaptureTimeout,
    DetectionPolicy policy = DetectionPolicy.defaults,
  }) : _policy = policy,
       _frames = frames,
       _detector = detector,
       _announcements = announcements,
       _repository = repository,
       _mode = mode,
       _keys = keys ?? AnnouncementKeyFactory.shared,
       _clock = clock ?? DateTime.now;

  bool get isBusy => _busy;

  /// Why the last recognition gave no result (as spoken); null after a result
  /// and while one is running.
  String? get lastFailure => _lastFailure;
  String? _lastFailure;

  /// Emits true when a recognition starts and false when it ends (read-only
  /// observation for the navigation coordinator).
  Stream<bool> get busyChanges => _busyChanges.stream;

  void _setBusy(bool value) {
    _busy = value;
    if (!_busyChanges.isClosed) _busyChanges.add(value);
  }

  Future<void> recognise({
    RecognitionTrigger trigger = RecognitionTrigger.buttonSingle,
  }) async {
    if (_busy) return;

    _lastFailure = null;
    _setBusy(true);

    final started = _clock();
    try {
      final frame = await captureFrame(
        _frames,
        CaptureResolution.vga,
        timeout: frameTimeout,
        mode: CaptureMode.object,
      );
      final result = await _detector.detect(frame.jpegBytes);

      if (result == null) {
        _fail(
          tr('Analiz meşgul, tekrar deneyin.', 'Analysis is busy, try again.'),
        );
        return;
      }

      final objects = recognisedObjects(
        result.detections,
        policy: _policy,
        tofLeftMm: frame.tofLeftMm,
        tofRightMm: frame.tofRightMm,
      );
      final summary = recognitionSummary(objects, maxGroups: maxSpokenGroups);

      _say(summary);

      await _record(
        trigger: trigger,
        frame: frame,
        detections: result.detections,
        objects: objects,
        summary: summary,
        latency: _clock().difference(started),
      );
    } on TimeoutException {
      _fail(
        tr(
          'Görüntü alınamadı. Tekrar deneyin.',
          'Could not get an image. Try again.',
        ),
      );
    } on StateError {
      _fail(tr("Önce Başlat'a basın.", 'Press Start first.'));
    } catch (_) {
      _fail(tr('Tanıma başarısız oldu.', 'Recognition failed.'));
    } finally {
      _setBusy(false);
    }
  }

  Future<void> _record({
    required RecognitionTrigger trigger,
    required CameraFrame frame,
    required List<Detection> detections,
    required List<RecognisedObject> objects,
    required String summary,
    required Duration latency,
  }) async {
    final repository = _repository;

    if (repository == null) return;

    final confidence = detections.isEmpty
        ? null
        : detections.map((d) => d.confidence).reduce((a, b) => a > b ? a : b);

    try {
      await repository.add(
        RecognitionRecord(
          at: _clock(),
          kind: RecognitionKind.object,
          trigger: trigger,
          mode: _mode?.state.effective,
          summary: summary,
          payload: {
            // What was spoken; 'detections' keeps the raw model output.
            'objects': [for (final o in objects) o.toPayload()],
            'detections': [
              for (final d in detections)
                {'class': d.className, 'confidence': d.confidence},
            ],
          },
          confidence: confidence,
          tofLeftMm: frame.tofLeftMm,
          tofRightMm: frame.tofRightMm,
          latencyMs: latency.inMilliseconds,
        ),
      );
    } catch (_) {
      // Kayıt hatası tanıma sonucunu etkilemez.
    }
  }

  void _fail(String text) {
    _lastFailure = text;
    _say(text);
  }

  void _say(String text) {
    _announcements.enqueue(
      Announcement(
        key: _keys.next('recognise'),
        text: text,
        priority: AnnouncementPriority.critical,
      ),
    );
  }
}
