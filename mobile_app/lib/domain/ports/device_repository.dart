import '../entities/device_record.dart';

abstract class DeviceRepository {
  /// En son eşleştirilen gözlük; yoksa null.
  Future<DeviceRecord?> active();

  /// `hwId`'ye göre ekler ya da günceller; kimliği dolu kaydı döner.
  Future<DeviceRecord> save(DeviceRecord record);

  Future<void> markConnected({
    required int id,
    required DateTime at,
    String? firmware,
    int? protoVersion,
  });

  Future<void> updateBattery(int id, int percent);

  Future<void> remove(int id);
}

/// Parola gibi gizli değerlerin güvenli deposu (Android Keystore / iOS Keychain).
abstract class SecretStore {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> delete(String key);
}
