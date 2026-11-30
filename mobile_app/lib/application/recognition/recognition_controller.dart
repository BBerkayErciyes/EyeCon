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
import '../../domain/services/obstacle_announcement_formatter.dart';
import '../capture/capture_frame.dart';
import '../speech/announcement_keys.dart';
import '../speech/announcement_queue.dart';
import '../../domain/localization/app_language.dart';

/// "Tanı" (tek basış): o anki kareyi yakalar, nesneleri bulur, özetini sesli
/// okur ve `RecognitionResult` olarak kaydeder.
class RecognitionController {
  static const int maxSpokenGroups = 5;

  final FrameSourcePort _frames;
  final ObjectDetectorPort _detector;
  final AnnouncementQueue _announcements;
  final RecognitionRepository? _repository;
  final ModePort? _mode;
  final ObstacleAnnouncementFormatter _formatter;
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
    ObstacleAnnouncementFormatter formatter =
        const ObstacleAnnouncementFormatter(),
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
       _formatter = formatter,
       _keys = keys ?? AnnouncementKeyFactory.shared,
       _clock = clock ?? DateTime.now;

  bool get isBusy => _busy;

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

    _setBusy(true);

    final started = _clock();
    try {
      final frame = await captureFrame(
        _frames,
        CaptureResolution.vga,
        timeout: frameTimeout,
      );
      final result = await _detector.detect(frame.jpegBytes);

      if (result == null) {
        _say(
          tr('Analiz meşgul, tekrar deneyin.', 'Analysis is busy, try again.'),
        );
        return;
      }

      final summary = _summarise(result.detections);

      _say(summary);

      await _record(
        trigger: trigger,
        frame: frame,
        detections: result.detections,
        summary: summary,
        latency: _clock().difference(started),
      );
    } on TimeoutException {
      _say(tr('Kamera karesi alınamadı.', 'Could not get a camera frame.'));
    } on StateError {
      _say(tr('Önce asistanı başlatın.', 'Start the assistant first.'));
    } catch (_) {
      _say(tr('Tanıma başarısız oldu.', 'Recognition failed.'));
    } finally {
      _setBusy(false);
    }
  }

  String _summarise(List<Detection> detections) {
    final counts = <String, int>{};

    for (final detection in detections) {
      if (detection.confidence < _policy.mediumConfidence) continue;

      final hedged =
          detection.confidence < _policy.highFor(detection.className);
      final label = _formatter.labelForClass(detection.className);

      counts.update(
        hedged ? tr('muhtemelen $label', 'probably $label') : label,
        (n) => n + 1,
        ifAbsent: () => 1,
      );
    }

    if (counts.isEmpty) {
      return tr('Tanınan bir şey yok.', 'Nothing recognized.');
    }

    final ordered = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final parts = [
      for (final entry in ordered.take(maxSpokenGroups))
        entry.value == 1
            ? entry.key
            : '${entry.value} ${L10n.isEnglish ? englishPlural(entry.key) : entry.key}',
    ];

    return tr(
      'Görüntüde: ${parts.join(', ')}.',
      'In view: ${parts.join(', ')}.',
    );
  }

  Future<void> _record({
    required RecognitionTrigger trigger,
    required CameraFrame frame,
    required List<Detection> detections,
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

/// Plural of a COCO class name, possibly with a "probably " prefix.
String englishPlural(String noun) {
  if (noun.endsWith('person')) {
    return '${noun.substring(0, noun.length - 'person'.length)}people';
  }

  if (noun.endsWith('knife')) {
    return '${noun.substring(0, noun.length - 2)}ves';
  }

  if (noun.endsWith('mouse')) {
    return '${noun.substring(0, noun.length - 'mouse'.length)}mice';
  }

  if (noun.endsWith('sheep') ||
      noun.endsWith('skis') ||
      noun.endsWith('scissors')) {
    return noun;
  }

  final sibilant = ['s', 'ch', 'sh', 'x'].any(noun.endsWith);

  return sibilant ? '${noun}es' : '${noun}s';
}
