import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/services/haptic_strength.dart';

void main() {
  /// Measured: 40 % duty is the weakest the motors can be felt at.
  const feltDuty = 0.40;

  // The settings slider offers these ten levels.
  const expected = {
    10: 128,
    20: 142,
    30: 156,
    40: 170,
    50: 184,
    60: 199,
    70: 213,
    80: 227,
    90: 241,
    100: 255,
  };

  for (final MapEntry(key: level, value: intensity) in expected.entries) {
    test('level $level sends $intensity, never below the felt duty', () {
      expect(hapticIntensityForLevel(level), intensity);
      expect(intensity / 255, greaterThanOrEqualTo(feltDuty));
    });
  }

  test('out-of-range levels are clamped', () {
    expect(hapticIntensityForLevel(0), kMinEffectiveHapticIntensity);
    expect(hapticIntensityForLevel(-5), kMinEffectiveHapticIntensity);
    expect(hapticIntensityForLevel(250), kMaxHapticIntensity);
  });
}
