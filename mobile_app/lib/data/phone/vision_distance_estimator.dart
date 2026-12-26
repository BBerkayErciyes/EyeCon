import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../domain/entities/detection.dart';
import '../../domain/entities/detection_result.dart';
import '../../domain/entities/distance_reading.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/ports/object_detector_port.dart';
import '../../domain/services/fusion_config.dart';

/// Nesnelerin tipik genişlikleri (metre). Listede olmayanlar için
/// `defaultObjectWidthM` kullanılır.
const Map<String, double> typicalObjectWidthsM = {
  'person': 0.5,
  'bicycle': 0.6,
  'car': 1.8,
  'motorcycle': 0.8,
  'bus': 2.5,
  'truck': 2.5,
  'traffic light': 0.3,
  'fire hydrant': 0.3,
  'stop sign': 0.75,
  'bench': 1.5,
  'dog': 0.4,
  'cat': 0.3,
  'backpack': 0.35,
  'umbrella': 0.9,
  'suitcase': 0.5,
  'bottle': 0.07,
  'cup': 0.08,
  'chair': 0.5,
  'couch': 1.8,
  'potted plant': 0.4,
  'bed': 1.6,
  'dining table': 1.4,
  'toilet': 0.4,
  'tv': 1.0,
  'laptop': 0.35,
  'sink': 0.6,
  'refrigerator': 0.7,
  // PLACEHOLDER (EyeCon 89-class model, no metrics yet): rough widths in metres.
  'stairs_up': 1.2,
  'stairs_down': 1.2,
  'curb': 1.0,
  'pole': 0.15,
  // UNTRAINED (84-86): dropped by policy.untrainedClasses, never used.
  'sign': 0.6,
  'pothole': 0.5,
  'open_manhole': 0.6,
  // PLACEHOLDER (87-88): used only with the eyecon89 profile (try4).
  'barrier_bollard': 0.3,
  'trash_bin': 0.5,
};

class DistanceEstimateConfig {
  /// Kameranın yatay görüş açısı (derece). Tipik telefon ana kamerası ~60°.
  final double horizontalFovDegrees;

  final double defaultObjectWidthM;

  final int minDistanceMm;
  final int maxDistanceMm;

  /// Bu orandan dar kutular çok uzak veya gürültü sayılır, yok sayılır.
  final double minBoxWidthFraction;

  final double minConfidence;

  /// Bölgede nesne yoksa bildirilen "boş" mesafe.
  final int clearDistanceMm;

  /// Sol/sağ bölgeler füzyonla aynıdır (ToF konilerinin görüntüdeki karşılığı).
  final FusionConfig fusion;

  const DistanceEstimateConfig({
    this.horizontalFovDegrees = 60,
    this.defaultObjectWidthM = 0.5,
    this.minDistanceMm = 300,
    this.maxDistanceMm = 4000,
    this.minBoxWidthFraction = 0.03,
    this.minConfidence = 0.25,
    this.clearDistanceMm = 4000,
    this.fusion = const FusionConfig(),
  });
}

/// Kutu genişliğinden çok kaba bir mesafe tahmini (pinhole modeli):
/// `mesafe = gerçekGenişlik / (2·tan(FOV/2) · kutuGenişlikOranı)`.
/// Nesne gerçek boyutu sınıftan tahmin edildiği için hata payı büyüktür.
class BoxDistanceModel {
  final DistanceEstimateConfig config;

  const BoxDistanceModel([this.config = const DistanceEstimateConfig()]);

  /// Kutu çok dar ise null.
  int? estimateMm(Detection detection) {
    final fraction = detection.box.right - detection.box.left;

    if (fraction < config.minBoxWidthFraction) return null;

    final width =
        typicalObjectWidthsM[detection.className] ?? config.defaultObjectWidthM;
    final halfFov = config.horizontalFovDegrees * math.pi / 180 / 2;
    final meters = width / (2 * math.tan(halfFov) * fraction);

    return (meters * 1000).round().clamp(
      config.minDistanceMm,
      config.maxDistanceMm,
    );
  }
}

/// Gerçek ToF sensörü olmayan telefon-yalnız modda, YOLO tespitlerinden sol/sağ
/// mesafe okuması üretir ve bunu `DistanceSensorPort` olarak pipeline'a besler.
///
/// Dedektörü sarar (`ObjectDetectorPort`): her `detect` sonrasında, sonuç
/// pipeline'a dönmeden önce okumalar eşzamanlı yayınlanır; böylece füzyon aynı
/// karenin tahmini mesafesini kullanır. Bir bölgede nesne yoksa o taraf "boş"
/// (`clearDistanceMm`) bildirilir.
class VisionBasedDistanceEstimator
    implements DistanceSensorPort, ObjectDetectorPort {
  final ObjectDetectorPort _inner;
  final DistanceEstimateConfig _config;
  final BoxDistanceModel _model;
  final DateTime Function() _clock;

  // Eşzamanlı yayın: okuma, `detect` sonucu dönmeden önce dinleyiciye ulaşır.
  final StreamController<DistanceReading> _readings =
      StreamController<DistanceReading>.broadcast(sync: true);

  VisionBasedDistanceEstimator({
    required ObjectDetectorPort inner,
    DistanceEstimateConfig config = const DistanceEstimateConfig(),
    DateTime Function()? clock,
  }) : _inner = inner,
       _config = config,
       _model = BoxDistanceModel(config),
       _clock = clock ?? DateTime.now;

  @override
  Stream<DistanceReading> get readings => _readings.stream;

  @override
  String get name => 'vision-distance/${_inner.name}';

  @override
  bool get isBusy => _inner.isBusy;

  @override
  Future<void> initialize() => _inner.initialize();

  @override
  Future<DetectionResult?> detect(Uint8List jpegBytes) async {
    final result = await _inner.detect(jpegBytes);

    if (result != null) _publish(result.obstacleDetections);

    return result;
  }

  void _publish(List<Detection> detections) {
    final now = _clock();
    final fusion = _config.fusion;

    _emit(TofSide.left, fusion.leftZone, detections, now);
    _emit(TofSide.right, fusion.rightZone, detections, now);
  }

  void _emit(
    TofSide side,
    HorizontalZone zone,
    List<Detection> detections,
    DateTime now,
  ) {
    int? nearest;

    for (final detection in detections) {
      if (detection.confidence < _config.minConfidence) continue;
      if (zone.overlap(detection.box) < _config.fusion.minZoneOverlap) continue;

      final estimate = _model.estimateMm(detection);

      if (estimate != null && (nearest == null || estimate < nearest)) {
        nearest = estimate;
      }
    }

    _readings.add(
      DistanceReading(
        side: side,
        status: RangeStatus.valid,
        distanceMm: nearest ?? _config.clearDistanceMm,
        timestamp: now,
      ),
    );
  }

  @override
  Future<void> dispose() async {
    await _readings.close();
    await _inner.dispose();
  }
}
