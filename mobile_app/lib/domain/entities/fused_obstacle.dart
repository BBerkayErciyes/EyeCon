import 'direction.dart';
import 'threat_level.dart';

enum ObstacleSource {
  /// ToF mesafesi + YOLO sınıfı.
  fused,

  /// Sadece ToF: sınıf bilinmiyor (cam, duvar, direk...).
  tofOnly,

  /// Sadece YOLO: ilgili ToF sensörü güvenilir değil.
  visionOnly,
}

class FusedObstacle {
  final Direction direction;
  final ThreatLevel level;
  final ObstacleSource source;
  final int? distanceMm;

  /// Söylenecek sınıf adı; null ise genel "engel".
  final String? className;
  final double? confidence;

  /// Orta güven: sınıf adı "muhtemelen" ile söylenir.
  final bool hedged;

  const FusedObstacle({
    required this.direction,
    required this.level,
    required this.source,
    this.distanceMm,
    this.className,
    this.confidence,
    this.hedged = false,
  });
}
