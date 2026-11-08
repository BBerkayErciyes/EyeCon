import '../../domain/entities/device_record.dart';
import '../../domain/ports/device_repository.dart';

class DeviceCredentials {
  final String ssid;
  final String passphrase;

  const DeviceCredentials({required this.ssid, required this.passphrase});
}

/// Eşleşmiş gözlüğün SSID'si SQLite'ta (`Device`), parolası güvenli depoda
/// tutulur; `Device.psk_key` ikisini bağlar. Parola hiçbir zaman SQLite'a yazılmaz.
class PairedDeviceStore {
  final DeviceRepository _devices;
  final SecretStore _secrets;
  final DateTime Function() _clock;

  PairedDeviceStore({
    required DeviceRepository devices,
    required SecretStore secrets,
    DateTime Function()? clock,
  })  : _devices = devices,
        _secrets = secrets,
        _clock = clock ?? DateTime.now;

  static String secretKey(String ssid) => 'device_psk:$ssid';

  Future<DeviceRecord?> active() => _devices.active();

  /// Etkin gözlüğün bağlantı bilgileri; gözlük ya da parola yoksa null.
  Future<DeviceCredentials?> credentials() async {
    final device = await _devices.active();
    final key = device?.pskKey;

    if (device == null || key == null) return null;

    final passphrase = await _secrets.read(key);

    if (passphrase == null) return null;

    return DeviceCredentials(ssid: device.ssid, passphrase: passphrase);
  }

  /// Gözlüğü eşleştirir (aynı SSID ise parolasını günceller). Doğrulamayı
  /// çağıran yapar (`validateWifiCredentials`).
  Future<DeviceRecord> save({
    required String ssid,
    required String passphrase,
  }) async {
    final name = ssid.trim();
    final key = secretKey(name);

    // Önce parola, sonra kayıt: kayıt varsa parolası da vardır.
    await _secrets.write(key, passphrase);

    return _devices.save(
      DeviceRecord(hwId: name, ssid: name, pskKey: key, pairedAt: _clock()),
    );
  }

  /// Etkin gözlüğü ve parolasını siler.
  Future<void> forget() async {
    final device = await _devices.active();

    if (device == null) return;

    final key = device.pskKey;

    if (key != null) await _secrets.delete(key);

    final id = device.id;

    if (id != null) await _devices.remove(id);
  }

  Future<void> markConnected({String? firmware, int? protoVersion}) async {
    final id = (await _devices.active())?.id;

    if (id == null) return;

    await _devices.markConnected(
      id: id,
      at: _clock(),
      firmware: firmware,
      protoVersion: protoVersion,
    );
  }

  Future<void> recordBattery(int percent) async {
    final id = (await _devices.active())?.id;

    if (id != null) await _devices.updateBattery(id, percent);
  }
}
