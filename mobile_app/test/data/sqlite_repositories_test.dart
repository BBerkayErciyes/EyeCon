import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/db/app_database.dart';
import 'package:mobile_app/data/db/sqlite_repositories.dart';
import 'package:mobile_app/domain/entities/model_profile.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  final factory = databaseFactoryFfi;
  late Database db;

  setUp(() async {
    db = await AppDatabase.open(factory: factory, path: inMemoryDatabasePath);
  });

  tearDown(() => db.close());

  group('şema ve geçiş', () {
    test('dört tabloyu ve dizinleri kurar (sürüm 9)', () async {
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' "
        "AND name NOT LIKE 'sqlite_%' AND name != 'android_metadata'",
      );
      final names = tables.map((r) => r['name']).toSet();

      expect(
        names,
        containsAll([
          'UserSettings',
          'Device',
          'EventLog',
          'RecognitionResult',
        ]),
      );

      final indexes = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='index'",
      );

      expect(
        indexes.map((r) => r['name']),
        containsAll(['idx_eventlog_ts', 'idx_eventlog_type_ts']),
      );
      expect(await db.getVersion(), 10);
    });

    test(
      'a never-picked user mode stays unpicked; a picked Home stays Home',
      () async {
        final repo = SqliteSettingsRepository(db);

        await repo.save(const UserSettings(ttsRate: 0.7));
        expect((await repo.load()).lastUserMode, isNull);

        await repo.save(const UserSettings(lastUserMode: OperatingMode.home));
        expect((await repo.load()).lastUserMode, OperatingMode.home);
      },
    );

    test(
      'v4: model_profile_auto varsayılan 1; otomatik/elle profil kaydedilir ve okunur',
      () async {
        final repo = SqliteSettingsRepository(db);

        expect(
          await repo.load(),
          const UserSettings(),
          reason: 'satır yokken varsayılan: balanced + otomatik',
        );
        expect(const UserSettings().modelProfile, ModelProfile.balanced);
        expect(const UserSettings().modelProfileAuto, isTrue);

        await repo.save(const UserSettings());

        expect((await repo.load()).modelProfileAuto, isTrue);

        await repo.save(
          const UserSettings(
            modelProfile: ModelProfile.accurate,
            modelProfileAuto: false,
          ),
        );

        final pinned = await repo.load();

        expect(pinned.modelProfile, ModelProfile.accurate);
        expect(pinned.modelProfileAuto, isFalse);
      },
    );

    test('UserSettings tek satırla sınırlıdır', () async {
      final settings = SqliteSettingsRepository(db);

      await settings.save(const UserSettings());

      await expectLater(
        db.insert('UserSettings', {
          'id': 2,
          'tts_rate': 0.5,
          'tts_volume': 1.0,
          'haptic_intensity': 100,
          'last_user_mode': 0,
          'updated_at': 0,
        }),
        throwsA(anything),
      );
    });

    test(
      'eski sürümden yükseltme veriyi korur ve yeni geçişi uygular',
      () async {
        final dir = await factory.getDatabasesPath();
        final path =
            '$dir/migration_test_${DateTime.now().microsecondsSinceEpoch}.db';
        addTearDown(() => factory.deleteDatabase(path));

        final v1 = await AppDatabase.open(
          factory: factory,
          path: path,
          migrations: [schemaMigrations.first],
        );
        await SqliteEventLogRepository(
          v1,
        ).add(EventLogEntry(at: DateTime(2026, 1, 1), type: EventType.connect));
        await v1.close();

        final v2 = await AppDatabase.open(
          factory: factory,
          path: path,
          migrations: [
            ...schemaMigrations,
            SchemaMigration(
              5,
              (db) => db.execute('ALTER TABLE EventLog ADD COLUMN note TEXT'),
            ),
          ],
        );
        addTearDown(v2.close);

        expect(await v2.getVersion(), 10);

        final rows = await v2.query('EventLog');

        expect(rows, hasLength(1));
        expect(rows.single.containsKey('note'), isTrue);
        expect(rows.single['type'], 'connect');
      },
    );

    test(
      'v1 -> v2: mevcut ayarlar korunur, yeni sütunlar varsayılan alır',
      () async {
        final dir = await factory.getDatabasesPath();
        final path =
            '$dir/v1_settings_${DateTime.now().microsecondsSinceEpoch}.db';
        addTearDown(() => factory.deleteDatabase(path));

        final v1 = await AppDatabase.open(
          factory: factory,
          path: path,
          migrations: [schemaMigrations.first],
        );
        await v1.insert('UserSettings', {
          'id': 1,
          'tts_rate': 0.7,
          'tts_volume': 1.0,
          'haptic_intensity': 80,
          'last_user_mode': OperatingMode.full.index,
          'updated_at': 1,
        });
        await v1.close();

        final upgraded = await AppDatabase.open(factory: factory, path: path);
        addTearDown(upgraded.close);

        final loaded = await SqliteSettingsRepository(upgraded).load();

        expect(loaded.ttsRate, 0.7);
        expect(loaded.hapticIntensity, 80);
        expect(loaded.lastUserMode, OperatingMode.full);
        expect(loaded.modelProfile, ModelProfile.fast);
        expect(loaded.capturePreset, CapturePreset.medium);
        expect(loaded.onboardingDone, isFalse);
      },
    );

    test('sıfırdan açılışta tüm geçişler sırayla uygulanır', () async {
      final applied = <int>[];
      final fresh = await AppDatabase.open(
        factory: factory,
        path: inMemoryDatabasePath,
        singleInstance: false,
        migrations: [
          SchemaMigration(2, (db) async => applied.add(2)),
          SchemaMigration(1, (db) async => applied.add(1)),
        ],
      );
      addTearDown(fresh.close);

      expect(applied, [1, 2]);
    });
  });

  group('SqliteSettingsRepository', () {
    test('kayıt yoksa varsayılanları döner', () async {
      expect(await SqliteSettingsRepository(db).load(), const UserSettings());
    });

    test('model profili, çözünürlük ve onboarding bayrağı kalıcıdır', () async {
      final repo = SqliteSettingsRepository(db);

      await repo.save(
        const UserSettings(
          modelProfile: ModelProfile.balanced,
          capturePreset: CapturePreset.high,
          onboardingDone: true,
        ),
      );

      final loaded = await repo.load();

      expect(loaded.modelProfile, ModelProfile.balanced);
      expect(loaded.capturePreset, CapturePreset.high);
      expect(loaded.onboardingDone, isTrue);
    });

    test('kaydeder ve geri okur', () async {
      final repo = SqliteSettingsRepository(db);
      final verified = DateTime.fromMillisecondsSinceEpoch(1760000000000);
      final settings = UserSettings(
        ttsRate: 0.8,
        ttsVolume: 0.5,
        hapticIntensity: 60,
        lastUserMode: OperatingMode.saver,
        emergencyName: 'Ayşe',
        emergencyNumber: '+905551112233',
        emergencyVerifiedAt: verified,
      );

      await repo.save(settings);

      expect(await repo.load(), settings);
    });

    test('ikinci kayıt öncekinin yerini alır', () async {
      final repo = SqliteSettingsRepository(db);

      await repo.save(const UserSettings(ttsRate: 0.4));
      await repo.save(const UserSettings(ttsRate: 0.9));

      expect((await repo.load()).ttsRate, 0.9);
      expect(await db.query('UserSettings'), hasLength(1));
    });
  });

  group('SqliteEventLogRepository', () {
    test('en yeni önce döner ve yükü korur', () async {
      final repo = SqliteEventLogRepository(db);

      await repo.add(
        EventLogEntry(at: DateTime(2026, 1, 1), type: EventType.connect),
      );
      await repo.add(
        EventLogEntry(
          at: DateTime(2026, 1, 2),
          type: EventType.sos,
          severity: EventSeverity.critical,
          payload: const {'outcome': 'callPlaced', 'attempt': 2},
        ),
      );

      final entries = await repo.recent();

      expect(entries.map((e) => e.type), [EventType.sos, EventType.connect]);
      expect(entries.first.severity, EventSeverity.critical);
      expect(entries.first.payload, {'outcome': 'callPlaced', 'attempt': 2});
      expect(entries.first.id, isNotNull);
    });

    test('türe ve sınıra göre süzer', () async {
      final repo = SqliteEventLogRepository(db);

      for (var i = 0; i < 5; i++) {
        await repo.add(
          EventLogEntry(at: DateTime(2026, 1, 1 + i), type: EventType.button),
        );
      }
      await repo.add(
        EventLogEntry(at: DateTime(2026, 2, 1), type: EventType.sos),
      );

      expect(await repo.recent(type: EventType.button, limit: 3), hasLength(3));
      expect(await repo.recent(type: EventType.sos), hasLength(1));
    });

    test('prune: eski satırları ve üst sınırı aşanları siler', () async {
      final repo = SqliteEventLogRepository(db);

      for (var day = 1; day <= 10; day++) {
        await repo.add(
          EventLogEntry(at: DateTime(2026, 1, day), type: EventType.battery),
        );
      }

      await repo.prune(before: DateTime(2026, 1, 3), maxRows: 5);

      final left = await repo.recent(limit: 100);

      expect(left, hasLength(5));
      expect(left.last.at, DateTime(2026, 1, 6));
      expect(left.first.at, DateTime(2026, 1, 10));
    });
  });

  group('SqliteRecognitionRepository', () {
    test('kaydı tüm alanlarıyla saklar', () async {
      final repo = SqliteRecognitionRepository(db);

      await repo.add(
        RecognitionRecord(
          at: DateTime(2026, 3, 1),
          kind: RecognitionKind.text,
          trigger: RecognitionTrigger.buttonDouble,
          mode: OperatingMode.full,
          summary: 'Çıkış',
          payload: const {'text': 'Çıkış'},
          confidence: 0.9,
          tofLeftMm: 800,
          tofRightMm: null,
          latencyMs: 420,
        ),
      );

      final record = (await repo.recent()).single;

      expect(record.kind, RecognitionKind.text);
      expect(record.trigger, RecognitionTrigger.buttonDouble);
      expect(record.mode, OperatingMode.full);
      expect(record.summary, 'Çıkış');
      expect(record.payload, {'text': 'Çıkış'});
      expect(record.confidence, 0.9);
      expect(record.tofLeftMm, 800);
      expect(record.tofRightMm, isNull);
      expect(record.latencyMs, 420);
    });

    test('mod boş olabilir; en yeni önce gelir', () async {
      final repo = SqliteRecognitionRepository(db);

      await repo.add(
        RecognitionRecord(
          at: DateTime(2026, 1, 1),
          kind: RecognitionKind.object,
          trigger: RecognitionTrigger.buttonSingle,
          summary: 'eski',
        ),
      );
      await repo.add(
        RecognitionRecord(
          at: DateTime(2026, 1, 2),
          kind: RecognitionKind.object,
          trigger: RecognitionTrigger.buttonSingle,
          summary: 'yeni',
        ),
      );

      final records = await repo.recent();

      expect(records.map((r) => r.summary), ['yeni', 'eski']);
      expect(records.first.mode, isNull);
    });
  });
}
