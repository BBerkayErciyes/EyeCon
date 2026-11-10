import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';

import 'support/test_container.dart';

const _ttsChannel = MethodChannel('flutter_tts');

/// Tests run with the single-frame barcode scan (the pre-retry behaviour) so
/// reading tests stay fast and deterministic. The retry policy has its own
/// tests, which set the policy explicitly.
///
/// Guard: a test must not reach the real `flutter_tts` plugin (a missing
/// platform channel throws asynchronously, often after the test ended, and
/// is then blamed on a random other test). Any call on that channel fails
/// the test with a clear message unless it called `allowRealTts()`.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();

  TextReadingController.barcodePolicy = BarcodeScanPolicy.single;

  final touched = <String>[];

  setUp(() {
    realTtsOptIn = false;
    touched.clear();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_ttsChannel, (call) async {
          touched.add(call.method);

          // Same outcome as before the guard: no platform implementation.
          throw MissingPluginException(
            'No implementation found for method ${call.method} on channel '
            'flutter_tts',
          );
        });
  });

  tearDown(() async {
    // Let a pending dispose-time `stop()` reach the handler.
    await Future<void>.delayed(Duration.zero);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_ttsChannel, null);

    if (touched.isNotEmpty && !realTtsOptIn) {
      fail(
        'The real FlutterTtsEngine was used in a test (flutter_tts calls: '
        '${touched.join(', ')}). Build the container with makeContainer() / '
        'withFakeTts() from test/support/test_container.dart so '
        'ttsProvider is a FakeTts, or call allowRealTts() if this test really '
        'needs the real engine.',
      );
    }
  });

  await testMain();
}
