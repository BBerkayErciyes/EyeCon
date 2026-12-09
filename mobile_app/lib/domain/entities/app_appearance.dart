/// Screen appearance chosen by the user. Both are high contrast (at least
/// 7:1 for text); dark is the default because it scatters less light for
/// cataract, glaucoma and light-sensitive users, and light suits users whose
/// eyes blur light text on dark (astigmatism).
enum AppAppearance {
  dark,
  light;

  /// Stored value, or [dark] when unknown or not chosen yet.
  static AppAppearance parse(String? value) => switch (value) {
    'light' => AppAppearance.light,
    _ => AppAppearance.dark,
  };
}
