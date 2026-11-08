import '../../domain/entities/device_record.dart';
import '../../domain/ports/device_repository.dart';

class InMemoryDeviceRepository implements DeviceRepository {
  final List<DeviceRecord> records = [];
  int _nextId = 1;

  @override
  Future<DeviceRecord?> active() async {
    if (records.isEmpty) return null;

    final sorted = [...records]
      ..sort((a, b) {
        final byTime = b.pairedAt.compareTo(a.pairedAt);

        return byTime != 0 ? byTime : (b.id ?? 0).compareTo(a.id ?? 0);
      });

    return sorted.first;
  }

  @override
  Future<DeviceRecord> save(DeviceRecord record) async {
    final index = records.indexWhere((r) => r.hwId == record.hwId);
    final saved = _copy(record, id: index >= 0 ? records[index].id : _nextId++);

    if (index >= 0) {
      records[index] = saved;
    } else {
      records.add(saved);
    }

    return saved;
  }

  @override
  Future<void> markConnected({
    required int id,
    required DateTime at,
    String? firmware,
    int? protoVersion,
  }) async {
    _replace(
      id,
      (r) => _copy(
        r,
        lastConnectedAt: at,
        firmware: firmware,
        protoVersion: protoVersion,
      ),
    );
  }

  @override
  Future<void> updateBattery(int id, int percent) async =>
      _replace(id, (r) => _copy(r, lastBatteryPercent: percent));

  @override
  Future<void> remove(int id) async => records.removeWhere((r) => r.id == id);

  void _replace(int id, DeviceRecord Function(DeviceRecord) change) {
    final index = records.indexWhere((r) => r.id == id);

    if (index >= 0) records[index] = change(records[index]);
  }

  DeviceRecord _copy(
    DeviceRecord r, {
    int? id,
    DateTime? lastConnectedAt,
    String? firmware,
    int? protoVersion,
    int? lastBatteryPercent,
  }) {
    return DeviceRecord(
      id: id ?? r.id,
      hwId: r.hwId,
      ssid: r.ssid,
      pskKey: r.pskKey,
      firmware: firmware ?? r.firmware,
      protoVersion: protoVersion ?? r.protoVersion,
      pairedAt: r.pairedAt,
      lastConnectedAt: lastConnectedAt ?? r.lastConnectedAt,
      lastBatteryPercent: lastBatteryPercent ?? r.lastBatteryPercent,
    );
  }
}

class InMemorySecretStore implements SecretStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}
