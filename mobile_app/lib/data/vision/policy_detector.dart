import 'dart:typed_data';

import '../../domain/entities/detection_result.dart';
import '../../domain/ports/object_detector_port.dart';
import '../../domain/services/detection_policy.dart';
import '../../domain/services/obstacle_detection_filter.dart';

/// Dedektörü sarar ve her sonuca `obstacleDetections` ekler (sınıf listesi,
/// güven eşikleri, zamansal doğrulama). Ham `detections` değişmez.
class PolicyDetector implements ObjectDetectorPort {
  final ObjectDetectorPort _inner;
  final ObstacleDetectionFilter _filter;

  PolicyDetector(this._inner, DetectionPolicy policy)
      : _filter = ObstacleDetectionFilter(policy);

  @override
  String get name => _inner.name;

  @override
  bool get isBusy => _inner.isBusy;

  @override
  Future<void> initialize() async {
    _filter.reset();
    await _inner.initialize();
  }

  @override
  Future<DetectionResult?> detect(Uint8List jpegBytes) async {
    final result = await _inner.detect(jpegBytes);

    if (result == null) return null;

    return DetectionResult(
      detections: result.detections,
      timings: result.timings,
      obstacleDetections: _filter.apply(result.detections),
    );
  }

  @override
  Future<void> dispose() => _inner.dispose();
}
