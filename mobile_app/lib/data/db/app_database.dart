import 'package:sqflite/sqflite.dart';

/// Tek bir şema sürümüne geçiş. `apply`, `version` sürümünü kurar.
class SchemaMigration {
  final int version;
  final Future<void> Function(DatabaseExecutor db) apply;

  const SchemaMigration(this.version, this.apply);
}

/// docs/architecture_plan.md §6. Sürüm 1: UserSettings, Device, EventLog,
/// RecognitionResult. Sürüm 2: model profili, çözünürlük, onboarding bayrağı. Sürüm 3: model varyantı. Sürüm 4: otomatik model profili. Sürüm 5: yüksek karşıtlık. Sürüm 6: geliştirici modu. Sürüm 7: ürün sorgusu, alerjen profili, ProductCache. Sürüm 8: "Son kare" önizleme anahtarı. Eski sürümlerden yükseltme için yeni bir
/// `SchemaMigration` eklenir; var olanlar asla değiştirilmez.
final List<SchemaMigration> schemaMigrations = [
  SchemaMigration(1, _createV1),
  SchemaMigration(2, _addDeveloperAndOnboardingSettings),
  SchemaMigration(3, _addModelVariant),
  SchemaMigration(4, _addModelProfileAuto),
  SchemaMigration(5, _addHighContrast),
  SchemaMigration(6, _addDeveloperMode),
  SchemaMigration(7, _addProductLookup),
  SchemaMigration(8, _addFramePreview),
  SchemaMigration(9, _addAppearance),
  SchemaMigration(10, _addSoundSwitches),
];

/// Sürüm 8: geliştirici "Son kare" önizlemesi (1 = açık; yalnız debug/profile'da etkili).
Future<void> _addFramePreview(DatabaseExecutor db) async {
  await db.execute(
    'ALTER TABLE UserSettings ADD COLUMN frame_preview INTEGER NOT NULL DEFAULT 1',
  );
}

/// Sürüm 7: ürün bilgisi sorgusu ayarı (0 = kapalı), alerjen profili (virgülle ayrılmış
/// normalize etiketler) ve `ProductCache` tablosu (barkod, JSON, kayıt zamanı).
Future<void> _addProductLookup(DatabaseExecutor db) async {
  await db.execute(
    'ALTER TABLE UserSettings ADD COLUMN product_lookup INTEGER NOT NULL DEFAULT 0',
  );
  await db.execute(
    "ALTER TABLE UserSettings ADD COLUMN allergen_profile TEXT NOT NULL DEFAULT ''",
  );
  await db.execute('''
    CREATE TABLE ProductCache (
      barcode TEXT PRIMARY KEY,
      json TEXT NOT NULL DEFAULT '{}',
      found INTEGER NOT NULL,
      stored_at INTEGER NOT NULL
    )
  ''');
}

/// Version 10: speech and vibration switches (1 = on) and the chosen voice.
Future<void> _addSoundSwitches(DatabaseExecutor db) async {
  for (final column in [
    'speech_enabled INTEGER NOT NULL DEFAULT 1',
    'vibration_enabled INTEGER NOT NULL DEFAULT 1',
    'tts_voice TEXT',
  ]) {
    await db.execute('ALTER TABLE UserSettings ADD COLUMN $column');
  }
}

/// Version 9: screen appearance ('dark' / 'light'; NULL = the default, see `AppAppearance.parse`). Replaces the
/// version 5 `high_contrast` column, which is kept but no longer read: both
/// themes are high contrast now.
Future<void> _addAppearance(DatabaseExecutor db) async {
  await db.execute('ALTER TABLE UserSettings ADD COLUMN appearance TEXT');
}

/// Sürüm 6: geliştirici modu (0 = kapalı).
Future<void> _addDeveloperMode(DatabaseExecutor db) async {
  await db.execute(
    'ALTER TABLE UserSettings ADD COLUMN developer_mode INTEGER NOT NULL DEFAULT 0',
  );
}

/// Sürüm 5: yüksek karşıtlık (NULL = sistem ayarını izle, 0/1 = kullanıcı seçimi).
Future<void> _addHighContrast(DatabaseExecutor db) async {
  await db.execute('ALTER TABLE UserSettings ADD COLUMN high_contrast INTEGER');
}

