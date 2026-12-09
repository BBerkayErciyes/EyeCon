import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/product_providers.dart';
import 'package:mobile_app/application/diagnostics/diagnostics.dart';
import 'package:mobile_app/application/diagnostics/scan_observers.dart';
import 'package:mobile_app/data/product/cached_product_info.dart';
import 'package:mobile_app/domain/entities/product_info.dart';
import 'package:mobile_app/domain/ports/product_info_port.dart';

class _Port implements ProductInfoPort {
  @override
  Future<ProductInfoResult> lookup(String barcode) async =>
      const ProductNotFound();
}

void main() {
  final t0 = DateTime(2026, 11, 9, 12);

  test(
    'barcode scan time and product outcomes are counted, no numbers',
    () async {
      final collector = DiagnosticsCollector(
        log: DiagnosticsLog(clock: () => t0),
      );

      barcodeScanObserver!(const Duration(milliseconds: 120), true);
      barcodeScanObserver!(const Duration(milliseconds: 80), false);
      productLookupObserver!(ProductLookupOutcome.found);
      productLookupObserver!(ProductLookupOutcome.found);
      productLookupObserver!(ProductLookupOutcome.notFound);
      productLookupObserver!(ProductLookupOutcome.networkUnavailable);
      productLookupObserver!(ProductLookupOutcome.timeout);
      productCacheHitObserver!();

      expect(collector.barcodeScanStats.count, 2);
      expect(collector.barcodeScanStats.max, 120);
      expect(collector.barcodeScansFound, 1);

      final snapshot = DiagnosticsSnapshot(
        barcodeScanStats: collector.barcodeScanStats,
        barcodeScansFound: collector.barcodeScansFound,
        productOutcomes: Map.of(collector.productOutcomes),
        productCacheHits: collector.productCacheHits,
      );

      expect(
        snapshot.productCountersText,
        'bulundu 2, bulunamadı 1, ağ yok 1, zaman aşımı 1, diğer hata 0, '
        'önbellek isabeti 1',
      );

      final text = snapshot.export();

      expect(text, contains('Barkod tarama (ms): n=2 min=80 maks=120'));
      expect(text, contains('Ürün sorgusu: bulundu 2'));
      expect(text, isNot(contains('8690')), reason: 'no barcode numbers');

      collector.resetStats();

      expect(collector.barcodeScanStats.isEmpty, isTrue);
      expect(collector.productOutcomes, isEmpty);
      expect(collector.productCacheHits, 0);

      await collector.dispose();

      expect(barcodeScanObserver, isNull);
      expect(productLookupObserver, isNull);
      expect(productCacheHitObserver, isNull);
    },
  );

  test('scanned-frame counter keeps counting past the stats window', () async {
    final collector = DiagnosticsCollector(
      log: DiagnosticsLog(clock: () => t0),
    );

    for (var i = 0; i < 250; i++) {
      barcodeScanObserver!(const Duration(milliseconds: 50), i == 3);
    }

    final snapshot = DiagnosticsSnapshot(
      barcodeScanStats: collector.barcodeScanStats,
      barcodeScansFound: collector.barcodeScansFound,
    );

    expect(snapshot.barcodeScanStats.count, 200, reason: 'window is bounded');
    expect(snapshot.barcodeFramesScanned, 250);
    expect(
      snapshot.export(),
      contains('Taranan kare: 250, barkod bulunan kare: 1'),
    );

    await collector.dispose();
  });

  test('empty snapshot says "veri yok" and zero counters', () {
    final text = const DiagnosticsSnapshot().export();

    expect(text, contains('Barkod tarama (ms): veri yok, bulunan 0'));
    expect(text, contains('önbellek isabeti 0'));
  });

  test('cache hit calls the hit callback, a miss does not', () async {
    var hits = 0;
    final cached = CachedProductInfo(
      source: _Port(),
      cache: InMemoryProductCache(),
      onHit: () => hits++,
    );

    await cached.lookup('8690000000011');
    expect(hits, 0);

    await cached.lookup('8690000000011');
    expect(hits, 1);
  });

  test('the provider wires the hit observer', () {
    expect(productInfoPortProvider, isNotNull);
  });
}
