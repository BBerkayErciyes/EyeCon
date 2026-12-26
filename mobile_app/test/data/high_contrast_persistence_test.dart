import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/db/app_database.dart';
import 'package:mobile_app/data/db/sqlite_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Screen appearance (dark / light) persistence. The file keeps its old name
/// because it replaces the high-contrast switch it used to test.
void main() {
  sqfliteFfiInit();

  final factory = databaseFactoryFfi;

  test('görünüm: varsayılan koyu, seçim kalıcı', () async {
    final db = await AppDatabase.open(
      factory: factory,
      path: inMemoryDatabasePath,
      singleInstance: false,
    );
    addTearDown(db.close);

    final repo = SqliteSettingsRepository(db);

    await repo.save(const UserSettings());
    expect((await repo.load()).appearance, AppAppearance.light);

    await repo.save(const UserSettings(appearance: AppAppearance.light));
    expect((await repo.load()).appearance, AppAppearance.light);

    await repo.save(const UserSettings(appearance: AppAppearance.dark));
    expect((await repo.load()).appearance, AppAppearance.dark);
  });

  test('v8 -> v9: mevcut ayarlar korunur, görünüm varsayılan (açık)', () async {
    final dir = await factory.getDatabasesPath();
    final path = '$dir/appearance_${DateTime.now().microsecondsSinceEpoch}.db';

    addTearDown(() => factory.deleteDatabase(path));

    final v8 = await AppDatabase.open(
      factory: factory,
      path: path,
      migrations: schemaMigrations.take(8).toList(),
      singleInstance: false,
    );

    await v8.insert('UserSettings', {
      'id': 1,
      'tts_rate': 0.9,
      'tts_volume': 1.0,
      'haptic_intensity': 100,
      'last_user_mode': 0,
      'emergency_name': 'Ayşe',
      // An old high-contrast choice is ignored: both themes are high
      // contrast now.
      'high_contrast': 1,
      'updated_at': 0,
    });
    await v8.close();

    final v9 = await AppDatabase.open(
      factory: factory,
      path: path,
      singleInstance: false,
    );
    addTearDown(v9.close);

    final loaded = await SqliteSettingsRepository(v9).load();

    expect(await v9.getVersion(), 10);
    expect(loaded.ttsRate, 0.9);
    expect(loaded.emergencyName, 'Ayşe');
    expect(loaded.appearance, AppAppearance.light);
  });

  test('copyWith: seçim korunur, eşitlik görünümü içerir', () {
    const base = UserSettings(appearance: AppAppearance.dark);

    expect(base.copyWith(ttsRate: 0.5).appearance, AppAppearance.dark);
    expect(base == const UserSettings(), isFalse);
  });
}
