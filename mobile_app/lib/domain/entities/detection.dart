import 'bounding_box.dart';
import 'threat_level.dart';

/// Tespitin kullanıcıya nasıl söyleneceği (güven katmanı).
enum NameMode {
  /// Sınıf adı söylenir ("sandalye").
  named,

  /// Orta güven: "muhtemelen sandalye".
  hedged,

  /// Sınıf adı söylenmez: genel "engel". Sınıf yine de mesafe tahmininde
  /// (tipik genişlik) kullanılır.
  anonymous,
}

class Detection {
  final String className;
  final double confidence;
  final BoundingBox box;
  final NameMode nameMode;

  /// Set only by `ObstacleDetectionFilter` for hazard classes (drops such as an
  /// open manhole): the threat level the vision alone justifies. ToF cannot
  /// confirm a hole, so fusion uses this instead of a distance. Null for every
  /// other detection.
  final ThreatLevel? hazardLevel;

  const Detection({
    required this.className,
    required this.confidence,
    required this.box,
    this.nameMode = NameMode.named,
    this.hazardLevel,
  });

  Detection withNameMode(NameMode mode) => Detection(
    className: className,
    confidence: confidence,
    box: box,
    nameMode: mode,
    hazardLevel: hazardLevel,
  );

  Detection withHazardLevel(ThreatLevel? level) => Detection(
    className: className,
    confidence: confidence,
    box: box,
    nameMode: nameMode,
    hazardLevel: level,
  );
}
