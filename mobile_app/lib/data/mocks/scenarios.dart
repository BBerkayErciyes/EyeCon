import '../../domain/entities/device_events.dart';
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

  static final Scenario modeCycle = Scenario(
    name: 'Mod döngüsü',
    description: 'Üçlü basışla Ev → Tasarruf → Tam → Ev. Ev\'de kare yok, '
        'Tasarruf\'ta yakın engelde kare, Tam\'da sürekli akış.',
    duration: _s(14),
    image: ScenarioImage.scene,
    keyframes: [
      ScenarioKeyframe(_s(0), leftMm: 3500, rightMm: 3500),
      ScenarioKeyframe(_s(2), leftMm: 3500, rightMm: 3500),
      ScenarioKeyframe(_s(3), leftMm: 1200, rightMm: 3500),
      ScenarioKeyframe(_s(14), leftMm: 1200, rightMm: 3500),
    ],
    events: [
      ScenarioEvent.button(_s(1), ButtonGesture.triple),
      ScenarioEvent.button(_s(6), ButtonGesture.triple),
      ScenarioEvent.button(_s(11), ButtonGesture.triple),
    ],
  );

  static final Scenario lowBattery = Scenario(
    name: 'Pil azalıyor',
    description: 'Tam mod → %14 (Tasarruf\'a düşer) → %18 (Tam\'a döner) → '
        '%4 (kritik, bağlantı kapanır) → %9 (toparlanır).',
    duration: _s(11),
    image: ScenarioImage.scene,
    keyframes: [
      ScenarioKeyframe(_s(0), leftMm: 1200, rightMm: 3500),
    ],
    events: [
      ScenarioEvent.button(_s(0.5), ButtonGesture.triple),
      ScenarioEvent.button(_s(1), ButtonGesture.triple),
      ScenarioEvent.battery(_s(2), 40, rssiDbm: -52),
      ScenarioEvent.battery(_s(3), 14, rssiDbm: -68),
      ScenarioEvent.battery(_s(4), 17, rssiDbm: -70),
      ScenarioEvent.battery(_s(5), 18, rssiDbm: -72),
      ScenarioEvent.battery(_s(6), 4, rssiDbm: -82),
      ScenarioEvent.battery(_s(8), 9, rssiDbm: -78),
    ],
  );

  static final Scenario sosCall = Scenario(
    name: 'SOS',
    description: 'Gözlük SOS gönderir; telefon doğrulanmış kişiyi arar.',
    duration: _s(5),
    image: ScenarioImage.scene,
    keyframes: [
      ScenarioKeyframe(_s(0), leftMm: 3500, rightMm: 3500),
    ],
    events: [
      ScenarioEvent.sos(_s(1)),
    ],
  );

  /// Elle test için: Başlat'a bas, ekranı kapat, telefonu cebe koy; SOS 20 sn
  /// sonra gelir ve arama ekran kapalıyken başlamalıdır
  /// (docs/manual_test_sos_background.md).
  static final Scenario sosScreenOff = Scenario(
    name: 'SOS (20 sn sonra, ekran kapalı testi)',
    description: 'Ekranı kapatıp telefonu cebe koyun; 20 sn sonra SOS gelir.',
    duration: _s(40),
    image: ScenarioImage.blank,
    keyframes: [
      ScenarioKeyframe(_s(0), leftMm: 3500, rightMm: 3500),
    ],
    events: [
      ScenarioEvent.sos(_s(20)),
    ],
  );

  static final Scenario sosCritical = Scenario(
    name: 'Kritik pilde SOS',
    description: 'Pil %4: erişim noktası kapanır. Düğmeyle uyandırılır, SOS '
        'penceresinde arama yapılır.',
    duration: _s(8),
    image: ScenarioImage.scene,
    keyframes: [
      ScenarioKeyframe(_s(0), leftMm: 3500, rightMm: 3500),
    ],
    events: [
      ScenarioEvent.battery(_s(1), 4),
      ScenarioEvent.button(_s(3), ButtonGesture.single),
      ScenarioEvent.sos(_s(4)),
    ],
  );

  static final List<Scenario> all = [
    emptyCorridor,
    approachingLeft,
    personAhead,
    glassDoor,
    sensorDropout,
    modeCycle,
    lowBattery,
    sosCall,
    sosScreenOff,
    sosCritical,
  ];
}
