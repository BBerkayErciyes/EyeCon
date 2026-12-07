/// The ONE place that turns the user's "Titreşim şiddeti" level (percent) into the
/// intensity (0..255) sent with a haptic command. Pure Dart.
///
/// Bench measurement on the glasses' coin motors (team): 30 % duty is not felt,
/// 40 % and more is felt. The lowest level therefore sends about 50 % duty as a
/// margin, and the highest level sends 100 %.
const int kMinHapticLevel = 10;
const int kMaxHapticLevel = 100;

/// About 50 % of 255: intensity sent at the lowest user level.
const int kMinEffectiveHapticIntensity = 128;

const int kMaxHapticIntensity = 255;

/// Linear from [kMinEffectiveHapticIntensity] at [kMinHapticLevel] to
/// [kMaxHapticIntensity] at [kMaxHapticLevel]. Out-of-range levels are clamped.
int hapticIntensityForLevel(int levelPercent) {
  final level = levelPercent.clamp(kMinHapticLevel, kMaxHapticLevel);
  final share = (level - kMinHapticLevel) / (kMaxHapticLevel - kMinHapticLevel);

  return (kMinEffectiveHapticIntensity +
          share * (kMaxHapticIntensity - kMinEffectiveHapticIntensity))
      .round();
}
