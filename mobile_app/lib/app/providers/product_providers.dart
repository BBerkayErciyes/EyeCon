import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/product/product_lookup_controller.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../data/product/cached_product_info.dart';
import '../../data/product/open_food_facts_adapter.dart';
import '../../domain/ports/product_info_port.dart';
import '../app_version.dart';

/// In memory by default; `main()` overrides with the SQLite table.
final productCacheProvider = Provider<ProductCacheRepository>(
  (ref) => InMemoryProductCache(),
);

final productHttpClientProvider = Provider<ProductHttpClient>(
  (ref) => DartIoProductHttpClient(),
);

/// Network adapter wrapped by the cache. Tests override the HTTP client.
final productInfoPortProvider = Provider<ProductInfoPort>(
  (ref) => CachedProductInfo(
    source: OpenFoodFactsAdapter(
      http: ref.watch(productHttpClientProvider),
      userAgent: eyeconUserAgent(appVersion),
    ),
    cache: ref.watch(productCacheProvider),
  ),
);

final productLookupControllerProvider = Provider<ProductLookupController>(
  (ref) => ProductLookupController(
    port: ref.watch(productInfoPortProvider),
    settings: () => ref.read(userSettingsControllerProvider),
  ),
);
