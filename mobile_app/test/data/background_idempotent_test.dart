import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/phone/android_background_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('eyecon/background');
  final calls = <String>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);

          return call.method == 'start' ? true : null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('çift start ve çift stop hata vermez', () async {
    final adapter = AndroidBackgroundAdapter();

    expect(await adapter.start(), isTrue);
    expect(await adapter.start(), isTrue);
    await adapter.stop();
    await adapter.stop();

    expect(calls, ['start', 'start', 'stop', 'stop']);
  });

  test('stop sırasında platform hatası yutulur', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(code: 'boom');
        });

    await expectLater(AndroidBackgroundAdapter().stop(), completes);
  });
}
