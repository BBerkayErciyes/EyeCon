/// Open Food Facts allergen tag -> Turkish label. Unknown tags are spoken as
/// `diğer: <ham>` so nothing is silently dropped.
const Map<String, String> kAllergenLabelsTr = {
  'en:milk': 'süt',
  'en:gluten': 'gluten',
  'en:eggs': 'yumurta',
  'en:peanuts': 'yer fıstığı',
  'en:nuts': 'sert kabuklu yemişler (fındık, ceviz, badem, antep fıstığı...)',
  'en:soybeans': 'soya',
  'en:fish': 'balık',
  'en:crustaceans': 'kabuklu deniz ürünleri',
  'en:sesame-seeds': 'susam',
  'en:mustard': 'hardal',
  'en:celery': 'kereviz',
  'en:lupin': 'acı bakla',
  'en:molluscs': 'yumuşakçalar',
  'en:sulphur-dioxide-and-sulphites': 'sülfit (kükürt dioksit)',
};

/// Lowercase, trimmed tag (`" EN:Milk "` -> `en:milk`).
String normalizeAllergenTag(String raw) => raw.trim().toLowerCase();

/// Turkish label of one tag.
String allergenLabelTr(String tag) {
  final normalized = normalizeAllergenTag(tag);

  return kAllergenLabelsTr[normalized] ?? 'diğer: $normalized';
}

/// Sorted, de-duplicated normalized tags (empty strings dropped).
List<String> normalizeAllergenTags(Iterable<String> raw) => ({
  for (final t in raw.map(normalizeAllergenTag))
    if (t.isNotEmpty) t,
}).toList()..sort();
