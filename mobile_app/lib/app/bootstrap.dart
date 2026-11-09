import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../data/db/app_database.dart';
import '../data/db/sqlite_device_repository.dart';
import '../data/db/sqlite_repositories.dart';
import '../data/secure/secure_storage_secret_store.dart';
import '../domain/services/detection_policy.dart';
import 'providers/persistence_providers.dart';
import 'providers/product_providers.dart';
import '../data/product/cached_product_info.dart';

/// Eşik dosyası; okunamazsa ya da bozuksa derlenmiş varsayılanlar kullanılır.
Future<DetectionPolicy> loadDetectionPolicy({
  Future<String> Function(String key)? loader,
}) async {
  try {
    final source = await (loader ?? rootBundle.loadString)(
      'assets/config/detection_policy.json',
    );

    return DetectionPolicy.fromJsonString(source);
  } catch (_) {
    return DetectionPolicy.defaults;
  }
}

/// Olay günlüğünde tutulacak en uzun süre ve en çok satır.
const Duration eventLogRetention = Duration(days: 30);
const int eventLogMaxRows = 5000;

/// SQLite'ı açar ve depo sağlayıcılarını ona bağlayan geçersiz kılmaları döner.
/// Açılamazsa (desteklenmeyen platform, bozuk dosya) boş liste döner: uygulama
/// bellek içi depolarla çalışmaya devam eder, kalıcılık olmaz.
Future<List<Override>> persistenceOverrides({
  DatabaseFactory? factory,
  String? path,
  DateTime Function()? clock,
}) async {
  return (await bootstrapPersistence(
    factory: factory,
    path: path,
    clock: clock,
  )).overrides;
}

/// Same as [persistenceOverrides] but also reports whether the database could
/// not be opened (`degraded`), so the app can tell the user once. The database
/// file is never deleted or reset here: that decision belongs to the user.
Future<({List<Override> overrides, bool degraded})> bootstrapPersistence({
  DatabaseFactory? factory,
  String? path,
  DateTime Function()? clock,
}) async {
  try {
    final dbFactory = factory ?? databaseFactory;
    final dbPath =
        path ?? p.join(await dbFactory.getDatabasesPath(), 'eyecon.db');
    final db = await AppDatabase.open(factory: dbFactory, path: dbPath);

    final eventLog = SqliteEventLogRepository(db);

    // Açılışta eski satırlar temizlenir; hata uygulamayı durdurmaz.
    try {
      await eventLog.prune(
        before: (clock ?? DateTime.now)().subtract(eventLogRetention),
        maxRows: eventLogMaxRows,
      );
    } catch (_) {}

    final overrides = <Override>[
      settingsRepositoryProvider.overrideWithValue(
        SqliteSettingsRepository(db),
      ),
      eventLogRepositoryProvider.overrideWithValue(eventLog),
      recognitionRepositoryProvider.overrideWithValue(
        SqliteRecognitionRepository(db),
      ),
      deviceRepositoryProvider.overrideWithValue(SqliteDeviceRepository(db)),
      productCacheProvider.overrideWithValue(SqliteProductCache(db)),
      // Gözlük parolası SQLite'a değil Keystore/Keychain'e yazılır.
      secretStoreProvider.overrideWithValue(SecureStorageSecretStore()),
    ];

    return (overrides: overrides, degraded: false);
  } catch (_) {
    return (overrides: const <Override>[], degraded: true);
  }
}
