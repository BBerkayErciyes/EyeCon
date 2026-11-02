import '../../domain/entities/device_events.dart';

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

/// Senaryo süresince belirli bir anda gözlükten gelen olay (düğme, pil, SOS,
/// bağlantı).
sealed class ScenarioEvent {
  final Duration at;

  const ScenarioEvent(this.at);

  const factory ScenarioEvent.button(Duration at, ButtonGesture gesture) =
      ButtonScenarioEvent;

  const factory ScenarioEvent.battery(
    Duration at,
    int percent, {
    int? rssiDbm,
  }) =
      BatteryScenarioEvent;

  const factory ScenarioEvent.sos(Duration at) = SosScenarioEvent;

  /// `false`: istemci (telefon) bağlantısı koptu.
  const factory ScenarioEvent.connection(Duration at, bool connected) =
      ConnectionScenarioEvent;
}

class ButtonScenarioEvent extends ScenarioEvent {
  final ButtonGesture gesture;

  const ButtonScenarioEvent(super.at, this.gesture);
}

class BatteryScenarioEvent extends ScenarioEvent {
  final int percent;

  final int? rssiDbm;

  const BatteryScenarioEvent(super.at, this.percent, {this.rssiDbm});
}

class SosScenarioEvent extends ScenarioEvent {
  const SosScenarioEvent(super.at);
}

class ConnectionScenarioEvent extends ScenarioEvent {
  final bool connected;

  const ConnectionScenarioEvent(super.at, this.connected);
}

/// Anahtar karelerin arası doğrusal enterpole edilir; ucu `null` olan aralıkta
/// önceki değer korunur.
class Scenario {
  final String name;
  final String description;
  final Duration duration;
  final ScenarioImage image;
  final List<ScenarioKeyframe> keyframes;

  /// Zamanlı gözlük olayları (sırasız verilebilir).
  final List<ScenarioEvent> events;

  const Scenario({
    required this.name,
    required this.description,
    required this.duration,
    required this.image,
    required this.keyframes,
    this.events = const [],
  });
}
