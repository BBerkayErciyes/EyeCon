import 'dart:typed_data';

import '../../domain/entities/detection.dart';
import '../../domain/entities/detection_result.dart';
import '../../domain/ports/object_detector_port.dart';
import '../../domain/services/detection_policy.dart';
import '../../domain/services/obstacle_detection_filter.dart';

/// Dedektörü sarar ve her sonuca `obstacleDetections` ekler (sınıf listesi,
/// güven eşikleri, zamansal doğrulama). Ham `detections` değişmez; yalnız
/// eğitilmemiş sınıflar (`untrainedClasses`) listeden çıkarılır.
class PolicyDetector implements ObjectDetectorPort {
  final ObjectDetectorPort _inner;
  final ObstacleDetectionFilter _filter;
  final DetectionPolicy _policy;

  /// [distanceMm]: telefon modunda kutudan mesafe tahmini; Danger bandındaki
  /// tespit zamansal doğrulamayı beklemez.
  PolicyDetector(
    this._inner,
    DetectionPolicy policy, {
    int? Function(Detection detection)? distanceMm,
  }) : _policy = policy,
       _filter = ObstacleDetectionFilter(policy, distanceMm);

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

    // Classes the model never learned (policy.untrainedClasses) are removed from
    // the raw list too: boxes, the one-press recognition summary and the item
    // finder read it, and none of them may ever speak an untrained class.
    final detections = [
      for (final d in result.detections)
        if (!_policy.isUntrained(d.className)) d,
    ];

    return DetectionResult(
      detections: detections,
      timings: result.timings,
      obstacleDetections: _filter.apply(detections),
    );
  }

  @override
  Future<void> dispose() => _inner.dispose();
}
