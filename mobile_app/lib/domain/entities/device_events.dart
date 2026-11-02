/// Protokol v2 BUTTON_EVENT hareketleri (5 sn basılı tutma SOS'tur; ayrı olay).
enum ButtonGesture { single, double, triple }

enum ButtonSide { left, right }

class ButtonEvent {
  final ButtonSide side;
  final ButtonGesture gesture;
  final DateTime at;

  const ButtonEvent({
    required this.gesture,
    required this.at,
    this.side = ButtonSide.left,
  });
}

/// SOS_EVENT: 5 sn basılı tutma. Firmware, onay gelene kadar `attempt`
/// artırarak yeniden gönderir.
class SosEvent {
  final int attempt;
  final DateTime at;

  const SosEvent({required this.at, this.attempt = 1});
}

/// SOS_ACK sonucu (protokol: 0 arama yapıldı, 1 kullanıcı onayı bekleniyor,
/// 2 başarısız / doğrulanmış kişi yok).
enum SosOutcome { callPlaced, awaitingUser, failed }

/// STATUS: pil yüzdesi (`null` = bilinmiyor), şarj durumu ve Wi-Fi sinyal gücü
/// (RSSI, dBm; `null` = bilinmiyor).
class DeviceStatus {
  final int? batteryPercent;
  final bool charging;
  final int? rssiDbm;

  const DeviceStatus({
    this.batteryPercent,
    this.charging = false,
    this.rssiDbm,
  });
}
