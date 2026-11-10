import '../../data/product/open_food_facts_adapter.dart';
import '../../domain/entities/product_info.dart';

/// A fixed, public Open Food Facts barcode. It is the ONLY barcode the developer
/// test sends or logs; barcodes the user scans are never written anywhere.
const String kProductSelfTestBarcode = '3017620422003';

enum ProductSelfTestClass { found, notFound, noNetwork, timeout, otherFailure }

class ProductSelfTestReport {
  final ProductSelfTestClass result;
  final int ms;

  /// HTTP status of the answer; null when no answer arrived.
  final int? statusCode;

  /// `mobil` (native mobile-data client) or `varsayılan` (process default).
  final String network;
  final String? productName;
  final List<String> allergenTags;
  final List<String> traceTags;

  const ProductSelfTestReport({
    required this.result,
    required this.ms,
    this.statusCode,
    this.network = 'varsayılan',
    this.productName,
    this.allergenTags = const [],
    this.traceTags = const [],
  });
}

/// Developer "Ürün sorgusu testi": runs the PRODUCTION lookup path (the same
/// [ProductHttpClient] the app selects: native mobile data on Android with
/// glasses, `dart:io` otherwise, the same adapter, user-agent and 5 s deadline)
/// for the fixed public barcode. The cache is skipped on purpose, otherwise a
/// second press would only show a cache hit.
class ProductLookupSelfTest {
  final ProductHttpClient _http;
  final String _userAgent;
  final void Function(String line)? _log;

  ProductLookupSelfTest({
    required ProductHttpClient http,
    required String userAgent,
    void Function(String line)? log,
  }) : _http = http,
       _userAgent = userAgent,
       _log = log;

  Future<ProductSelfTestReport> run() async {
    final recorder = _Recorder(_http);
    final adapter = OpenFoodFactsAdapter(
      http: recorder,
      userAgent: _userAgent,
      limiter: QueryRateLimiter(maxQueries: 1000),
    );
    final watch = Stopwatch()..start();
    final result = await adapter.lookup(kProductSelfTestBarcode);
    final ms = watch.elapsedMilliseconds;
    final network = recorder.network ?? 'varsayılan';

    final report = switch (result) {
      ProductFound() => ProductSelfTestReport(
        result: ProductSelfTestClass.found,
        ms: ms,
        statusCode: recorder.status,
        network: network,
        productName: result.name,
        allergenTags: result.allergenTags,
        traceTags: result.traceTags,
      ),
      ProductNotFound() => ProductSelfTestReport(
        result: ProductSelfTestClass.notFound,
        ms: ms,
        statusCode: recorder.status,
        network: network,
      ),
      ProductNetworkUnavailable() => ProductSelfTestReport(
        result: ProductSelfTestClass.noNetwork,
        ms: ms,
        network: network,
      ),
      ProductLookupFailure(:final reason) => ProductSelfTestReport(
        result: reason == ProductLookupFailureReason.timeout
            ? ProductSelfTestClass.timeout
            : ProductSelfTestClass.otherFailure,
        ms: ms,
        statusCode: recorder.status,
        network: network,
      ),
    };

    _log?.call(
      '[PRODUCT] test barkod=$kProductSelfTestBarcode '
      'sonuc=${report.result.name} ms=$ms durum=${report.statusCode} '
      'ag=${report.network}',
    );

    return report;
  }
}

class _Recorder implements ProductHttpClient {
  final ProductHttpClient _inner;
  int? status;
  String? network;

  _Recorder(this._inner);

  @override
  Future<ProductHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
  }) async {
    final response = await _inner.get(uri, headers: headers, timeout: timeout);

    status = response.statusCode;
    network = response.network;

    return response;
  }
}

String productSelfTestClassText(ProductSelfTestClass c) => switch (c) {
  ProductSelfTestClass.found => 'bulundu',
  ProductSelfTestClass.notFound => 'bulunamadı',
  ProductSelfTestClass.noNetwork => 'ağ yok',
  ProductSelfTestClass.timeout => 'zaman aşımı',
  ProductSelfTestClass.otherFailure => 'diğer hata',
};
