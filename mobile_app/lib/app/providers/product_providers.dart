import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/diagnostics/product_lookup_self_test.dart';
import '../../application/diagnostics/scan_observers.dart';
import '../../application/product/product_lookup_controller.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../data/device/network_status.dart';
import '../../data/mocks/mock_product_info_port.dart';
import '../../data/product/native_product_http_client.dart';
import '../../data/product/cached_product_info.dart';
import '../../data/product/open_food_facts_adapter.dart';
import '../../domain/ports/product_info_port.dart';
import '../app_environment.dart';
import '../app_version.dart';
import 'device_providers.dart';
import 'metrics_providers.dart';

/// In memory by default; `main()` overrides with the SQLite table.
final productCacheProvider = Provider<ProductCacheRepository>(
  (ref) => InMemoryProductCache(),
);

/// Android with the glasses: the process is bound to the glasses' SoftAP (no
/// internet), so the lookup uses the native mobile-data client. Everything else
/// keeps the `dart:io` client.
ProductHttpClient selectProductHttpClient({
  required bool android,
  required bool glasses,
  required ProductHttpClient native,
  required ProductHttpClient fallback,
}) => android && glasses ? native : fallback;

final productHttpClientProvider = Provider<ProductHttpClient>(
  (ref) => selectProductHttpClient(
    android: Platform.isAndroid,
    glasses: ref.watch(glassesEnvironmentProvider),
    native: NativeProductHttpClient(),
    fallback: DartIoProductHttpClient(),
  ),
);

/// Developer screen: network facts (no SSID or password).
final networkStatusSourceProvider = Provider<NetworkStatusSource>(
  (ref) => defaultNetworkStatusSource(),
);

/// Developer "Ürün sorgusu testi" (fixed public barcode, production path).
final productLookupSelfTestProvider = Provider<ProductLookupSelfTest>(
  (ref) => ProductLookupSelfTest(
    http: ref.watch(productHttpClientProvider),
    userAgent: eyeconUserAgent(appVersion, ref.watch(productContactProvider)),
    log: ref.read(metricsLogProvider),
  ),
);

/// Contact part of the Open Food Facts User-Agent. Defaults to the project's
/// contact; `--dart-define=EYECON_CONTACT=<address>` overrides it. The lookup
/// itself still needs the user setting, which is off by default.
final productContactProvider = Provider<String>(
  (ref) => const String.fromEnvironment(
    'EYECON_CONTACT',
    defaultValue: kDefaultProductContact,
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
