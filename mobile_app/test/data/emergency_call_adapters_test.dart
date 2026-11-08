import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/phone/emergency_call_adapters.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/services/phone_number.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AndroidCallAdapter', () {
    const channel = MethodChannel('eyecon/emergency_call');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    void respond(Future<Object?> Function(MethodCall call) handler) {
      messenger.setMockMethodCallHandler(channel, handler);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }

    test(
      'placed -> callPlaced (onaysız arama); numara kanala iletilir',
      () async {
        MethodCall? received;

        respond((call) async {
          received = call;
          return 'placed';
        });

        expect(
          await AndroidCallAdapter().call('+905551112233'),
          SosOutcome.callPlaced,
        );
        expect(received!.method, 'call');
        expect(received!.arguments, {'number': '+905551112233'});
      },
    );

    test('izin yoksa çevirici açılır -> awaitingUser', () async {
      respond((call) async => 'dialer');

      expect(await AndroidCallAdapter().call('112'), SosOutcome.awaitingUser);
    });

    test('bilinmeyen / hata sonucu -> failed', () async {
      respond((call) async => 'failed');
      expect(await AndroidCallAdapter().call('112'), SosOutcome.failed);

      respond((call) async => throw PlatformException(code: 'x'));
      expect(await AndroidCallAdapter().call('112'), SosOutcome.failed);
    });

    test('kanal yoksa (eklenti yüklenmedi) hata atmaz', () async {
      expect(await AndroidCallAdapter().call('112'), SosOutcome.failed);
      expect(await AndroidCallAdapter().prepare(), isFalse);
    });

    test('prepare izin sonucunu döner', () async {
      respond((call) async => call.method == 'prepare');

      expect(await AndroidCallAdapter().prepare(), isTrue);
    });
  });

  group('IosCallAdapter', () {
    test('tel: URI açar ve kullanıcı onayı bekler', () async {
      Uri? opened;
      final adapter = IosCallAdapter(
        launcher: (uri) async {
          opened = uri;
          return true;
        },
      );

      expect(await adapter.call('+905551112233'), SosOutcome.awaitingUser);
      expect(opened.toString(), 'tel:+905551112233');
    });

    test('açılamazsa veya hata olursa failed', () async {
      expect(
        await IosCallAdapter(launcher: (_) async => false).call('112'),
        SosOutcome.failed,
      );
      expect(
        await IosCallAdapter(
          launcher: (_) async => throw StateError('x'),
        ).call('112'),
        SosOutcome.failed,
      );
    });
  });

  test('UnsupportedCallAdapter her zaman başarısız', () async {
    const adapter = UnsupportedCallAdapter();

    expect(await adapter.call('112'), SosOutcome.failed);
    expect(await adapter.prepare(), isFalse);
  });

  group('normalizePhoneNumber', () {
    test('boşluk, tire, parantez temizlenir', () {
      expect(normalizePhoneNumber('+90 (555) 111-22 33'), '+905551112233');
      expect(normalizePhoneNumber('0555 111 22 33'), '05551112233');
    });

    test('geçersiz değerler null döner', () {
      expect(normalizePhoneNumber(''), isNull);
      expect(normalizePhoneNumber('abc'), isNull);
      expect(normalizePhoneNumber('12345'), isNull);
      expect(normalizePhoneNumber('+1234567890123456'), isNull);
      expect(normalizePhoneNumber('555+1112233'), isNull);
    });
  });
}
