import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/db/app_database.dart';
import 'package:mobile_app/data/db/sqlite_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  final factory = databaseFactoryFfi;

  test('yüksek karşıtlık: varsayılan null, seçim kalıcı', () async {
    final db = await AppDatabase.open(
      factory: factory,
      path: inMemoryDatabasePath,
      singleInstance: false,
    );
    addTearDown(db.close);

    final repo = SqliteSettingsRepository(db);

    await repo.save(const UserSettings());
    expect((await repo.load()).highContrast, isNull);

    await repo.save(const UserSettings(highContrast: true));
    expect((await repo.load()).highContrast, isTrue);

    await repo.save(const UserSettings(highContrast: false));
    expect((await repo.load()).highContrast, isFalse);
  });

  test('v4 -> v5: mevcut ayarlar korunur, yüksek karşıtlık null', () async {
    final dir = await factory.getDatabasesPath();
    final path = '$dir/hc_${DateTime.now().microsecondsSinceEpoch}.db';

    addTearDown(() => factory.deleteDatabase(path));

    final v4 = await AppDatabase.open(
      factory: factory,
      path: path,
      migrations: schemaMigrations.take(4).toList(),
      singleInstance: false,
    );

    await v4.insert('UserSettings', {
      'id': 1,
      'tts_rate': 0.9,
      'tts_volume': 1.0,
      'haptic_intensity': 100,
      'last_user_mode': 0,
      'emergency_name': 'Ayşe',
      'updated_at': 0,
    });
    await v4.close();

    final v5 = await AppDatabase.open(
      factory: factory,
      path: path,
      singleInstance: false,
    );
    addTearDown(v5.close);

    final loaded = await SqliteSettingsRepository(v5).load();

    expect(await v5.getVersion(), 5);
    expect(loaded.ttsRate, 0.9);
    expect(loaded.emergencyName, 'Ayşe');
    expect(loaded.highContrast, isNull);
  });

  test('copyWith: seçim korunur, eşitlik yüksek karşıtlığı içerir', () {
    const base = UserSettings(highContrast: true);

    expect(base.copyWith(ttsRate: 0.5).highContrast, isTrue);
    expect(base == const UserSettings(), isFalse);
  });
}
