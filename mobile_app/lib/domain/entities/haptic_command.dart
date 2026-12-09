enum HapticSide { left, right, both }

enum HapticPattern { pulse, doublePulse, rapid, continuous }

class HapticCommand {
  final HapticSide side;
  final HapticPattern pattern;

  /// 0..255
  final int intensity;
  final Duration duration;

  /// Danger warning: sent even when the user turned vibration off.
  final bool urgent;

  const HapticCommand({
    required this.side,
    required this.pattern,
    required this.intensity,
    required this.duration,
    this.urgent = false,
  });
}
