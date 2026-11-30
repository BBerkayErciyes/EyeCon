/// The languages the app can show and speak. Turkish is the default.
///
/// Package data (allergen and expiry-date keywords) does not follow this
/// setting: it matches what is printed on the product.
enum AppLanguage {
  tr('tr-TR', 'Türkçe'),
  en('en-US', 'English');

  /// BCP 47 tag: stored in the settings and given to the TTS engine.
  final String tag;

  /// The language's own name, shown in the picker in every language.
  final String nativeName;

  const AppLanguage(this.tag, this.nativeName);

  /// Unknown or missing values fall back to Turkish.
  static AppLanguage parse(String? tag) =>
      values.firstWhere((l) => l.tag == tag, orElse: () => tr);
}

/// The language in use. Only the settings controller changes it; pure domain
/// code reads it through [tr], so it needs no `BuildContext`.
abstract final class L10n {
  static AppLanguage current = AppLanguage.tr;

  static bool get isEnglish => current == AppLanguage.en;
}

/// Picks the text for the current language. Both texts sit side by side at the
/// call site so a change to one is not forgotten in the other.
String tr(String turkish, String english) => L10n.isEnglish ? english : turkish;

/// "%65" in Turkish, "65%" in English.
String percentText(Object value) => L10n.isEnglish ? '$value%' : '%$value';
