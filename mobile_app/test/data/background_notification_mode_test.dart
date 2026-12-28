import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/data/phone/android_background_adapter.dart';

/// The foreground notification text is chosen natively from the `glasses`
/// argument of `start`; this checks that the argument follows the single source
/// of truth (`glassesEnvironmentProvider`) for device / phone / mock. The Kotlin
/// side (text selection) cannot be unit-tested here: not verified on a phone.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('eyecon/background');
  Object? startArguments;

  setUp(() {
    startArguments = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'start') startArguments = call.arguments;

          return true;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  for (final environment in AppEnvironment.values) {
    test('${environment.name}: glasses flag only in device', () async {
      final container = ProviderContainer(
        overrides: [appEnvironmentProvider.overrideWithValue(environment)],
      );
      addTearDown(container.dispose);

      final adapter = AndroidBackgroundAdapter(
        glasses: () => container.read(glassesEnvironmentProvider),
      );

      expect(await adapter.start(), isTrue);
      expect(startArguments, {
        'glasses': environment == AppEnvironment.device,
        'english': false,
      });
    });
  }

  test('adapter without a glasses source defaults to no glasses', () async {
    await AndroidBackgroundAdapter().start();

    expect(startArguments, {'glasses': false, 'english': false});
  });
}
