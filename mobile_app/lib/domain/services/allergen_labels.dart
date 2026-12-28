import '../localization/app_language.dart';

/// Open Food Facts allergen tag -> label in the app language. Unknown tags are spoken as
/// `diğer: <ham>` so nothing is silently dropped.
Map<String, String> get kAllergenLabelsTr => {
  'en:milk': tr('süt', 'milk'),
  'en:gluten': tr('gluten', 'gluten'),
  'en:eggs': tr('yumurta', 'eggs'),
  'en:peanuts': tr('yer fıstığı', 'peanuts'),
  'en:nuts': tr(
    'sert kabuklu yemişler (fındık, ceviz, badem, antep fıstığı...)',
    'tree nuts (hazelnut, walnut, almond, pistachio...)',
  ),
  'en:soybeans': tr('soya', 'soybeans'),
  'en:fish': tr('balık', 'fish'),
  'en:crustaceans': tr('kabuklu deniz ürünleri', 'crustaceans'),
  'en:sesame-seeds': tr('susam', 'sesame'),
  'en:mustard': tr('hardal', 'mustard'),
  'en:celery': tr('kereviz', 'celery'),
  'en:lupin': tr('acı bakla', 'lupin'),
  'en:molluscs': tr('yumuşakçalar', 'molluscs'),
  'en:sulphur-dioxide-and-sulphites': tr(
    'sülfit (kükürt dioksit)',
    'sulphites (sulphur dioxide)',
  ),
};

/// Lowercase, trimmed tag (`" EN:Milk "` -> `en:milk`).
String normalizeAllergenTag(String raw) => raw.trim().toLowerCase();

/// Label of one tag in the app language.
String allergenLabelTr(String tag) {
  final normalized = normalizeAllergenTag(tag);

  return kAllergenLabelsTr[normalized] ??
      tr('diğer: $normalized', 'other: $normalized');
}

/// Sorted, de-duplicated normalized tags (empty strings dropped).
List<String> normalizeAllergenTags(Iterable<String> raw) => ({
  for (final t in raw.map(normalizeAllergenTag))
    if (t.isNotEmpty) t,
}).toList()..sort();
