/// Screen appearance chosen by the user. Both are high contrast (at least
/// 7:1 for text). Light is the default (team decision, 2026-12-26) and suits
/// users whose eyes blur light text on dark (astigmatism); dark scatters less
/// light for cataract, glaucoma and light-sensitive users.
enum AppAppearance {
  dark,
  light;

  /// Stored value, or [light] when unknown or not chosen yet.
  static AppAppearance parse(String? value) => switch (value) {
    'dark' => AppAppearance.dark,
    _ => AppAppearance.light,
  };
}
