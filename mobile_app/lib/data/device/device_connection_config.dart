import 'websocket_client_link.dart';

/// Gözlük ağ katılım modu (`EYECON_NET`).
enum DeviceNetMode {
  /// Varsayılan: kayıtlı SSID/parolayla gözlüğün SoftAP ağına katıl.
  wifi,

  /// Geliştirme: ağa katılma ve kayıtlı gözlük şartını atla; doğrudan URI'ye bağlan.
  none,
}

/// Cihaz modu bağlantı ayarı (`EYECON_DEVICE_URI`, `EYECON_NET`).
///
/// Geliştirici bu ayarlarla uygulamayı bilgisayardaki sahte ESP32'ye yöneltir
/// (docs/device_mode_mock_plan.md). Release derlemesinde geçersiz kılmalar
/// **yok sayılır**; varsayılanlar her zaman geçerlidir.
class DeviceConnectionConfig {
  final Uri uri;
  final DeviceNetMode netMode;

  /// `true` ise varsayılandan farklı bir ayar etkindir.
  final bool overridden;

  const DeviceConnectionConfig._(this.uri, this.netMode, this.overridden);

  /// Varsayılan: `ws://192.168.4.1:8765/ws` ve Wi-Fi katılımı.
  factory DeviceConnectionConfig.defaults() => DeviceConnectionConfig._(
    WebSocketClientLink.defaultUri,
    DeviceNetMode.wifi,
    false,
  );

  /// Açık değerlerden kurar. Boş `uri` / `net` varsayılan demektir.
  ///
  /// [isRelease] `true` ise (kReleaseMode) girdiler doğrulanmadan yok sayılır.
  /// Geçersiz değer (ws/wss dışı şema, bilinmeyen `net`) `ArgumentError` fırlatır.
  factory DeviceConnectionConfig({
    String uri = '',
    String net = '',
    required bool isRelease,
  }) {
    if (isRelease) return DeviceConnectionConfig.defaults();

    final parsedUri = uri.isEmpty
        ? WebSocketClientLink.defaultUri
        : _parseUri(uri);
    final mode = _parseNet(net);

    return DeviceConnectionConfig._(
      parsedUri,
      mode,
      uri.isNotEmpty || mode != DeviceNetMode.wifi,
    );
  }

  /// `--dart-define=EYECON_DEVICE_URI=... --dart-define=EYECON_NET=wifi|none`.
  factory DeviceConnectionConfig.fromEnvironment({required bool isRelease}) {
    return DeviceConnectionConfig(
      uri: const String.fromEnvironment('EYECON_DEVICE_URI'),
      net: const String.fromEnvironment('EYECON_NET'),
      isRelease: isRelease,
    );
  }

  bool get skipNetwork => netMode == DeviceNetMode.none;

  /// Geçersiz kılma etkinken günlüğe yazılacak açık uyarı; yoksa `null`.
  String? get warning => overridden
      ? 'UYARI: cihaz bağlantısı geçersiz kılındı (geliştirme): '
            'uri=$uri, net=${netMode.name}'
      : null;

  static Uri _parseUri(String value) {
    final Uri parsed;

    try {
      parsed = Uri.parse(value);
    } on FormatException {
      throw ArgumentError.value(
        value,
        'EYECON_DEVICE_URI',
        'geçerli bir URI değil',
      );
    }

    if ((parsed.scheme != 'ws' && parsed.scheme != 'wss') ||
        parsed.host.isEmpty) {
      throw ArgumentError.value(
        value,
        'EYECON_DEVICE_URI',
        'yalnızca host içeren ws:// veya wss:// adresleri kabul edilir',
      );
    }

    return parsed;
  }

  static DeviceNetMode _parseNet(String value) {
    switch (value) {
      case '':
      case 'wifi':
        return DeviceNetMode.wifi;
      case 'none':
        return DeviceNetMode.none;
      default:
        throw ArgumentError.value(
          value,
          'EYECON_NET',
          '"wifi" ya da "none" olmalı',
        );
    }
  }
}
