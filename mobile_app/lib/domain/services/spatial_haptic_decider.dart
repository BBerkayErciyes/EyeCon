import '../entities/direction.dart';
import '../entities/fused_obstacle.dart';
import '../entities/haptic_command.dart';
import '../entities/threat_level.dart';

class HapticConfig {
  /// Bu seviyenin altındaki engeller titreşim üretmez (yalnızca ses).
  final ThreatLevel minLevel;

  final HapticPattern warningPattern;
  final int warningIntensity;
  final Duration warningDuration;

  final HapticPattern dangerPattern;
  final int dangerIntensity;
  final Duration dangerDuration;

  const HapticConfig({
    this.minLevel = ThreatLevel.warning,
    this.warningPattern = HapticPattern.doublePulse,
    this.warningIntensity = 140,
    this.warningDuration = const Duration(milliseconds: 400),
    this.dangerPattern = HapticPattern.rapid,
    this.dangerIntensity = 255,
    this.dangerDuration = const Duration(milliseconds: 600),
  });
}

/// Engellerden ESP32 titreşim komutları üretir. Anlam: "engel bu tarafta".
/// Sol engel sol motoru, sağ engel sağ motoru, orta engel iki motoru çalıştırır.
class SpatialHapticDecider {
  final HapticConfig _config;

  const SpatialHapticDecider({HapticConfig config = const HapticConfig()})
    : _config = config;

  List<HapticCommand> decide(List<FusedObstacle> obstacles) {
    var left = ThreatLevel.none;
    var right = ThreatLevel.none;

    for (final obstacle in obstacles) {
      if (obstacle.direction != Direction.right &&
          obstacle.level.index > left.index) {
        left = obstacle.level;
      }

      if (obstacle.direction != Direction.left &&
          obstacle.level.index > right.index) {
        right = obstacle.level;
      }
    }

    final leftActive =
        left.atLeast(_config.minLevel) && left != ThreatLevel.none;
    final rightActive =
        right.atLeast(_config.minLevel) && right != ThreatLevel.none;

    if (leftActive && rightActive && left == right) {
      return [_command(HapticSide.both, left)];
    }

    final commands = [
      if (leftActive) (level: left, command: _command(HapticSide.left, left)),
      if (rightActive)
        (level: right, command: _command(HapticSide.right, right)),
    ]..sort((a, b) => b.level.index.compareTo(a.level.index));

    return [for (final entry in commands) entry.command];
  }

  HapticCommand _command(HapticSide side, ThreatLevel level) {
    final isDanger = level == ThreatLevel.danger;

    return HapticCommand(
      side: side,
      pattern: isDanger ? _config.dangerPattern : _config.warningPattern,
      intensity: isDanger ? _config.dangerIntensity : _config.warningIntensity,
      duration: isDanger ? _config.dangerDuration : _config.warningDuration,
      urgent: isDanger,
    );
  }
}
