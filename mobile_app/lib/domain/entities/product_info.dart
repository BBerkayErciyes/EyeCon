/// Result of a product lookup by barcode (Open Food Facts or the cache).
sealed class ProductInfoResult {
  const ProductInfoResult();
}

/// The product exists in the database.
///
/// [allergenTags] and [traceTags] are normalized lowercase tags such as
/// `en:milk`. An EMPTY [allergenTags] means "no allergen information"
/// ([hasAllergenInfo] is false): it is NEVER read as "contains no allergens",
/// because the data is volunteer-contributed and an empty field usually just
/// means nobody filled it in.
class ProductFound extends ProductInfoResult {
  final String barcode;
  final String? name;
  final String? brand;
  final List<String> allergenTags;
  final List<String> traceTags;
  final String? ingredientsText;

  const ProductFound({
    required this.barcode,
    this.name,
    this.brand,
    this.allergenTags = const [],
    this.traceTags = const [],
    this.ingredientsText,
  });

  bool get hasAllergenInfo => allergenTags.isNotEmpty;

  Map<String, Object?> toJson() => {
    'barcode': barcode,
    'name': name,
    'brand': brand,
    'allergens': allergenTags,
    'traces': traceTags,
    'ingredients': ingredientsText,
  };

  factory ProductFound.fromJson(Map<String, Object?> json) => ProductFound(
    barcode: json['barcode'] as String? ?? '',
    name: json['name'] as String?,
    brand: json['brand'] as String?,
    allergenTags: _strings(json['allergens']),
    traceTags: _strings(json['traces']),
    ingredientsText: json['ingredients'] as String?,
  );

  static List<String> _strings(Object? raw) => raw is List
      ? [
          for (final e in raw)
            if (e is String) e,
        ]
      : const [];
}

/// The database has no such product.
class ProductNotFound extends ProductInfoResult {
  const ProductNotFound();
}

/// No internet (also when the phone is bound to the glasses' Wi-Fi).
class ProductNetworkUnavailable extends ProductInfoResult {
  const ProductNetworkUnavailable();
}

enum ProductLookupFailureReason {
  /// Our own limit (10 queries per minute) or HTTP 429.
  rateLimited,

  /// HTTP 503 or another 5xx.
  serviceUnavailable,
  timeout,

  /// Unreadable or unexpected response.
  badResponse,
}

class ProductLookupFailure extends ProductInfoResult {
  final ProductLookupFailureReason reason;

  const ProductLookupFailure(this.reason);
}
