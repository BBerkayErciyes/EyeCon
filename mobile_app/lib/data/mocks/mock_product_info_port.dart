import '../../domain/entities/product_info.dart';
import '../../domain/ports/product_info_port.dart';

/// Deterministic product lookup for `EYECON_ENV=mock` and tests: no network.
///
/// | Barcode         | Outcome                         |
/// |-----------------|---------------------------------|
/// | 8690000000011   | found, allergens milk + gluten, trace nuts |
/// | 8690000000028   | found, allergen field EMPTY     |
/// | 8690000000035   | not found                       |
/// | 8690000000042   | no network                      |
/// | anything else   | not found                       |
class MockProductInfoPort implements ProductInfoPort {
  static const String withAllergens = '8690000000011';
  static const String emptyAllergens = '8690000000028';
  static const String unknown = '8690000000035';
  static const String offline = '8690000000042';

  @override
  Future<ProductInfoResult> lookup(String barcode) async {
    switch (barcode.trim()) {
      case withAllergens:
        return const ProductFound(
          barcode: withAllergens,
          name: 'Sütlü Çikolata',
          brand: 'Örnek Marka',
          allergenTags: ['en:gluten', 'en:milk'],
          traceTags: ['en:nuts'],
          ingredientsText: 'şeker, süt tozu, buğday unu',
        );
      case emptyAllergens:
        return const ProductFound(
          barcode: emptyAllergens,
          name: 'Sade Bisküvi',
          brand: 'Örnek Marka',
        );
      case offline:
        return const ProductNetworkUnavailable();
      default:
        return const ProductNotFound();
    }
  }
}
