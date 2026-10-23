import '../entities/bounding_box.dart';
import '../entities/threat_level.dart';

/// Görüntüde bir ToF sensörünün koni olarak kapladığı yatay aralık (0..1).
class HorizontalZone {
  final double start;
  final double end;

  const HorizontalZone(this.start, this.end);

  double overlap(BoundingBox box) {
    final from = box.left > start ? box.left : start;
    final to = box.right < end ? box.right : end;
    return to > from ? to - from : 0.0;
  }
}

/// Başlangıç değerleri; mock senaryolar ve saha ölçümüyle kalibre edilecek.
class FusionConfig {
  // Mesafe bantları (mm).
  final int dangerMm;
  final int warningMm;
  final int infoMm;

  // Bantlar arası geçişte titremeyi önleyen pay (mm).
  final int hysteresisMm;

  // Geçerli ToF aralığı ve okuma tazeliği.
  final int minRangeMm;
  final int maxRangeMm;
  final Duration maxReadingAge;

  // danger anında geçer; info/warning için N okumadan M'si desteklemeli.
  final int confirmationWindow;
  final int confirmationsRequired;

  // YOLO filtreleri. INT8 modelin skorları float modele göre ~0.78 oranında
  // sıkışık (bkz. VisionConfig); eşikler buna göre aşağı çekilmiştir.
  final double minDetectionConfidence;
  final double visionOnlyMinConfidence;
  final ThreatLevel visionOnlyLevel;

  // Sol/sağ ToF konilerinin görüntüdeki karşılığı (ortada örtüşür).
  final HorizontalZone leftZone;
  final HorizontalZone rightZone;
  final double minZoneOverlap;

  // Yön belirlemede "orta" bandı (yalnız visionOnly için).
  final double centerBandStart;
  final double centerBandEnd;

  const FusionConfig({
    this.dangerMm = 500,
    this.warningMm = 1000,
    this.infoMm = 2000,
    this.hysteresisMm = 100,
    this.minRangeMm = 20,
    this.maxRangeMm = 4000,
    this.maxReadingAge = const Duration(milliseconds: 500),
    this.confirmationWindow = 3,
    this.confirmationsRequired = 2,
    this.minDetectionConfidence = 0.25,
    this.visionOnlyMinConfidence = 0.40,
    this.visionOnlyLevel = ThreatLevel.info,
    this.leftZone = const HorizontalZone(0.0, 0.55),
    this.rightZone = const HorizontalZone(0.45, 1.0),
    this.minZoneOverlap = 0.05,
    this.centerBandStart = 1 / 3,
    this.centerBandEnd = 2 / 3,
  }) : assert(dangerMm < warningMm && warningMm < infoMm),
       assert(confirmationsRequired <= confirmationWindow);
}
