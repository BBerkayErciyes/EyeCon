import '../localization/app_language.dart';

/// Open Food Facts allergen tag -> Turkish label. Unknown tags are spoken as
/// `diğer: <ham>` so nothing is silently dropped.
Map<String, String> get kAllergenLabelsTr => {
  'en:milk': tr('süt', 'milk'),
  'en:gluten': 'gluten',
  'en:eggs': 'yumurta',
  'en:peanuts': tr('yer fıstığı', 'peanuts'),
  'en:nuts': tr(
    'sert kabuklu yemişler (fındık, ceviz, badem, antep fıstığı...)',
    'tree nuts (hazelnut, walnut, almond, pistachio...)',
  ),
  'en:soybeans': 'soya',
  'en:fish': tr('balık', 'fish'),
  'en:crustaceans': tr('kabuklu deniz ürünleri', 'crustaceans'),
  'en:sesame-seeds': 'susam',
  'en:mustard': 'hardal',
  'en:celery': 'kereviz',
  'en:lupin': tr('acı bakla', 'lupin'),
  'en:molluscs': tr('yumuşakçalar', 'molluscs'),
  'en:sulphur-dioxide-and-sulphites': tr(
    'sülfit (kükürt dioksit)',
    'sulphites (sulphur dioxide)',
  ),
};

/// Lowercase, trimmed tag (`" EN:Milk "` -> `en:milk`).
String normalizeAllergenTag(String raw) => raw.trim().toLowerCase();

/// Turkish label of one tag.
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
