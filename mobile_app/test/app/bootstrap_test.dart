import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/bootstrap.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/data/db/sqlite_device_repository.dart';
import 'package:mobile_app/data/db/sqlite_repositories.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  test('veritabanı açılırsa depolar SQLite\'a bağlanır', () async {
    final overrides = await persistenceOverrides(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);

    expect(
      container.read(settingsRepositoryProvider),
      isA<SqliteSettingsRepository>(),
    );
    expect(
      container.read(deviceRepositoryProvider),
      isA<SqliteDeviceRepository>(),
    );
    expect(
      container.read(eventLogRepositoryProvider),
      isA<SqliteEventLogRepository>(),
    );
    expect(
      container.read(recognitionRepositoryProvider),
      isA<SqliteRecognitionRepository>(),
    );

    await container
        .read(settingsRepositoryProvider)
        .save(const UserSettings(ttsRate: 0.9));

    expect(
      (await container.read(settingsRepositoryProvider).load()).ttsRate,
      0.9,
    );
  });

  test('açılışta 30 günden eski olay satırları silinir', () async {
    final now = DateTime(2026, 6, 1);
    final path =
        '${await databaseFactoryFfi.getDatabasesPath()}/bootstrap_${now.microsecondsSinceEpoch}_${DateTime.now().microsecondsSinceEpoch}.db';
    addTearDown(() => databaseFactoryFfi.deleteDatabase(path));

    // İlk açılış: biri eski biri yeni iki satır yaz.
    final first = ProviderContainer(
      overrides: await persistenceOverrides(
        factory: databaseFactoryFfi,
        path: path,
        clock: () => now,
      ),
    );
    final log = first.read(eventLogRepositoryProvider);

    await log.add(
      EventLogEntry(
        at: now.subtract(const Duration(days: 45)),
        type: EventType.connect,
      ),
    );
    await log.add(
      EventLogEntry(
        at: now.subtract(const Duration(days: 2)),
        type: EventType.sos,
      ),
    );
    first.dispose();

    // İkinci açılış temizler.
    final second = ProviderContainer(
      overrides: await persistenceOverrides(
        factory: databaseFactoryFfi,
        path: path,
        clock: () => now,
      ),
    );
    addTearDown(second.dispose);

    final left = await second.read(eventLogRepositoryProvider).recent();

    expect(left.map((e) => e.type), [EventType.sos]);
  });

  test('veritabanı açılamazsa boş liste: bellek içi depolarla sürer', () async {
    final overrides = await persistenceOverrides(
      factory: databaseFactoryFfi,
      // Bir dizin veritabanı dosyası olarak açılamaz.
      path: await databaseFactoryFfi.getDatabasesPath(),
    );
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);

    expect(overrides, isEmpty);
    expect(
      container.read(settingsRepositoryProvider),
      isA<InMemorySettingsRepository>(),
    );
  });
}
