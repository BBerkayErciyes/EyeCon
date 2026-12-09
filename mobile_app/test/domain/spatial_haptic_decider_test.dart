import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/fused_obstacle.dart';
import 'package:mobile_app/domain/entities/haptic_command.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';
import 'package:mobile_app/domain/services/spatial_haptic_decider.dart';

FusedObstacle _obstacle(Direction direction, ThreatLevel level) {
  return FusedObstacle(
    direction: direction,
    level: level,
    source: ObstacleSource.tofOnly,
    distanceMm: 400,
  );
}

void main() {
  const decider = SpatialHapticDecider();

  test('sol tehlike: yalnızca sol motor, en güçlü desen', () {
    final commands = decider.decide([
      _obstacle(Direction.left, ThreatLevel.danger),
    ]);

    expect(commands, hasLength(1));
    expect(commands.single.side, HapticSide.left);
    expect(commands.single.pattern, HapticPattern.rapid);
    expect(commands.single.intensity, 255);
  });

  test('only Danger commands are urgent (cannot be muted)', () {
    final danger = decider.decide([
      _obstacle(Direction.left, ThreatLevel.danger),
    ]);
    final warning = decider.decide([
      _obstacle(Direction.right, ThreatLevel.warning),
    ]);

    expect(danger.single.urgent, isTrue);
    expect(warning.single.urgent, isFalse);
  });

  test('sağ uyarı: yalnızca sağ motor, orta şiddet', () {
    final commands = decider.decide([
      _obstacle(Direction.right, ThreatLevel.warning),
    ]);

    expect(commands.single.side, HapticSide.right);
    expect(commands.single.pattern, HapticPattern.doublePulse);
    expect(commands.single.intensity, 140);
  });

  test('orta engel: iki motor birlikte', () {
    final commands = decider.decide([
      _obstacle(Direction.center, ThreatLevel.danger),
    ]);

    expect(commands.single.side, HapticSide.both);
  });

  test('iki yanda aynı seviye: tek "both" komutu', () {
    final commands = decider.decide([
      _obstacle(Direction.left, ThreatLevel.warning),
      _obstacle(Direction.right, ThreatLevel.warning),
    ]);

    expect(commands, hasLength(1));
    expect(commands.single.side, HapticSide.both);
  });

  test('iki yanda farklı seviye: ayrı komutlar, tehlikeli olan önce', () {
    final commands = decider.decide([
      _obstacle(Direction.left, ThreatLevel.warning),
      _obstacle(Direction.right, ThreatLevel.danger),
    ]);

    expect(commands.map((c) => c.side), [HapticSide.right, HapticSide.left]);
    expect(commands.first.pattern, HapticPattern.rapid);
    expect(commands.last.pattern, HapticPattern.doublePulse);
  });

  test('sol tehlike + orta uyarı: sol tehlike, sağ uyarı seviyesinde', () {
    final commands = decider.decide([
      _obstacle(Direction.left, ThreatLevel.danger),
      _obstacle(Direction.center, ThreatLevel.warning),
    ]);

    expect(commands.map((c) => c.side), [HapticSide.left, HapticSide.right]);
    expect(commands.first.pattern, HapticPattern.rapid);
    expect(commands.last.pattern, HapticPattern.doublePulse);
  });

  test('info seviyesi ve boş liste titreşim üretmez', () {
    expect(
      decider.decide([_obstacle(Direction.left, ThreatLevel.info)]),
      isEmpty,
    );
    expect(decider.decide([]), isEmpty);
  });

  test('minLevel ile eşik değiştirilebilir', () {
    const sensitive = SpatialHapticDecider(
      config: HapticConfig(minLevel: ThreatLevel.info),
    );

    final commands = sensitive.decide([
      _obstacle(Direction.left, ThreatLevel.info),
    ]);

    expect(commands.single.side, HapticSide.left);
  });
}
