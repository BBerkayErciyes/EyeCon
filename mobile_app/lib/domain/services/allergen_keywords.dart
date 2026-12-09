/// Keyword data for the offline ingredient scan of OCR text (see
/// `allergen_text_scan.dart`). Data only, keyed by Open Food Facts allergen tag.
///
/// SOURCES: the 14 allergens are those of EU Regulation 1169/2011 Annex II,
/// which the Turkish Gıda Etiketleme ve Tüketicileri Bilgilendirme Yönetmeliği
/// mirrors; E220-E228 are the sulphite additives of the EU additive list. The
/// word lists themselves are the project's own compilation of common label
/// words (Turkish + English), NOT an official list, and are certainly
/// incomplete. The scan is therefore only ever a hint, never a clearance.
///
/// Write words naturally (Turkish letters, any case); the scanner folds both
/// sides (İ/I/ı/i, then ş→s ı→i ğ→g ü→u ö→o ç→c) so OCR that lost diacritics
/// still matches.
library;

/// Word-START prefixes: a root matches any word that begins with it
/// (`süt` -> süt, sütlü, sütten). Multi-word phrases are allowed.
const Map<String, List<String>> kAllergenRoots = {
  'en:milk': [
    'süt', 'laktoz', 'peynir', 'kazein', 'krema', 'tereyağ', 'yoğurt',
    'kaymak', 'ghee', 'peynir altı suyu', //
    'milk', 'lactose', 'whey', 'casein', 'cream', 'butter', 'cheese', 'yogurt',
    'yoghurt',
  ],
  'en:gluten': [
    'buğday', 'gluten', 'arpa', 'çavdar', 'yulaf', 'irmik', 'bulgur', 'malt',
    'kamut', //
    'wheat', 'barley', 'rye', 'oat', 'semolina', 'spelt', 'durum', 'flour',
  ],
  'en:eggs': ['yumurta', 'albümin', 'ovalbümin', 'albumin', 'ovalbumin'],
  'en:peanuts': [
    'yer fıstığ', 'yer fıstık', 'peanut', 'groundnut', 'arachis', //
  ],
  'en:nuts': [
    'fındık', 'ceviz', 'badem', 'antep fıstığ', 'antep fıstık', 'kaju',
    'kuruyemiş', 'pekan', 'makadamya', 'kabuklu yemiş', 'sert kabuklu', //
    'hazelnut', 'walnut', 'almond', 'pistachio', 'cashew', 'pecan',
    'macadamia', 'tree nut',
  ],
  'en:soybeans': ['soyalı', 'soja', 'soybean', 'soy lecithin'],
  'en:fish': [
    'balık', 'somon', 'hamsi', 'sardalya', 'uskumru', 'ançüez', //
    'fish', 'salmon', 'tuna', 'anchov', 'sardine',
  ],
  'en:crustaceans': [
    'karides', 'yengeç', 'ıstakoz', 'kerevit', 'deniz kabuklu', //
    'shrimp', 'prawn', 'crab', 'lobster', 'crayfish', 'crustacean',
    'shellfish',
  ],
  'en:sesame-seeds': ['susam', 'tahin', 'sesame', 'tahini'],
  'en:mustard': ['hardal', 'mustard'],
  'en:celery': ['kereviz', 'celery'],
  'en:lupin': ['acı bakla', 'lupin', 'termiye', 'lupen'],
  'en:molluscs': [
    'midye', 'kalamar', 'ahtapot', 'istiridye', 'sübye', 'salyangoz', //
    'mussel', 'squid', 'octopus', 'oyster', 'clam', 'snail', 'calamari',
    'scallop', 'mollus', 'shellfish',
  ],
  'en:sulphur-dioxide-and-sulphites': [
    'sülfit', 'bisülfit', 'metabisülfit', 'kükürt dioksit', //
    'sulphite', 'sulfite', 'bisulphite', 'metabisulphite', 'sulphur dioxide',
    'sulfur dioxide',
  ],
};

/// Whole-word matches only (the word is too short or too common as a prefix:
/// `soy` and `soya` would hit `soyad`, `egg` `eggplant`, `cod` `code`; `un` is flour).
const Map<String, List<String>> kAllergenWords = {
  'en:gluten': ['un'],
  'en:eggs': ['egg', 'eggs'],
  'en:fish': ['cod'],
  'en:nuts': ['nut', 'nuts'],
  'en:soybeans': ['soy', 'soya'],
  'en:sulphur-dioxide-and-sulphites': [
    'so2',
    'e220',
    'e221',
    'e222',
    'e223',
    'e224',
    'e225',
    'e226',
    'e227',
    'e228',
  ],
};

/// Roots that cannot tell two allergens apart: a bare `fıstık` may be a
/// peanut (yer fıstığı) or a pistachio (antep fıstığı). Each listed allergen
/// the user chose is warned about. `yer fıstığı` / `antep fıstığı` are matched
/// by their own roots above and are removed before this check.
const Map<String, List<String>> kAllergenAmbiguousRoots = {
  'en:peanuts': ['fıstık', 'fıstığ'],
  'en:nuts': ['fıstık', 'fıstığ'],
};
