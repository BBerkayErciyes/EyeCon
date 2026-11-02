import 'bounding_box.dart';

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

  const Detection({
    required this.className,
    required this.confidence,
    required this.box,
    this.nameMode = NameMode.named,
  });

  Detection withNameMode(NameMode mode) => Detection(
        className: className,
        confidence: confidence,
        box: box,
        nameMode: mode,
      );
}
