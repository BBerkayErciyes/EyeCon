import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/phone/android_background_adapter.dart';
import 'package:mobile_app/domain/ports/background_ports.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('eyecon/background');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<String> calls;

  void respond(Future<Object?> Function(MethodCall call) handler) {
    messenger.setMockMethodCallHandler(channel, (call) {
      calls.add(call.method);

      return handler(call);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  setUp(() => calls = []);

  test('start/stop kanala iletilir; başlatma sonucu döner', () async {
    respond((call) async => call.method == 'start' ? true : null);
    final adapter = AndroidBackgroundAdapter();

    expect(await adapter.start(), isTrue);
    await adapter.stop();

    expect(calls, ['start', 'stop']);
  });

  test('sistem başlatmayı reddederse false', () async {
    respond((call) async => false);

    expect(await AndroidBackgroundAdapter().start(), isFalse);
  });

  test('bildirim durumu eşlenir', () async {
    final adapter = AndroidBackgroundAdapter();

    for (final (reply, expected) in [
      ('granted', NotificationPermission.granted),
      ('denied', NotificationPermission.denied),
      ('notRequired', NotificationPermission.notRequired),
      ('bilinmeyen', NotificationPermission.denied),
    ]) {
      respond((call) async => reply);
      expect(await adapter.status(), expected, reason: reply);
    }
  });

  test('izin isteği sonucu döner', () async {
    respond((call) async => true);

    expect(await AndroidBackgroundAdapter().request(), isTrue);
    expect(calls, ['requestNotification']);
  });

  test('kanal yoksa veya hata verirse güvenli varsayılanlar', () async {
    final adapter = AndroidBackgroundAdapter();

    expect(await adapter.start(), isFalse);
    expect(await adapter.status(), NotificationPermission.denied);
    expect(await adapter.request(), isFalse);
    await adapter.stop();

    respond((call) async => throw PlatformException(code: 'x'));

    expect(await adapter.start(), isFalse);
    expect(await adapter.status(), NotificationPermission.denied);
  });

  test('NoBackgroundSupport: servis yok, izin gerekmez', () async {
    const none = NoBackgroundSupport();

    expect(await none.start(), isFalse);
    expect(await none.status(), NotificationPermission.notRequired);
  });
}
