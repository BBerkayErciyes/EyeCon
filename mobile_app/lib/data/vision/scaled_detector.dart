import 'dart:typed_data';

import '../../domain/entities/detection.dart';
import '../../domain/entities/detection_result.dart';
import '../../domain/ports/object_detector_port.dart';

/// Varyanta özel güven ölçeği: skor' = min(1, skor * ölçek). INT8 varyantlar
/// float'a göre düşük skor verir; ölçek, eşiklerin her varyantta aynı anlama
/// gelmesini sağlar. Modelin kendi `modelConfidence` kesimi ölçekten ÖNCE
/// uygulanır (ölçek > 1 iken kesimin altında kalanlar geri gelmez).
class ScaledDetector implements ObjectDetectorPort {
  final ObjectDetectorPort _inner;
  final double scale;

  ScaledDetector(this._inner, this.scale);

  @override
  String get name => _inner.name;

  @override
  bool get isBusy => _inner.isBusy;

  @override
  Future<void> initialize() => _inner.initialize();

  @override
  Future<DetectionResult?> detect(Uint8List jpegBytes) async {
    final result = await _inner.detect(jpegBytes);

    if (result == null) return null;

    return DetectionResult(
      detections: [
        for (final d in result.detections)
          Detection(
            className: d.className,
            confidence: (d.confidence * scale).clamp(0.0, 1.0),
            box: d.box,
            nameMode: d.nameMode,
          ),
      ],
      timings: result.timings,
    );
  }

  @override
  Future<void> dispose() => _inner.dispose();
}
