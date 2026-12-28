import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/db/app_database.dart';
import 'package:mobile_app/data/db/sqlite_repositories.dart';
import 'package:mobile_app/data/product/cached_product_info.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/entities/product_info.dart';
import 'package:mobile_app/domain/ports/product_info_port.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _CountingPort implements ProductInfoPort {
  int calls = 0;
  ProductInfoResult result = const ProductFound(
    barcode: '8690000000011',
    name: 'Çikolata',
    allergenTags: ['en:milk'],
  );

  @override
  Future<ProductInfoResult> lookup(String barcode) async {
    calls++;

    return result;
  }
}

void main() {
  sqfliteFfiInit();

  final factory = databaseFactoryFfi;
  final t0 = DateTime(2026, 11, 9, 12);

  group('CachedProductInfo', () {
    late _CountingPort source;
    late InMemoryProductCache cache;
    late DateTime now;
    late CachedProductInfo cached;

    setUp(() {
      source = _CountingPort();
      cache = InMemoryProductCache();
      now = t0;
      cached = CachedProductInfo(
        source: source,
        cache: cache,
        clock: () => now,
      );
    });

    test('same barcode: second lookup is a cache hit', () async {
      final first = await cached.lookup('8690000000011');
      final second = await cached.lookup('8690000000011');

      expect(source.calls, 1);
      expect((second as ProductFound).name, (first as ProductFound).name);
    });

    test('found entry lives 30 days', () async {
      await cached.lookup('8690000000011');

      now = t0.add(const Duration(days: 29));
      await cached.lookup('8690000000011');
      expect(source.calls, 1);

      now = t0.add(const Duration(days: 31));
      await cached.lookup('8690000000011');
      expect(source.calls, 2);
    });

    test('not-found entry expires after 1 day', () async {
      source.result = const ProductNotFound();

      await cached.lookup('8690000000011');
      now = t0.add(const Duration(hours: 23));
      await cached.lookup('8690000000011');
      expect(source.calls, 1);

      now = t0.add(const Duration(hours: 25));
      await cached.lookup('8690000000011');
      expect(source.calls, 2);
    });

    test('failures and "no network" are never cached', () async {
      source.result = const ProductNetworkUnavailable();
      await cached.lookup('8690000000011');
      source.result = const ProductLookupFailure(
        ProductLookupFailureReason.timeout,
      );
      await cached.lookup('8690000000011');

      expect(source.calls, 2);
      expect(await cache.get('8690000000011'), isNull);
    });
  });

  group('SqliteProductCache and schema v7', () {
    test(
      'a found product is served again without calling the source',
      () async {
        final db = await AppDatabase.open(
          factory: factory,
          path: inMemoryDatabasePath,
          singleInstance: false,
        );
        addTearDown(db.close);

        final source = _CountingPort();
        CachedProductInfo cached() => CachedProductInfo(
          source: source,
          cache: SqliteProductCache(db),
          clock: () => t0,
        );

        final first = await cached().lookup('8690000000011');
        // The source would now deny the product: only the cache can know it.
        source.result = const ProductNotFound();
        final second = await cached().lookup('8690000000011');

        expect(first, isA<ProductFound>());
        expect(second, isA<ProductFound>());
        expect((second as ProductFound).name, 'Çikolata');
        expect(second.allergenTags, ['en:milk']);
        expect(source.calls, 1);
      },
    );

    test('round trip keeps the product, not-found has no data', () async {
      final db = await AppDatabase.open(
        factory: factory,
        path: inMemoryDatabasePath,
        singleInstance: false,
      );
      addTearDown(db.close);

      final cache = SqliteProductCache(db);

      await cache.put(
        ProductCacheEntry(
          barcode: '1',
          storedAt: t0,
          result: const ProductFound(
            barcode: '1',
            name: 'Ürün',
            brand: 'M',
            allergenTags: ['en:milk', 'en:gluten'],
            traceTags: ['en:nuts'],
            ingredientsText: 'içerik',
          ),
        ),
      );
      await cache.put(
        ProductCacheEntry(
          barcode: '2',
          storedAt: t0,
          result: const ProductNotFound(),
        ),
      );

      final found = (await cache.get('1'))!;
      final product = found.result as ProductFound;

      expect(found.storedAt, t0);
      expect(product.name, 'Ürün');
      expect(product.allergenTags, ['en:milk', 'en:gluten']);
      expect(product.traceTags, ['en:nuts']);
      expect((await cache.get('2'))!.result, isA<ProductNotFound>());
      expect(await cache.get('3'), isNull);

      await cache.clear();
      expect(await cache.get('1'), isNull);
    });

    test(
      'v6 -> v7: data kept, new settings default off, cache table exists',
      () async {
        final dir = await factory.getDatabasesPath();
        final path =
            '$dir/v6_to_v7_${DateTime.now().microsecondsSinceEpoch}.db';
        addTearDown(() => factory.deleteDatabase(path));

        final v6 = await AppDatabase.open(
          factory: factory,
          path: path,
          migrations: schemaMigrations.where((m) => m.version <= 6).toList(),
        );
        await v6.insert('UserSettings', {
          'id': 1,
          'tts_rate': 0.8,
          'tts_volume': 1.0,
          'haptic_intensity': 70,
          'last_user_mode': 0,
          'developer_mode': 1,
          'updated_at': 1,
        });
        expect(await v6.getVersion(), 6);
        await v6.close();

        final v7 = await AppDatabase.open(factory: factory, path: path);
        addTearDown(v7.close);

        final loaded = await SqliteSettingsRepository(v7).load();

        expect(await v7.getVersion(), 10);
        expect(loaded.ttsRate, 0.8);
        expect(loaded.developerMode, isTrue);
        expect(loaded.productLookupEnabled, isFalse);
        expect(loaded.allergenProfile, isEmpty);
        expect(await SqliteProductCache(v7).get('x'), isNull);
      },
    );

    test('settings: lookup switch and allergen profile persist', () async {
      final db = await AppDatabase.open(
        factory: factory,
        path: inMemoryDatabasePath,
        singleInstance: false,
      );
      addTearDown(db.close);

      final repo = SqliteSettingsRepository(db);

      await repo.save(
        const UserSettings(
          productLookupEnabled: true,
          allergenProfile: ['en:milk', 'en:peanuts'],
        ),
      );

      final loaded = await repo.load();

      expect(loaded.productLookupEnabled, isTrue);
      expect(loaded.allergenProfile, ['en:milk', 'en:peanuts']);
      expect(const UserSettings().productLookupEnabled, isFalse);
    });
  });
}
