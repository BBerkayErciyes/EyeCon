/// Senaryoda ESP32'nin gönderdiği kare görüntüsü.
enum ScenarioImage {
  /// Tespit edilebilir nesneler içeren sahne.
  scene,

  /// Hiçbir nesne içermeyen düz yüzey (cam kapı, duvar benzeri).
  blank,
}

/// `null` mesafe, o sensörden geçerli okuma gelmediği anlamına gelir.
class ScenarioKeyframe {
  final Duration at;
  final int? leftMm;
  final int? rightMm;

  const ScenarioKeyframe(this.at, {this.leftMm, this.rightMm});
}

/// Anahtar karelerin arası doğrusal enterpole edilir; ucu `null` olan aralıkta
/// önceki değer korunur.
class Scenario {
  final String name;
  final String description;
  final Duration duration;
  final ScenarioImage image;
  final List<ScenarioKeyframe> keyframes;

  const Scenario({
    required this.name,
    required this.description,
    required this.duration,
    required this.image,
    required this.keyframes,
  });
}
