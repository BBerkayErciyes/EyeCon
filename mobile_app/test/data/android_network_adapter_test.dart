import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/device/android_network_adapter.dart';
import 'package:mobile_app/domain/ports/device_network_port.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('eyecon/network');
  const events = EventChannel('eyecon/network_events');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<MethodCall> calls;
  late MockStreamHandlerEventSink? sink;
  late List<NetworkState> states;
  late AndroidNetworkAdapter adapter;

  void respond(Future<Object?> Function(MethodCall call) handler) {
    messenger.setMockMethodCallHandler(channel, (call) {
      calls.add(call);

      return handler(call);
    });
  }

  setUp(() {
    calls = [];
    sink = null;
    states = [];

    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (arguments, eventSink) => sink = eventSink,
      ),
    );
    adapter = AndroidNetworkAdapter();
    adapter.states.listen(states.add);
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockStreamHandler(events, null);
  });

  test('join: kimlik bilgilerini iletir, joining -> joined', () async {
    respond((call) async => 'joined');

    await adapter.join(ssid: 'EyeCon-A1B2', passphrase: 'gizli-parola');
    await pumpEventQueue();

    expect(calls.single.method, 'join');
    expect(calls.single.arguments, {
      'ssid': 'EyeCon-A1B2',
      'passphrase': 'gizli-parola',
    });
    expect(states, [NetworkState.joining, NetworkState.joined]);
    expect(adapter.state, NetworkState.joined);
  });

  test('join: timeout verilirse kanala timeoutMs (ms) olarak gider', () async {
    respond((call) async => 'joined');

    await adapter.join(
      ssid: 'EyeCon-A1B2',
      passphrase: 'gizli-parola',
      timeout: const Duration(seconds: 12),
    );

    expect(calls.single.arguments, {
      'ssid': 'EyeCon-A1B2',
      'passphrase': 'gizli-parola',
      'timeoutMs': 12000,
    });
  });

  test('join: timeout verilmezse timeoutMs anahtarı hiç gönderilmez', () async {
    respond((call) async => 'joined');

    await adapter.join(ssid: 'EyeCon-A1B2', passphrase: 'gizli-parola');

    expect((calls.single.arguments as Map).containsKey('timeoutMs'), isFalse);
  });

  test('sistem reddederse NetworkJoinException(reason) ve failed', () async {
    respond(
      (call) async => throw PlatformException(
        code: 'unavailable',
        message: 'Gözlük ağına katılınamadı.',
      ),
    );

    await expectLater(
      adapter.join(ssid: 'EyeCon-A1B2', passphrase: 'gizli-parola'),
      throwsA(
        isA<NetworkJoinException>()
            .having((e) => e.reason, 'reason', 'unavailable')
            .having((e) => e.message, 'message', 'Gözlük ağına katılınamadı.'),
      ),
    );

    expect(adapter.state, NetworkState.failed);
  });

  group('Kotlin hata kodları (NetworkJoiner.kt)', () {
    test('unsupported_api (API < 29) -> unsupported', () async {
      respond(
        (call) async => throw PlatformException(
          code: 'unsupported_api',
          message: 'Gözlük ağına katılma Android 10 (API 29) gerektirir.',
        ),
      );

      await expectLater(
        adapter.join(ssid: 'EyeCon-A1B2', passphrase: 'gizli-parola'),
        throwsA(
          isA<NetworkJoinException>()
              .having((e) => e.reason, 'reason', 'unsupported')
              .having(
                (e) => e.message,
                'message',
                'Bu cihaz gözlük ağına katılmayı desteklemiyor.',
              ),
        ),
      );

      expect(adapter.state, NetworkState.failed);
    });

    for (final (code, message) in [
      ('cancelled', 'Ağ isteği iptal edildi.'),
      ('invalid', 'Ağ adı ve 8-63 karakterlik parola gerekli.'),
      ('denied', 'Ağ izni verilmedi.'),
      ('unavailable', 'Gözlük ağı bağlanırken kayboldu.'),
    ]) {
      test('$code olduğu gibi geçer', () async {
        respond(
          (call) async => throw PlatformException(code: code, message: message),
        );

        await expectLater(
          adapter.join(ssid: 'EyeCon-A1B2', passphrase: 'gizli-parola'),
          throwsA(
            isA<NetworkJoinException>()
                .having((e) => e.reason, 'reason', code)
                .having((e) => e.message, 'message', message),
          ),
        );

        expect(adapter.state, NetworkState.failed);
      });
    }

    test('beklerken leave: join cancelled ile biter, asılı kalmaz', () async {
      final pending = Completer<Object?>();

      respond((call) async {
        if (call.method == 'leave') {
          // Kotlin: leave() bekleyen Result'ı `cancelled` ile yanıtlar.
          pending.completeError(
            PlatformException(
              code: 'cancelled',
              message: 'Ağ isteği iptal edildi.',
            ),
          );

          return null;
        }

        return pending.future;
      });

      final join = adapter.join(
        ssid: 'EyeCon-A1B2',
        passphrase: 'gizli-parola',
      );
      final outcome = expectLater(
        join,
        throwsA(
          isA<NetworkJoinException>().having(
            (e) => e.reason,
            'reason',
            'cancelled',
          ),
        ),
      );

      await pumpEventQueue();
      await adapter.leave();
      await outcome;

      expect(adapter.state, NetworkState.idle);
    });

    test('hata metinleri SSID ve parolayı içermez', () async {
      const ssid = 'EyeCon-A1B2';
      const passphrase = 'gizli-parola';

      for (final code in [
        'unsupported_api',
        'invalid',
        'denied',
        'unavailable',
        'cancelled',
      ]) {
        respond(
          (call) async => throw PlatformException(code: code, message: 'sabit'),
        );

        try {
          await adapter.join(ssid: ssid, passphrase: passphrase);
          fail('hata bekleniyordu');
        } on NetworkJoinException catch (error) {
          expect('$error', isNot(contains(ssid)));
          expect('$error', isNot(contains(passphrase)));
          expect(error.reason, isNot(contains(ssid)));
        }
      }
    });
  });

  test('platform yoksa unsupported', () async {
    await expectLater(
      adapter.join(ssid: 'x', passphrase: 'y'),
      throwsA(
        isA<NetworkJoinException>().having(
          (e) => e.reason,
          'reason',
          'unsupported',
        ),
      ),
    );

    expect(adapter.state, NetworkState.failed);
  });

  test('ağ kaybı ve geri dönüşü olay kanalından gelir', () async {
    respond((call) async => 'joined');

    await adapter.join(ssid: 'EyeCon-A1B2', passphrase: 'gizli-parola');
    await pumpEventQueue();

    sink!.success('lost');
    await pumpEventQueue();
    expect(adapter.state, NetworkState.lost);

    sink!.success('joined');
    await pumpEventQueue();
    expect(adapter.state, NetworkState.joined);

    expect(states, [
      NetworkState.joining,
      NetworkState.joined,
      NetworkState.lost,
      NetworkState.joined,
    ]);
  });

  test('bilinmeyen olaylar yok sayılır', () async {
    respond((call) async => 'joined');

    await adapter.join(ssid: 'a', passphrase: 'bbbbbbbb');
    await pumpEventQueue();

    sink!.success('garip');
    await pumpEventQueue();

    expect(adapter.state, NetworkState.joined);
  });

  test('leave: kanala iletilir ve idle olur; hata yutulur', () async {
    respond(
      (call) async => call.method == 'leave'
          ? throw PlatformException(code: 'x')
          : 'joined',
    );

    await adapter.join(ssid: 'a', passphrase: 'bbbbbbbb');
    await adapter.leave();

    expect(calls.map((c) => c.method), ['join', 'leave']);
    expect(adapter.state, NetworkState.idle);
  });

  test('PassthroughNetwork: katılım anında tamamlanır', () async {
    final network = PassthroughNetwork();
    final seen = <NetworkState>[];

    network.states.listen(seen.add);

    await network.join(ssid: 'a', passphrase: 'b');
    await network.leave();
    await pumpEventQueue();

    expect(seen, [NetworkState.joined, NetworkState.idle]);
  });
}
