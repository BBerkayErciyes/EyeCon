import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/diagnostics/scan_observers.dart';
import '../../application/product/product_lookup_controller.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../data/mocks/mock_product_info_port.dart';
import '../../data/product/cached_product_info.dart';
import '../../data/product/open_food_facts_adapter.dart';
import '../../domain/ports/product_info_port.dart';
import '../app_environment.dart';
import '../app_version.dart';

/// In memory by default; `main()` overrides with the SQLite table.
final productCacheProvider = Provider<ProductCacheRepository>(
  (ref) => InMemoryProductCache(),
);

final productHttpClientProvider = Provider<ProductHttpClient>(
  (ref) => DartIoProductHttpClient(),
);

/// Contact part of the Open Food Facts User-Agent, from
/// `--dart-define=EYECON_CONTACT=<address>`. Never hard-coded: the default is
/// the placeholder, which leaves the feature unusable.
final productContactProvider = Provider<String>(
  (ref) => const String.fromEnvironment(
    'EYECON_CONTACT',
    defaultValue: kProductLookupContact,
  ),
);

/// A real contact is configured (or the mock environment, which never touches
/// the network). Tests override this or the port.
final productLookupConfiguredProvider = Provider<bool>(
  (ref) =>
      ref.watch(appEnvironmentProvider) == AppEnvironment.mock ||
      isProductContactConfigured(ref.watch(productContactProvider)),
);

/// Network adapter wrapped by the cache. Tests override the HTTP client.
final productInfoPortProvider = Provider<ProductInfoPort>((ref) {
  // The mock environment never touches the network.
  if (ref.watch(appEnvironmentProvider) == AppEnvironment.mock) {
    return MockProductInfoPort();
  }

  return CachedProductInfo(
    source: OpenFoodFactsAdapter(
      http: ref.watch(productHttpClientProvider),
      userAgent: eyeconUserAgent(appVersion, ref.watch(productContactProvider)),
    ),
    cache: ref.watch(productCacheProvider),
    onHit: () => productCacheHitObserver?.call(),
  );
});

final productLookupControllerProvider = Provider<ProductLookupController>(
  (ref) => ProductLookupController(
    port: ref.watch(productInfoPortProvider),
    settings: () => ref.read(userSettingsControllerProvider),
    configured: () => ref.read(productLookupConfiguredProvider),
  ),
);
