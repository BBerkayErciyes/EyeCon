import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/app/providers/product_providers.dart';
import 'package:mobile_app/application/diagnostics/product_lookup_self_test.dart';
import 'package:mobile_app/data/device/network_status.dart';
import 'package:mobile_app/data/product/open_food_facts_adapter.dart';
import 'package:mobile_app/presentation/widgets/product_lookup_test_section.dart';

class _Net implements NetworkStatusSource {
  @override
  Future<NetworkStatusInfo> read() async => NetworkStatusInfo(
    defaultType: 'wifi',
    mobileAvailable: true,
    processBoundToWifi: true,
    lastChange: DateTime(2026, 1, 1, 12, 30, 5),
  );
}

class _Http implements ProductHttpClient {
  @override
  Future<ProductHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
  }) async => const ProductHttpResponse(
    200,
    '{"status":1,"product":{"product_name":"Test",'
    '"allergens_tags":["en:milk"],"traces_tags":[]}}',
    network: 'mobil',
  );
}

void main() {
  Future<void> pump(
    WidgetTester tester, {
    bool visible = true,
    bool configured = true,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          developerOptionsVisibleProvider.overrideWithValue(visible),
          productLookupConfiguredProvider.overrideWithValue(configured),
          networkStatusSourceProvider.overrideWithValue(_Net()),
          productLookupSelfTestProvider.overrideWithValue(
            ProductLookupSelfTest(http: _Http(), userAgent: 'EyeCon/test'),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: ProductLookupTestSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('hidden when developer options are off', (tester) async {
    await pump(tester, visible: false);

    expect(find.text('Ağ durumu'), findsNothing);
  });

  testWidgets('network rows, no SSID', (tester) async {
    await pump(tester);

    expect(find.text('Varsayılan ağ: wifi'), findsOneWidget);
    expect(find.text('Mobil veri mevcut: evet'), findsOneWidget);
    expect(find.text('Süreç gözlük ağına bağlı: evet'), findsOneWidget);
    expect(find.text('Son ağ değişimi: 12:30:05'), findsOneWidget);
  });

  testWidgets('test shows class, ms, status, network, raw tags', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Ürün sorgusu testini başlat'));
    await tester.pumpAndSettle();

    expect(find.text('Sonuç: bulundu'), findsOneWidget);
    expect(find.text('HTTP durumu: 200'), findsOneWidget);
    expect(find.text('Kullanılan ağ: mobil'), findsOneWidget);
    expect(find.text('Ürün adı: Test'), findsOneWidget);
    expect(find.text('allergens_tags: [en:milk]'), findsOneWidget);
    expect(find.text('traces_tags: []'), findsOneWidget);
    expect(find.textContaining('Süre: '), findsOneWidget);
  });

  testWidgets('contact not configured: no test button', (tester) async {
    await pump(tester, configured: false);

    expect(find.text('İletişim adresi yapılandırılmadı.'), findsOneWidget);
    expect(find.text('Ürün sorgusu testini başlat'), findsNothing);
  });

  test('NetworkStatusInfo.fromMap', () {
    final info = NetworkStatusInfo.fromMap({
      'defaultType': 'mobil',
      'mobileAvailable': true,
      'processBoundToWifi': false,
      'lastChangeMs': 1000,
    });

    expect(info.defaultType, 'mobil');
    expect(info.mobileAvailable, isTrue);
    expect(info.lastChange, DateTime.fromMillisecondsSinceEpoch(1000));
  });
}
