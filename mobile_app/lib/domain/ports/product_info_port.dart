import '../entities/product_info.dart';

/// Looks up a product by barcode. Never throws: every outcome is a typed
/// [ProductInfoResult].
abstract class ProductInfoPort {
  Future<ProductInfoResult> lookup(String barcode);
}

/// One cached lookup outcome.
class ProductCacheEntry {
  final String barcode;

  /// A [ProductFound] (with data) or a [ProductNotFound] (`found == false`).
  final ProductInfoResult result;
  final DateTime storedAt;

  const ProductCacheEntry({
    required this.barcode,
    required this.result,
    required this.storedAt,
  });
}

/// Persistent cache of lookups. Only found / not-found outcomes are stored.
abstract class ProductCacheRepository {
  Future<ProductCacheEntry?> get(String barcode);

  Future<void> put(ProductCacheEntry entry);

  Future<void> clear();
}
