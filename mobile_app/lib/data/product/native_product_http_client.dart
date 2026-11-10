import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'open_food_facts_adapter.dart';

/// Android + glasses: the process is bound to the glasses' SoftAP (no
/// internet), so the product lookup goes out over MOBILE DATA through
/// `ProductHttp.kt` (`eyecon/product_lookup_http`). Errors map onto the
/// exceptions [OpenFoodFactsAdapter] already classifies: no mobile data ->
/// [SocketException] ("ağ yok"), deadline -> [TimeoutException]; anything else
/// -> a plain [Exception] ("diğer hata"). Messages never carry the URL.
class NativeProductHttpClient implements ProductHttpClient {
  static const MethodChannel defaultChannel = MethodChannel(
    'eyecon/product_lookup_http',
  );

  /// The native side has the same deadline; this margin lets its answer win.
  static const Duration margin = Duration(milliseconds: 500);

  final MethodChannel _channel;

  NativeProductHttpClient({MethodChannel? channel})
    : _channel = channel ?? defaultChannel;

  @override
  Future<ProductHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
  }) async {
    try {
      final raw = await _channel
          .invokeMapMethod<String, Object?>('get', {
            'url': uri.toString(),
            'headers': headers,
            'timeoutMs': timeout.inMilliseconds,
          })
          .timeout(timeout + margin);

      if (raw == null) throw Exception('empty native answer');

      return ProductHttpResponse(
        (raw['status'] as num).toInt(),
        raw['body'] as String? ?? '',
        network: raw['network'] as String?,
      );
    } on TimeoutException {
      // Release the mobile data request now rather than at its own deadline.
      unawaited(_release());

      throw TimeoutException('product lookup');
    } on PlatformException catch (error) {
      switch (error.code) {
        case 'no_network':
          throw const SocketException('mobile data unavailable');
        case 'timeout':
          throw TimeoutException('product lookup');
        default:
          throw Exception('native product lookup failed');
      }
    }
  }

  Future<void> _release() async {
    try {
      await _channel.invokeMethod<void>('cancel');
    } catch (_) {
      // Nothing to release.
    }
  }
}
