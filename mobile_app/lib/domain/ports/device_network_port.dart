enum NetworkState {
  /// Ağ istenmedi (ya da bırakıldı).
  idle,

  /// Gözlüğün SoftAP ağına katılınıyor (Android'de kullanıcıya sistem penceresi çıkabilir).
  joining,

  /// Ağa katılındı; gözlüğe ulaşılabilir.
  joined,

  /// Katılım sonrası ağ kayboldu (gözlük uzaklaştı / kapandı). Sistem ağ geri
  /// gelince yeniden `joined` bildirir.
  lost,

  /// Katılım başarısız oldu.
  failed,
}

/// `join` başarısızlığı. `reason`: `unsupported` (API < 29 ya da platform yok),
/// `unavailable`, `denied`, `invalid`, `cancelled` (bekleyen istek `leave` ya da
/// yeni bir `join` ile kaldırıldı). `timeout` Android tarafından üretilmez
/// (zaman aşımı da `unavailable` gelir); yalnızca uyumluluk için tanınır.
/// `message` sabit bir metindir; SSID ya da parola içermez.
class NetworkJoinException implements Exception {
  final String reason;
  final String message;

  const NetworkJoinException(this.reason, this.message);

  @override
  String toString() => message;
}

/// Gözlüğün Wi-Fi erişim noktasına (SoftAP) katılır ve süreci o ağa bağlar;
/// internet yokken de `192.168.4.1`'e ulaşılabilmesi içindir
/// (docs/architecture_plan.md §5, seçenek A: Android'de `WifiNetworkSpecifier` +
/// `bindProcessToNetwork`). Ağa bağlıyken uygulamanın tüm trafiği o ağdan gider;
/// bu MVP'de bir sorun değildir (SOS hücresel sesli aramadır).
abstract class DeviceNetworkPort {
  NetworkState get state;

  Stream<NetworkState> get states;

  /// Katılım tamamlanınca döner; başarısızlıkta `NetworkJoinException` fırlatır.
  Future<void> join({required String ssid, required String passphrase});

  Future<void> leave();
}
