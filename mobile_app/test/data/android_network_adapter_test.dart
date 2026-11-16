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

  group('[NET] günlüğü: sonuç sınıfı ve süre (sahte saat)', () {
    late DateTime now;
    late List<String> logs;
    late AndroidNetworkAdapter timed;

    setUp(() {
      now = DateTime(2026, 11, 18, 12);
      logs = [];
      timed = AndroidNetworkAdapter(log: logs.add, clock: () => now);
    });

    Future<void> joinTaking(
      Duration takes, {
      String? failWithCode,
      Duration? timeout,
    }) async {
      respond((call) async {
        now = now.add(takes);

        if (failWithCode != null) {
          throw PlatformException(code: failWithCode, message: 'sabit');
        }

        return 'joined';
      });

      try {
        await timed.join(
          ssid: 'EyeCon-A1B2',
          passphrase: 'gizli-parola',
          timeout: timeout,
        );
      } on NetworkJoinException {
        // The result is read from the log.
      }
    }

    test('başarılı katılım: sonuç=joined ve geçen süre ms', () async {
      await joinTaking(const Duration(milliseconds: 1234));

      expect(logs, ['[NET] sonuç=joined süre=1234 ms']);
    });

    for (final (code, resultClass) in [
      ('denied', 'userDenied'),
      ('timeout', 'timeout'),
      ('invalid', 'invalid'),
      // Android cannot tell a rejected dialog, a missing SSID, a wrong
      // passphrase and a timeout apart: all arrive as `unavailable`.
      ('unavailable', 'failed'),
      ('unsupported_api', 'failed'),
      ('cancelled', 'failed'),
      ('beklenmeyen', 'failed'),
    ]) {
      test('hata kodu $code -> sonuç=$resultClass, süre ölçülür', () async {
        await joinTaking(
          const Duration(milliseconds: 2500),
          failWithCode: code,
        );

        expect(logs, ['[NET] sonuç=$resultClass süre=2500 ms']);
      });
    }

    test('süre hızlı da yavaş da aynı sınıfı verir (sezgi yok)', () async {
      await joinTaking(
        const Duration(milliseconds: 300),
        failWithCode: 'unavailable',
      );
      await joinTaking(
        const Duration(seconds: 30),
        failWithCode: 'unavailable',
      );

      expect(logs, [
        '[NET] sonuç=failed süre=300 ms',
        '[NET] sonuç=failed süre=30000 ms',
      ]);
    });

    test('platform yoksa sonuç=failed', () async {
      try {
        await timed.join(ssid: 'x', passphrase: 'yyyyyyyy');
      } on NetworkJoinException {
        // Expected.
      }

      expect(logs, ['[NET] sonuç=failed süre=0 ms']);
    });

    test('ağ kaybı: sonuç=lost, katılımdan beri geçen süre', () async {
      await joinTaking(const Duration(milliseconds: 800));
      await pumpEventQueue();

      now = now.add(const Duration(seconds: 42));
      sink!.success('lost');
      await pumpEventQueue();

      expect(logs, [
        '[NET] sonuç=joined süre=800 ms',
        '[NET] sonuç=lost süre=42000 ms',
      ]);
    });

    test(
      'Android kendisi yeniden katılırsa kayıp süresi yeniden başlar',
      () async {
        await joinTaking(const Duration(milliseconds: 100));
        await pumpEventQueue();

        now = now.add(const Duration(seconds: 10));
        sink!.success('joined');
        await pumpEventQueue();

        now = now.add(const Duration(seconds: 3));
        sink!.success('lost');
        await pumpEventQueue();

        expect(logs.last, '[NET] sonuç=lost süre=3000 ms');
      },
    );

    test(
      'günlük SSID, parola ya da adres içermez; timeout da girmez',
      () async {
        await joinTaking(
          const Duration(milliseconds: 50),
          timeout: const Duration(seconds: 5),
        );
        await joinTaking(
          const Duration(milliseconds: 60),
          failWithCode: 'unavailable',
        );

        final text = logs.join('\n');

        expect(text, isNot(contains('EyeCon-A1B2')));
        expect(text, isNot(contains('gizli-parola')));
        expect(text, isNot(contains('192.168')));
        expect(
          logs.every(
            (l) => RegExp(r'^\[NET\] sonuç=\w+ süre=\d+ ms$').hasMatch(l),
          ),
          isTrue,
        );
      },
    );

    test('log verilmezse sessiz çalışır', () async {
      respond((call) async => 'joined');

      await AndroidNetworkAdapter().join(ssid: 'a', passphrase: 'bbbbbbbb');
    });
  });
}
