import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// What the developer screen shows about the network. No SSID, password or
/// address.
class NetworkStatusInfo {
  /// `mobil`, `wifi`, `diğer`, `yok`.
  final String defaultType;
  final bool mobileAvailable;

  /// The process is bound to the glasses' Wi-Fi (`bindProcessToNetwork`).
  final bool processBoundToWifi;
  final DateTime? lastChange;

  const NetworkStatusInfo({
    required this.defaultType,
    required this.mobileAvailable,
    required this.processBoundToWifi,
    this.lastChange,
  });

  static const NetworkStatusInfo unknown = NetworkStatusInfo(
    defaultType: 'bilinmiyor',
    mobileAvailable: false,
    processBoundToWifi: false,
  );

  factory NetworkStatusInfo.fromMap(Map<Object?, Object?> map) {
    final ms = map['lastChangeMs'];

    return NetworkStatusInfo(
      defaultType: map['defaultType'] as String? ?? 'bilinmiyor',
      mobileAvailable: map['mobileAvailable'] == true,
      processBoundToWifi: map['processBoundToWifi'] == true,
      lastChange: ms is num
          ? DateTime.fromMillisecondsSinceEpoch(ms.toInt())
          : null,
    );
  }
}

abstract class NetworkStatusSource {
  Future<NetworkStatusInfo> read();
}

/// Android: `ProductHttp.networkStatus` on `eyecon/product_lookup_http`.
class AndroidNetworkStatusSource implements NetworkStatusSource {
  final MethodChannel _channel;

  AndroidNetworkStatusSource({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('eyecon/product_lookup_http');

  @override
  Future<NetworkStatusInfo> read() async {
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>(
        'networkStatus',
      );

      return raw == null
          ? NetworkStatusInfo.unknown
          : NetworkStatusInfo.fromMap(raw);
    } catch (_) {
      return NetworkStatusInfo.unknown;
    }
  }
}

/// Other platforms: no probe.
class UnknownNetworkStatusSource implements NetworkStatusSource {
  @override
  Future<NetworkStatusInfo> read() async => NetworkStatusInfo.unknown;
}

NetworkStatusSource defaultNetworkStatusSource() => Platform.isAndroid
    ? AndroidNetworkStatusSource()
    : UnknownNetworkStatusSource();