/// Sürüm 4: profil güç moduna göre otomatik seçilsin mi (1 = evet; mevcut satırlar da otomatik olur).
Future<void> _addModelProfileAuto(DatabaseExecutor db) async {
  await db.execute(
    'ALTER TABLE UserSettings ADD COLUMN model_profile_auto INTEGER NOT NULL DEFAULT 1',
  );
}

/// Sürüm 3: geliştirici panelinden seçilen model varyantı (null = profil varsayılanı).
Future<void> _addModelVariant(DatabaseExecutor db) async {
  await db.execute('ALTER TABLE UserSettings ADD COLUMN model_variant TEXT');
}

/// Sürüm 2: model profili, kamera çözünürlüğü, ilk açılış kurulumu bayrağı.
Future<void> _addDeveloperAndOnboardingSettings(DatabaseExecutor db) async {
  await db.execute(
    "ALTER TABLE UserSettings ADD COLUMN model_profile TEXT NOT NULL DEFAULT 'fast'",
  );
  await db.execute(
    "ALTER TABLE UserSettings ADD COLUMN capture_preset TEXT NOT NULL DEFAULT 'medium'",
  );
  await db.execute(
    'ALTER TABLE UserSettings ADD COLUMN onboarding_done INTEGER NOT NULL DEFAULT 0',
  );
}

Future<void> _createV1(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE UserSettings (
      id INTEGER PRIMARY KEY CHECK (id = 1),
      language TEXT NOT NULL DEFAULT 'tr-TR',
      tts_rate REAL NOT NULL,
      tts_volume REAL NOT NULL,
      haptic_intensity INTEGER NOT NULL,
      last_user_mode INTEGER NOT NULL,
      emergency_name TEXT NOT NULL DEFAULT '',
      emergency_number TEXT NOT NULL DEFAULT '',
      emergency_verified_at INTEGER,
      active_device_id INTEGER,
      updated_at INTEGER NOT NULL
    )
  ''');

  // PSK burada tutulmaz; `psk_key` işletim sistemi güvenli deposuna işaret eder.
  await db.execute('''
    CREATE TABLE Device (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      hw_id TEXT NOT NULL UNIQUE,
      ssid TEXT NOT NULL,
      psk_key TEXT,
      firmware TEXT,
      proto_version INTEGER,
      paired_at INTEGER NOT NULL,
      last_connected_at INTEGER,
      last_battery_pct INTEGER
    )
  ''');

  await db.execute('''
    CREATE TABLE EventLog (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      ts INTEGER NOT NULL,
      type TEXT NOT NULL,
      severity TEXT NOT NULL,
      device_id INTEGER REFERENCES Device(id),
      payload TEXT NOT NULL DEFAULT '{}'
    )
  ''');
  await db.execute('CREATE INDEX idx_eventlog_ts ON EventLog (ts)');
  await db.execute('CREATE INDEX idx_eventlog_type_ts ON EventLog (type, ts)');

  await db.execute('''
    CREATE TABLE RecognitionResult (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      ts INTEGER NOT NULL,
      device_id INTEGER REFERENCES Device(id),
      kind TEXT NOT NULL,
      trigger TEXT NOT NULL,
      mode INTEGER,
      request_id INTEGER,
      frame_seq INTEGER,
      summary TEXT NOT NULL,
      payload TEXT NOT NULL DEFAULT '{}',
      confidence REAL,
      tof_left_mm INTEGER,
      tof_right_mm INTEGER,
      latency_ms INTEGER
    )
  ''');
  await db.execute('CREATE INDEX idx_recognition_ts ON RecognitionResult (ts)');
}

/// Veritabanını açar ve gerekirse yükseltir. `factory` testlerde
/// `sqflite_common_ffi` olabilir.
abstract final class AppDatabase {
  static Future<Database> open({
    required DatabaseFactory factory,
    required String path,
    List<SchemaMigration>? migrations,
    bool singleInstance = true,
  }) {
    final steps = [...(migrations ?? schemaMigrations)]
      ..sort((a, b) => a.version.compareTo(b.version));
    final target = steps.last.version;

    return factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: target,
        singleInstance: singleInstance,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, version) => _run(db, steps, 0, version),
        onUpgrade: (db, from, to) => _run(db, steps, from, to),
      ),
    );
  }

  static Future<void> _run(
    Database db,
    List<SchemaMigration> steps,
    int from,
    int to,
  ) async {
    for (final step in steps) {
      if (step.version > from && step.version <= to) await step.apply(db);
    }
  }
}
