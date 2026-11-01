import 'package:sqflite/sqflite.dart';

import '../../domain/entities/device_record.dart';
import '../../domain/ports/device_repository.dart';

class SqliteDeviceRepository implements DeviceRepository {
  final Database _db;

  SqliteDeviceRepository(this._db);

  @override
  Future<DeviceRecord?> active() async {
    final rows = await _db.query(
      'Device',
      orderBy: 'paired_at DESC, id DESC',
      limit: 1,
    );

    return rows.isEmpty ? null : _fromRow(rows.single);
  }

  @override
  Future<DeviceRecord> save(DeviceRecord record) async {
    final values = <String, Object?>{
      'hw_id': record.hwId,
      'ssid': record.ssid,
      'psk_key': record.pskKey,
      'paired_at': record.pairedAt.millisecondsSinceEpoch,
    };

    final updated = await _db.update(
      'Device',
      values,
      where: 'hw_id = ?',
      whereArgs: [record.hwId],
    );

    if (updated == 0) await _db.insert('Device', values);

    final rows = await _db.query(
      'Device',
      where: 'hw_id = ?',
      whereArgs: [record.hwId],
    );

    return _fromRow(rows.single);
  }

  @override
  Future<void> markConnected({
    required int id,
    required DateTime at,
    String? firmware,
    int? protoVersion,
  }) async {
    await _db.update(
      'Device',
      <String, Object?>{
        'last_connected_at': at.millisecondsSinceEpoch,
        'firmware': ?firmware,
        'proto_version': ?protoVersion,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  @override
  Future<void> updateBattery(int id, int percent) async {
    await _db.update(
      'Device',
      {'last_battery_pct': percent},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  @override
  Future<void> remove(int id) async {
    await _db.delete('Device', where: 'id = ?', whereArgs: [id]);
  }

  DeviceRecord _fromRow(Map<String, Object?> row) {
    final connected = row['last_connected_at'] as int?;

    return DeviceRecord(
      id: row['id'] as int,
      hwId: row['hw_id'] as String,
      ssid: row['ssid'] as String,
      pskKey: row['psk_key'] as String?,
      firmware: row['firmware'] as String?,
      protoVersion: row['proto_version'] as int?,
      pairedAt: DateTime.fromMillisecondsSinceEpoch(row['paired_at'] as int),
      lastConnectedAt: connected == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(connected),
      lastBatteryPercent: row['last_battery_pct'] as int?,
    );
  }
}
