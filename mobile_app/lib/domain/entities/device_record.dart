/// `Device` tablosunun bir satırı: eşleşmiş gözlük. Parola burada tutulmaz;
/// `pskKey`, güvenli depodaki (Keystore/Keychain) girdinin anahtarıdır.
class DeviceRecord {
  final int? id;

  /// Benzersiz kimlik. HELLO henüz MAC bildirmediğinden SSID kullanılır.
  final String hwId;
  final String ssid;
  final String? pskKey;
  final String? firmware;
  final int? protoVersion;
  final DateTime pairedAt;
  final DateTime? lastConnectedAt;
  final int? lastBatteryPercent;

  const DeviceRecord({
    required this.hwId,
    required this.ssid,
    required this.pairedAt,
    this.id,
    this.pskKey,
    this.firmware,
    this.protoVersion,
    this.lastConnectedAt,
    this.lastBatteryPercent,
  });
}
