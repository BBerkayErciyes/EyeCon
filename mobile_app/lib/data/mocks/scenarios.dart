import 'scenario.dart';

Duration _s(double seconds) => Duration(milliseconds: (seconds * 1000).round());

/// Hazır senaryolar; her biri beklenen davranışın aynı zamanda kabul testidir.
abstract final class Scenarios {
  static final Scenario emptyCorridor = Scenario(
    name: 'Boş koridor',
    description: 'Engel yok: kare gönderilmez, uyarı beklenmez.',
    duration: _s(10),
    image: ScenarioImage.blank,
    keyframes: [
      ScenarioKeyframe(_s(0), leftMm: 3500, rightMm: 3500),
    ],
  );

  static final Scenario approachingLeft = Scenario(
    name: 'Soldan yaklaşan engel',
    description: 'Sol sensör 2,5 m → 30 cm; sol motor titremeli.',
    duration: _s(7),
    image: ScenarioImage.scene,
    keyframes: [
      ScenarioKeyframe(_s(0), leftMm: 2500, rightMm: 3500),
      ScenarioKeyframe(_s(6), leftMm: 300, rightMm: 3500),
    ],
  );

  static final Scenario personAhead = Scenario(
    name: 'Önde insan',
    description: 'İki sensör 2,5 m → 40 cm; iki motor birlikte titremeli.',
    duration: _s(7),
    image: ScenarioImage.scene,
    keyframes: [
      ScenarioKeyframe(_s(0), leftMm: 2500, rightMm: 2500),
      ScenarioKeyframe(_s(6), leftMm: 400, rightMm: 400),
    ],
  );

  static final Scenario glassDoor = Scenario(
    name: 'Cam kapı',
    description: 'ToF yakın, görüntüde nesne yok: "engel" uyarısı beklenir.',
    duration: _s(6),
    image: ScenarioImage.blank,
    keyframes: [
      ScenarioKeyframe(_s(0), leftMm: 2200, rightMm: 2200),
      ScenarioKeyframe(_s(5), leftMm: 250, rightMm: 250),
    ],
  );

  static final Scenario sensorDropout = Scenario(
    name: 'Sol sensör kopması',
    description: 'Sol ToF 3-6 sn arası okuma vermez: yalnızca görüntüye düşülür.',
    duration: _s(8),
    image: ScenarioImage.scene,
    keyframes: [
      ScenarioKeyframe(_s(0), leftMm: 1500, rightMm: 3500),
      ScenarioKeyframe(_s(3), leftMm: null, rightMm: 3500),
      ScenarioKeyframe(_s(6), leftMm: 1500, rightMm: 3500),
    ],
  );

  static final List<Scenario> all = [
    emptyCorridor,
    approachingLeft,
    personAhead,
    glassDoor,
    sensorDropout,
  ];
}
