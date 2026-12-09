import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../domain/entities/product_info.dart';
import '../../domain/ports/product_info_port.dart';
import '../../domain/services/allergen_labels.dart';

/// Contact part of the User-Agent. PLACEHOLDER: Open Food Facts asks for a real
/// contact; replace with the project's address before any release use.
const String kProductLookupContact = 'contact-placeholder@example.invalid';

/// True when [contact] is a real, non-placeholder value.
bool isProductContactConfigured(String contact) =>
    contact.trim().isNotEmpty && contact.trim() != kProductLookupContact;

/// `EyeCon/<appVersion> (<contact>)`.
String eyeconUserAgent(
  String appVersion, [
  String contact = kProductLookupContact,
]) => 'EyeCon/$appVersion ($contact)';

class ProductHttpResponse {
  final int statusCode;
  final String body;

  /// Network the request left through (`mobil` for the native mobile-data
  /// client); null: the process default. Developer screen only.
  final String? network;

  const ProductHttpResponse(this.statusCode, this.body, {this.network});
}

/// Minimal HTTP seam so tests never touch the network.
abstract class ProductHttpClient {
  Future<ProductHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
  });
}

/// `dart:io` implementation (no extra dependency).
class DartIoProductHttpClient implements ProductHttpClient {
  @override
  Future<ProductHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;

    try {
      final request = await client.getUrl(uri).timeout(timeout);

      headers.forEach(request.headers.set);

      final response = await request.close().timeout(timeout);
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(timeout);

      return ProductHttpResponse(response.statusCode, body);
    } finally {
      client.close(force: true);
    }
  }
}

/// Client-side limit: at most [maxQueries] per [window].
class QueryRateLimiter {
  final int maxQueries;
  final Duration window;
  final DateTime Function() _clock;
  final List<DateTime> _recent = [];

  QueryRateLimiter({
    this.maxQueries = 10,
    this.window = const Duration(minutes: 1),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// True and counted when a query may go out now.
  bool tryAcquire() {
    final now = _clock();

    _recent.removeWhere((t) => now.difference(t) >= window);

    if (_recent.length >= maxQueries) return false;

    _recent.add(now);

    return true;
  }
}

/// Open Food Facts API v2, key-less, read only. Field names (`product_name`,
/// `brands`, `allergens_tags`, `traces_tags`, `ingredients_text`, `status`) were
/// checked against six live responses (see `test/fixtures/off/`): all present,
/// tags look like `en:milk`, an unknown barcode answers HTTP 404 with
/// `status: 0`, and a product without allergens has `allergens_tags: []`.
class OpenFoodFactsAdapter implements ProductInfoPort {
  static const String host = 'world.openfoodfacts.org';
  static const String fields =
      'product_name,brands,allergens_tags,traces_tags,ingredients_text,'
      'ingredients_text_tr';

  final ProductHttpClient _http;
  final String userAgent;
  final Duration timeout;
  final QueryRateLimiter _limiter;

  OpenFoodFactsAdapter({
    required ProductHttpClient http,
    required this.userAgent,
    this.timeout = const Duration(seconds: 5),
    QueryRateLimiter? limiter,
  }) : _http = http,
       _limiter = limiter ?? QueryRateLimiter();

  static final RegExp _barcodePattern = RegExp(r'^\d{6,14}$');

  @override
  Future<ProductInfoResult> lookup(String barcode) async {
    final code = barcode.trim();

    // Only digits go into the URL path.
    if (!_barcodePattern.hasMatch(code)) return const ProductNotFound();

    if (!_limiter.tryAcquire()) {
      return const ProductLookupFailure(ProductLookupFailureReason.rateLimited);
    }

    final uri = Uri.https(host, '/api/v2/product/$code', {'fields': fields});

    final ProductHttpResponse response;

    try {
      response = await _http.get(
        uri,
        headers: {'User-Agent': userAgent, 'Accept': 'application/json'},
        timeout: timeout,
      );
    } on TimeoutException {
      return const ProductLookupFailure(ProductLookupFailureReason.timeout);
    } on SocketException {
      return const ProductNetworkUnavailable();
    } on HandshakeException {
      return const ProductNetworkUnavailable();
    } on HttpException {
      return const ProductNetworkUnavailable();
    } catch (_) {
      return const ProductLookupFailure(ProductLookupFailureReason.badResponse);
    }

    return _fromResponse(code, response);
  }

  ProductInfoResult _fromResponse(String code, ProductHttpResponse response) {
    final status = response.statusCode;

    if (status == 429) {
      return const ProductLookupFailure(ProductLookupFailureReason.rateLimited);
    }

    if (status >= 500) {
      return const ProductLookupFailure(
        ProductLookupFailureReason.serviceUnavailable,
      );
    }

    if (status == 404) return const ProductNotFound();

    if (status != 200) {
      return const ProductLookupFailure(ProductLookupFailureReason.badResponse);
    }

    try {
      final decoded = jsonDecode(response.body);

      if (decoded is! Map) {
        return const ProductLookupFailure(
          ProductLookupFailureReason.badResponse,
        );
      }

      final product = decoded['product'];

      if (decoded['status'] == 0 || product is! Map) {
        return const ProductNotFound();
      }

      return ProductFound(
        barcode: code,
        name: _text(product['product_name']),
        brand: _text(product['brands']),
        allergenTags: normalizeAllergenTags(_tags(product['allergens_tags'])),
        traceTags: normalizeAllergenTags(_tags(product['traces_tags'])),
        // The Turkish text is preferred: the allergen matcher knows Turkish
        // and English words, but the Turkish label is what the user holds.
        ingredientsText:
            _text(product['ingredients_text_tr']) ??
            _text(product['ingredients_text']),
      );
    } catch (_) {
      return const ProductLookupFailure(ProductLookupFailureReason.badResponse);
    }
  }

  static String? _text(Object? raw) {
    if (raw is! String) return null;

    final trimmed = raw.trim();

    return trimmed.isEmpty ? null : trimmed;
  }

  static Iterable<String> _tags(Object? raw) =>
      raw is List ? raw.whereType<String>() : const [];
}
