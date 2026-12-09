import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/db/app_database.dart';
import 'package:mobile_app/data/db/sqlite_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  final factory = databaseFactoryFfi;

  test('frame preview switch: default on, choice persists', () async {
    final db = await AppDatabase.open(
      factory: factory,
      path: inMemoryDatabasePath,
      singleInstance: false,
    );
    addTearDown(db.close);

    final repo = SqliteSettingsRepository(db);

    await repo.save(const UserSettings());
    expect((await repo.load()).framePreviewEnabled, isTrue);

    await repo.save(const UserSettings(framePreviewEnabled: false));
    expect((await repo.load()).framePreviewEnabled, isFalse);
  });

  test('v7 -> v8: existing settings kept, switch defaults to on', () async {
    final dir = await factory.getDatabasesPath();
    final path = '$dir/fp_${DateTime.now().microsecondsSinceEpoch}.db';

    addTearDown(() => factory.deleteDatabase(path));

    final v7 = await AppDatabase.open(
      factory: factory,
      path: path,
      migrations: schemaMigrations.take(7).toList(),
      singleInstance: false,
    );

    await v7.insert('UserSettings', {
      'id': 1,
      'tts_rate': 0.8,
      'tts_volume': 1.0,
      'haptic_intensity': 100,
      'last_user_mode': 0,
      'emergency_name': 'Test',
      'updated_at': 0,
    });
    await v7.close();

    final v8 = await AppDatabase.open(
      factory: factory,
      path: path,
      singleInstance: false,
    );
    addTearDown(v8.close);

    final loaded = await SqliteSettingsRepository(v8).load();

    expect(await v8.getVersion(), 10);
    expect(loaded.ttsRate, 0.8);
    expect(loaded.emergencyName, 'Test');
    expect(loaded.framePreviewEnabled, isTrue);
  });
}
