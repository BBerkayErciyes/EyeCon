import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../domain/entities/product_info.dart';
import '../../domain/ports/product_info_port.dart';

/// Cache in front of another [ProductInfoPort]. The same barcode is served from
/// the cache first; only found / not-found outcomes are stored (failures are
/// never cached). A "not found" entry expires sooner, because the product may
/// be added to the database later.
class CachedProductInfo implements ProductInfoPort {
  static const Duration foundTtl = Duration(days: 30);
  static const Duration notFoundTtl = Duration(days: 1);

  final ProductInfoPort _source;
  final ProductCacheRepository _cache;
  final DateTime Function() _clock;
  final void Function()? _onHit;

  CachedProductInfo({
    required ProductInfoPort source,
    required ProductCacheRepository cache,
    DateTime Function()? clock,
    void Function()? onHit,
  }) : _onHit = onHit,
       _source = source,
       _cache = cache,
       _clock = clock ?? DateTime.now;

  @override
  Future<ProductInfoResult> lookup(String barcode) async {
    final code = barcode.trim();
    final now = _clock();

    try {
      final hit = await _cache.get(code);

      if (hit != null) {
        final ttl = hit.result is ProductFound ? foundTtl : notFoundTtl;

        if (now.difference(hit.storedAt) < ttl) {
          _onHit?.call();

          return hit.result;
        }
      }
    } catch (_) {
      // A broken cache must not block the lookup.
    }

    final result = await _source.lookup(code);

    if (result is ProductFound || result is ProductNotFound) {
      try {
        await _cache.put(
          ProductCacheEntry(barcode: code, result: result, storedAt: now),
        );
      } catch (_) {}
    }

    return result;
  }
}

/// In-memory cache (default provider and tests).
class InMemoryProductCache implements ProductCacheRepository {
  final Map<String, ProductCacheEntry> _entries = {};

  @override
  Future<ProductCacheEntry?> get(String barcode) async => _entries[barcode];

  @override
  Future<void> put(ProductCacheEntry entry) async =>
      _entries[entry.barcode] = entry;

  @override
  Future<void> clear() async => _entries.clear();
}

/// SQLite `ProductCache` table (schema v7).
class SqliteProductCache implements ProductCacheRepository {
  final Database _db;

  SqliteProductCache(this._db);

  @override
  Future<ProductCacheEntry?> get(String barcode) async {
    final rows = await _db.query(
      'ProductCache',
      where: 'barcode = ?',
      whereArgs: [barcode],
    );

    if (rows.isEmpty) return null;

    final row = rows.single;
    final found = (row['found'] as int) != 0;
    final ProductInfoResult result;

    if (found) {
      final decoded = jsonDecode(row['json'] as String);

      if (decoded is! Map) return null;

      result = ProductFound.fromJson(decoded.cast<String, Object?>());
    } else {
      result = const ProductNotFound();
    }

    return ProductCacheEntry(
      barcode: barcode,
      result: result,
      storedAt: DateTime.fromMillisecondsSinceEpoch(row['stored_at'] as int),
    );
  }

  @override
  Future<void> put(ProductCacheEntry entry) {
    final result = entry.result;

    return _db.insert('ProductCache', {
      'barcode': entry.barcode,
      'json': result is ProductFound ? jsonEncode(result.toJson()) : '{}',
      'found': result is ProductFound ? 1 : 0,
      'stored_at': entry.storedAt.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> clear() => _db.delete('ProductCache');
}
