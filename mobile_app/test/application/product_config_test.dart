import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/product_providers.dart';
import 'package:mobile_app/application/product/product_lookup_controller.dart';
import 'package:mobile_app/data/product/open_food_facts_adapter.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/entities/product_info.dart';
import 'package:mobile_app/domain/ports/product_info_port.dart';

class _Port implements ProductInfoPort {
  int calls = 0;

  @override
  Future<ProductInfoResult> lookup(String barcode) async {
    calls++;

    return const ProductNotFound();
  }
}

void main() {
  test('placeholder and empty contact are not configured', () {
    expect(isProductContactConfigured(kProductLookupContact), isFalse);
    expect(isProductContactConfigured('  '), isFalse);
    expect(isProductContactConfigured(''), isFalse);
    expect(isProductContactConfigured('team@example.org'), isTrue);
  });

  test('the default contact is the project address (build without define)', () {
    final container = ProviderContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(AppEnvironment.phone),
      ],
    );
    addTearDown(container.dispose);

    expect(container.read(productContactProvider), kDefaultProductContact);
    expect(container.read(productLookupConfiguredProvider), isTrue);
  });

  test('not configured when the contact is the placeholder', () {
    final container = ProviderContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(AppEnvironment.phone),
        productContactProvider.overrideWithValue(kProductLookupContact),
      ],
    );
    addTearDown(container.dispose);

    expect(container.read(productLookupConfiguredProvider), isFalse);
  });

  test('configured when a contact is set, and always in mock', () {
    final withContact = ProviderContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(AppEnvironment.phone),
        productContactProvider.overrideWithValue('team@example.org'),
      ],
    );
    final mock = ProviderContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
      ],
    );
    addTearDown(withContact.dispose);
    addTearDown(mock.dispose);

    expect(withContact.read(productLookupConfiguredProvider), isTrue);
    expect(mock.read(productLookupConfiguredProvider), isTrue);
  });

  test('user agent carries the configured contact', () {
    expect(
      eyeconUserAgent('1.0.0', 'team@example.org'),
      'EyeCon/1.0.0 (team@example.org)',
    );
  });

  test('not configured: switch on but the port is never called', () async {
    final port = _Port();
    final controller = ProductLookupController(
      port: port,
      settings: () => const UserSettings(productLookupEnabled: true),
      configured: () => false,
    );

    expect(controller.isActive, isFalse);
    expect(await controller.speechFor('8690000000011'), isNull);
    expect(port.calls, 0);
  });

  test('configured and switched on: active', () async {
    final port = _Port();
    final controller = ProductLookupController(
      port: port,
      settings: () => const UserSettings(productLookupEnabled: true),
      configured: () => true,
    );

    expect(controller.isActive, isTrue);
    expect(
      await controller.speechFor('8690000000011'),
      'Ürün veritabanında yok.',
    );
    expect(port.calls, 1);
  });
}
