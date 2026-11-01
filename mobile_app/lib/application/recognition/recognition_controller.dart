import 'dart:async';

import '../../domain/entities/announcement.dart';
import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/detection.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/ports/mode_ports.dart';
import '../../domain/ports/object_detector_port.dart';
import '../../domain/ports/repositories.dart';
import '../../domain/services/obstacle_announcement_formatter.dart';
import '../speech/announcement_keys.dart';
import '../speech/announcement_queue.dart';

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

  bool _busy = false;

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
    this.frameTimeout = const Duration(seconds: 4),
  })  : _frames = frames,
        _detector = detector,
        _announcements = announcements,
        _repository = repository,
        _mode = mode,
        _formatter = formatter,
        _keys = keys ?? AnnouncementKeyFactory.shared,
        _clock = clock ?? DateTime.now;

  bool get isBusy => _busy;

  Future<void> recognise({
    RecognitionTrigger trigger = RecognitionTrigger.buttonSingle,
  }) async {
    if (_busy) return;

    _busy = true;

    final started = _clock();
    Future<CameraFrame>? nextFrame;

    try {
      nextFrame = _frames.frames.first.timeout(frameTimeout);

      await _frames.requestCapture(CaptureResolution.vga);

      final frame = await nextFrame;
      final result = await _detector.detect(frame.jpegBytes);

      if (result == null) {
        _say('Analiz meşgul, tekrar deneyin.');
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
      nextFrame?.ignore();
      _say('Kamera karesi alınamadı.');
    } on StateError {
      nextFrame?.ignore();
      _say('Önce asistanı başlatın.');
    } catch (_) {
      nextFrame?.ignore();
      _say('Tanıma başarısız oldu.');
    } finally {
      _busy = false;
    }
  }

  String _summarise(List<Detection> detections) {
    if (detections.isEmpty) return 'Tanınan bir şey yok.';

    final counts = <String, int>{};

    for (final detection in detections) {
      counts.update(detection.className, (n) => n + 1, ifAbsent: () => 1);
    }

    final ordered = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final parts = [
      for (final entry in ordered.take(maxSpokenGroups))
        entry.value == 1
            ? _formatter.labelForClass(entry.key)
            : '${entry.value} ${_formatter.labelForClass(entry.key)}',
    ];

    return 'Görüntüde: ${parts.join(', ')}.';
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
