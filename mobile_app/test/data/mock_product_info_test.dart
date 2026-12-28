import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/product_providers.dart';
import 'package:mobile_app/data/mocks/mock_product_info_port.dart';
import 'package:mobile_app/data/product/cached_product_info.dart';
import 'package:mobile_app/data/product/open_food_facts_adapter.dart';
import 'package:mobile_app/domain/entities/product_info.dart';
import 'package:mobile_app/domain/services/product_speech.dart';

void main() {
  final port = MockProductInfoPort();

  test('four deterministic scenarios', () async {
    final withAllergens =
        await port.lookup(MockProductInfoPort.withAllergens) as ProductFound;
    final empty =
        await port.lookup(MockProductInfoPort.emptyAllergens) as ProductFound;

    expect(withAllergens.allergenTags, ['en:gluten', 'en:milk']);
    expect(withAllergens.hasAllergenInfo, isTrue);
    expect(empty.hasAllergenInfo, isFalse);
    expect(
      await port.lookup(MockProductInfoPort.unknown),
      isA<ProductNotFound>(),
    );
    expect(
      await port.lookup(MockProductInfoPort.offline),
      isA<ProductNetworkUnavailable>(),
    );
    expect(await port.lookup('123456789'), isA<ProductNotFound>());
  });

  test('mock speech is deterministic and safe', () async {
    expect(
      productSpeech(await port.lookup(MockProductInfoPort.emptyAllergens)),
      'Ürün: Sade Bisküvi. Alerjen bilgisi bulunamadı. Etiketi kontrol edin.',
    );
  });

  test('mock environment uses the mock port and is always configured', () {
    final mock = ProviderContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
      ],
    );
    final phone = ProviderContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(AppEnvironment.phone),
      ],
    );
    final unconfiguredPhone = ProviderContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(AppEnvironment.phone),
        productContactProvider.overrideWithValue(kProductLookupContact),
      ],
    );
    addTearDown(mock.dispose);
    addTearDown(phone.dispose);
    addTearDown(unconfiguredPhone.dispose);

    expect(mock.read(productInfoPortProvider), isA<MockProductInfoPort>());
    expect(mock.read(productLookupConfiguredProvider), isTrue);
    expect(phone.read(productInfoPortProvider), isA<CachedProductInfo>());
    expect(phone.read(productLookupConfiguredProvider), isTrue);
    expect(unconfiguredPhone.read(productLookupConfiguredProvider), isFalse);
  });
}
