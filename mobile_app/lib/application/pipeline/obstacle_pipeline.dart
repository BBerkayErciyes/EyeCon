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

  /// Debug line sink and its period (null sink = no periodic line).
  final void Function(String line)? _statsLog;
  final Duration _statsInterval;
  DateTime? _statsWindowStart;
  int _windowReceived = 0;
  int _windowAnalyzed = 0;
  int _windowOverwritten = 0;
  int _windowStale = 0;
  int _windowDetectorBusy = 0;
  int _windowFailed = 0;
  int _windowOnDemand = 0;

  int processedFrames = 0;
  int failedFrames = 0;

  /// Frames the detector refused (it was taken by a user capture). They count as dropped.
  int detectorBusyFrames = 0;

  /// Frames that carry a `requestId`: they belong to the requester and are not analysed here.
  int onDemandSkipped = 0;

  /// Streamed frames dropped without analysis (overwritten while waiting, too old, or
  /// refused by the detector).
  int get droppedFrames => slot.overwritten + slot.stale + detectorBusyFrames;

  ObstaclePipeline({
    required FrameSourcePort frames,
    required DistanceSensorPort sensors,
    required ObjectDetectorPort detector,
    SensorFusionEvaluator? evaluator,
    Duration maxFrameAge = const Duration(milliseconds: 500),
    DateTime Function()? clock,
    void Function(String line)? statsLog,
    Duration statsInterval = const Duration(seconds: 5),
  }) : _statsLog = statsLog,
       _statsInterval = statsInterval,
       _frames = frames,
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

    // A frame answering CAPTURE_REQUEST is analysed by whoever asked for it (priority path,
    // see DetectorArbiter). Analysing it here too would delay that. It is still acknowledged.
    if (frame.requestId != null) {
      onDemandSkipped++;
      _windowOnDemand++;
      _acknowledge(frame);
      return;
    }

    _windowReceived++;
    slot.offer(frame);
    _maybeLogStats();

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
        // Dedektör meşgul: kare işlenmedi (düşürüldü; onay finally'de gider).
        detectorBusyFrames++;
        _windowDetectorBusy++;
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
      _windowAnalyzed++;
      _emitVision(frame, obstacles, now, result);
    } catch (error) {
      failedFrames++;
      _windowFailed++;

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

  /// Writes `[FRAMES] ...` once per [_statsInterval] (debug builds only, set by the provider).
  /// Evaluated when a frame arrives, so it needs no timer and follows the injected clock.
  void _maybeLogStats() {
    final log = _statsLog;

    if (log == null) return;

    final now = _clock();
    final start = _statsWindowStart ??= now;

    if (now.difference(start) < _statsInterval) return;

    final overwritten = slot.overwritten - _windowOverwritten;
    final stale = slot.stale - _windowStale;
    final dropped = overwritten + stale + _windowDetectorBusy;
    final seconds = (now.difference(start).inMilliseconds / 1000)
        .toStringAsFixed(1);

    log(
      '[FRAMES] ${seconds}s: received=$_windowReceived analyzed=$_windowAnalyzed '
      'dropped=$dropped (overwritten=$overwritten stale=$stale detectorBusy=$_windowDetectorBusy) '
      'failed=$_windowFailed onDemandSkipped=$_windowOnDemand',
    );

    _statsWindowStart = now;
    _windowReceived = 0;
    _windowAnalyzed = 0;
    _windowDetectorBusy = 0;
    _windowFailed = 0;
    _windowOnDemand = 0;
    _windowOverwritten = slot.overwritten;
    _windowStale = slot.stale;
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
    unawaited(_frames.acknowledge(frame.sequence).catchError((Object _) {}));
  }
}
