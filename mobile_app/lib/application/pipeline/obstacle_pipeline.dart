import 'dart:async';

import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/detection_result.dart';
import '../../domain/entities/distance_reading.dart';
import '../../domain/entities/fused_obstacle.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/ports/object_detector_port.dart';
import '../../domain/services/sensor_fusion_evaluator.dart';
import 'latest_frame_slot.dart';
import 'obstacle_report.dart';

/// Kare + ToF akışlarını tespit ve fusion üzerinden `ObstacleReport`'a çevirir.
///
/// - Kareler `LatestFrameSlot`'tan geçer: dedektör meşgulken gelenlerin yalnızca
///   en yenisi saklanır, diğerleri atılır ve ESP32'ye onaylanır (geri basınç).
/// - Her ToF okuması anında `sensor` raporu üretir (refleks aşaması); kare
///   işlendikten sonra `vision` raporu sınıf bilgisini ekler.
/// - Fusion, kareye iliştirilmiş ToF değerini kullanır; akıştan gelen daha yeni
///   bir okuma varsa o öncelikli olur (sonuç doğrulaması).
class ObstaclePipeline {
  final FrameSourcePort _frames;
  final DistanceSensorPort _sensors;
  final ObjectDetectorPort _detector;
  final SensorFusionEvaluator _evaluator;
  final DateTime Function() _clock;
  final LatestFrameSlot slot;

  final StreamController<ObstacleReport> _reports =
      StreamController<ObstacleReport>.broadcast();
  final StreamController<PipelineFailure> _failures =
      StreamController<PipelineFailure>.broadcast();

  final Map<TofSide, DistanceReading> _latest = {};

  StreamSubscription<CameraFrame>? _frameSubscription;
  StreamSubscription<DistanceReading>? _readingSubscription;
  Future<void>? _pumping;
  bool _pumpActive = false;

  bool _started = false;
  bool _stopped = false;
  bool _lastSensorReportEmpty = true;

  int processedFrames = 0;
  int failedFrames = 0;

  ObstaclePipeline({
    required FrameSourcePort frames,
    required DistanceSensorPort sensors,
    required ObjectDetectorPort detector,
    SensorFusionEvaluator? evaluator,
    Duration maxFrameAge = const Duration(milliseconds: 500),
    DateTime Function()? clock,
  })  : _frames = frames,
        _sensors = sensors,
        _detector = detector,
        _evaluator = evaluator ?? SensorFusionEvaluator(),
        _clock = clock ?? DateTime.now,
        slot = LatestFrameSlot(maxAge: maxFrameAge, clock: clock) {
    slot.onDrop = (frame, _) => _acknowledge(frame);
  }

  Stream<ObstacleReport> get reports => _reports.stream;

  Stream<PipelineFailure> get failures => _failures.stream;

  void start() {
    if (_started || _stopped) return;

    _started = true;
    _frameSubscription = _frames.frames.listen(_onFrame);
    _readingSubscription = _sensors.readings.listen(_onReading);
  }

  Future<void> stop() async {
    if (_stopped) return;

    _stopped = true;

    await _frameSubscription?.cancel();
    await _readingSubscription?.cancel();
    await _pumping;

    await _reports.close();
    await _failures.close();
  }

  // --- ToF (refleks aşaması) ---

  void _onReading(DistanceReading reading) {
    if (_stopped) return;

    _latest[reading.side] = reading;

    final obstacles = _evaluator.evaluate(
      now: _clock(),
      left: _latest[TofSide.left],
      right: _latest[TofSide.right],
    );

    // Boş sonuç yalnızca "engel kalktı" geçişinde bir kez bildirilir.
    if (obstacles.isEmpty && _lastSensorReportEmpty) return;

    _lastSensorReportEmpty = obstacles.isEmpty;
    _reports.add(ObstacleReport(kind: ReportKind.sensor, obstacles: obstacles));
  }

  // --- Kare (anlamsal aşama) ---

  void _onFrame(CameraFrame frame) {
    if (_stopped) {
      _acknowledge(frame);
      return;
    }

    slot.offer(frame);

    if (!_pumpActive) {
      _pumpActive = true;
      _pumping = _pump();
    }
  }

  /// Kutu boşalana kadar en güncel kareyi işler. `_pumpActive`, son `take()`
  /// ile aynı senkron adımda sıfırlanır; böylece araya giren kare kaybolmaz.
  Future<void> _pump() async {
    try {
      while (!_stopped) {
        final frame = slot.take();

        if (frame == null) break;

        await _process(frame);
      }
    } finally {
      _pumpActive = false;
    }
  }

  Future<void> _process(CameraFrame frame) async {
    try {
      final result = await _detector.detect(frame.jpegBytes);

      if (result == null) {
        // Dedektör meşgul: kare işlenmedi.
        return;
      }

      final now = _clock();
      final obstacles = _evaluator.evaluate(
        now: now,
        left: _readingFor(TofSide.left, frame),
        right: _readingFor(TofSide.right, frame),
        detections: result.obstacleDetections,
      );

      processedFrames++;
      _emitVision(frame, obstacles, now, result);
    } catch (error) {
      failedFrames++;

      if (!_stopped) _failures.add(PipelineFailure(frame.sequence, error));
    } finally {
      _acknowledge(frame);
    }
  }

  void _emitVision(
    CameraFrame frame,
    List<FusedObstacle> obstacles,
    DateTime now,
    DetectionResult result,
  ) {
    if (_stopped) return;

    _lastSensorReportEmpty = obstacles.isEmpty;
    _reports.add(
      ObstacleReport(
        kind: ReportKind.vision,
        obstacles: obstacles,
        frameSequence: frame.sequence,
        latency: now.difference(frame.receivedAt),
        timings: result.timings,
        triggeredAt: frame.receivedAt,
        detections: result.detections,
      ),
    );
  }

  /// Akıştan gelen okuma kareden yeniyse onu, değilse kareye iliştirileni kullanır.
  DistanceReading _readingFor(TofSide side, CameraFrame frame) {
    final streamed = _latest[side];

    if (streamed != null && streamed.timestamp.isAfter(frame.receivedAt)) {
      return streamed;
    }

    final mm = side == TofSide.left ? frame.tofLeftMm : frame.tofRightMm;

    return DistanceReading(
      side: side,
      status: mm == null ? RangeStatus.invalid : RangeStatus.valid,
      distanceMm: mm,
      timestamp: frame.receivedAt,
    );
  }

  void _acknowledge(CameraFrame frame) {
    unawaited(
      _frames.acknowledge(frame.sequence).catchError((Object _) {}),
    );
  }
}
