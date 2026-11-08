import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/soft_ap_providers.dart';
import 'package:mobile_app/data/device/android_soft_ap_connector.dart';
import 'package:mobile_app/data/mocks/fake_soft_ap_connector.dart';
import 'package:mobile_app/domain/ports/soft_ap_connector.dart';

const _ssid = 'EyeCon-Secret-SSID';
const _pass = 'secret-passphrase-123';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FakeSoftApConnector', () {
    late FakeSoftApConnector fake;
    late List<SoftApState> seen;

    setUp(() {
      fake = FakeSoftApConnector();
      seen = [];
      fake.states.listen(seen.add);
    });

    test('success: connecting -> connected', () async {
      final result = await fake.connect(ssid: _ssid, passphrase: _pass);
      await pumpEventQueue();

      expect(result.isSuccess, isTrue);
      expect(fake.state.status, SoftApStatus.connected);
      expect(seen.map((s) => s.status), [
        SoftApStatus.connecting,
        SoftApStatus.connected,
      ]);
    });

    test('rejected by the user', () async {
      fake.failWith = SoftApFailure.userDenied;

      final result = await fake.connect(ssid: _ssid, passphrase: _pass);

      expect(result.failure, SoftApFailure.userDenied);
      expect(
        fake.state,
        const SoftApState(SoftApStatus.failed, SoftApFailure.userDenied),
      );
    });

    test('timeout', () async {
      fake.failWith = SoftApFailure.timeout;

      expect(
        (await fake.connect(ssid: _ssid, passphrase: _pass)).failure,
        SoftApFailure.timeout,
      );
    });

    test('wrong passphrase: Android only says "unavailable"', () async {
      fake.acceptedPassphrase = 'the-right-one-1';

      final result = await fake.connect(
        ssid: _ssid,
        passphrase: 'wrong-passphrase',
      );

      expect(result.failure, SoftApFailure.unavailable);
    });

    test('connection lost after joining, and back', () async {
      await fake.connect(ssid: _ssid, passphrase: _pass);

      fake.simulateLoss();
      expect(fake.state.status, SoftApStatus.lost);

      fake.simulateReturn();
      expect(fake.state.status, SoftApStatus.connected);
    });

    test('a loss without a connection changes nothing', () {
      fake.simulateLoss();

      expect(fake.state, SoftApState.idle);
    });

    test('connect again replaces a pending attempt', () async {
      fake.gate = Completer<void>();
      final first = fake.connect(ssid: _ssid, passphrase: _pass);
      await pumpEventQueue();

      final second = fake.connect(ssid: _ssid, passphrase: _pass);
      await pumpEventQueue();
      fake.gate!.complete();

      expect(
        (await first).isSuccess,
        isFalse,
        reason: 'the replaced attempt is cut off',
      );
      expect((await second).isSuccess, isTrue);
      expect(fake.connectCalls, 2);
      expect(fake.state.status, SoftApStatus.connected);
    });

    test('connect again after a failure works', () async {
      fake.failWith = SoftApFailure.unavailable;
      await fake.connect(ssid: _ssid, passphrase: _pass);

      fake.failWith = null;

      expect(
        (await fake.connect(ssid: _ssid, passphrase: _pass)).isSuccess,
        isTrue,
      );
    });

    test('disconnect: idle, also while connecting; safe to repeat', () async {
      fake.gate = Completer<void>();
      final pending = fake.connect(ssid: _ssid, passphrase: _pass);
      await pumpEventQueue();

      await fake.disconnect();
      await fake.disconnect();

      expect(fake.state, SoftApState.idle);
      expect((await pending).isSuccess, isFalse);
      expect(fake.disconnectCalls, 2);
    });

    test('state text never contains the SSID or the passphrase', () async {
      await fake.connect(ssid: _ssid, passphrase: _pass);

      expect('${fake.state} $seen', isNot(contains(_ssid)));
      expect('${fake.state} $seen', isNot(contains(_pass)));
    });
  });

  group('AndroidSoftApConnector (method channel mocked)', () {
    const channel = MethodChannel('eyecon/softap');
    const events = EventChannel('eyecon/softap_events');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    late List<MethodCall> calls;
    MockStreamHandlerEventSink? sink;

    void respond(Future<Object?> Function(MethodCall) handler) {
      messenger.setMockMethodCallHandler(channel, (call) {
        calls.add(call);

        return handler(call);
      });
    }

    setUp(() {
      calls = [];
      sink = null;
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(onListen: (_, s) => sink = s),
      );
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockStreamHandler(events, null);
    });

    test(
      'success passes SSID, passphrase and timeout to the platform',
      () async {
        respond((_) async => 'connected');
        final connector = AndroidSoftApConnector();

        final result = await connector.connect(
          ssid: _ssid,
          passphrase: _pass,
          timeout: const Duration(seconds: 20),
        );

        expect(result.isSuccess, isTrue);
        expect(connector.state.status, SoftApStatus.connected);
        expect(calls.single.method, 'connect');
        expect(calls.single.arguments, {
          'ssid': _ssid,
          'passphrase': _pass,
          'timeoutMs': 20000,
        });
      },
    );

    Future<SoftApResult> failing(String code, {int afterMs = 0}) {
      respond((_) async {
        if (afterMs > 0) {
          await Future<void>.delayed(Duration(milliseconds: afterMs));
        }
        throw PlatformException(code: code, message: 'platform text');
      });

      return AndroidSoftApConnector().connect(
        ssid: _ssid,
        passphrase: _pass,
        timeout: const Duration(seconds: 10),
      );
    }

    test('API < 29', () async {
      expect(
        (await failing('unsupported_api')).failure,
        SoftApFailure.unsupportedApi,
      );
    });

    test('missing permission', () async {
      expect(
        (await failing('permission')).failure,
        SoftApFailure.permissionDenied,
      );
    });

    test('invalid arguments', () async {
      expect(
        (await failing('invalid')).failure,
        SoftApFailure.invalidArguments,
      );
    });

    test(
      'unavailable at once = user rejected the dialog (heuristic)',
      () async {
        expect(
          (await failing('unavailable')).failure,
          SoftApFailure.userDenied,
        );
      },
    );

    test(
      'unavailable after a while = not found / wrong passphrase',
      () async {
        expect(
          (await failing('unavailable', afterMs: 2700)).failure,
          SoftApFailure.unavailable,
        );
      },
      timeout: const Timeout(Duration(seconds: 10)),
    );

    test(
      'unavailable near the timeout = timeout',
      () async {
        respond((_) async {
          await Future<void>.delayed(const Duration(milliseconds: 2100));
          throw PlatformException(code: 'unavailable');
        });

        final result = await AndroidSoftApConnector().connect(
          ssid: _ssid,
          passphrase: _pass,
          timeout: const Duration(milliseconds: 3000),
        );

        expect(result.failure, SoftApFailure.timeout);
      },
      timeout: const Timeout(Duration(seconds: 10)),
    );

    test('unknown code', () async {
      expect((await failing('boom')).failure, SoftApFailure.unknown);
    });

    test('no platform side (iOS, desktop): unsupportedApi', () async {
      messenger.setMockMethodCallHandler(channel, null);

      final result = await AndroidSoftApConnector().connect(
        ssid: _ssid,
        passphrase: _pass,
      );

      expect(result.failure, SoftApFailure.unsupportedApi);
    });

    test('loss and return come from the event channel', () async {
      respond((_) async => 'connected');
      final connector = AndroidSoftApConnector();
      final seen = <SoftApStatus>[];

      connector.states.listen((s) => seen.add(s.status));
      await connector.connect(ssid: _ssid, passphrase: _pass);
      await pumpEventQueue();

      sink!.success('lost');
      await pumpEventQueue();
      expect(connector.state.status, SoftApStatus.lost);

      sink!.success('connected');
      await pumpEventQueue();

      expect(seen, [
        SoftApStatus.connecting,
        SoftApStatus.connected,
        SoftApStatus.lost,
        SoftApStatus.connected,
      ]);
    });

    test('connect again while waiting: the stale answer is ignored', () async {
      final first = Completer<Object?>();
      var n = 0;

      respond(
        (_) => n++ == 0 ? first.future : Future<Object?>.value('connected'),
      );
      final connector = AndroidSoftApConnector();

      final a = connector.connect(ssid: _ssid, passphrase: _pass);
      await pumpEventQueue();
      final b = connector.connect(ssid: _ssid, passphrase: _pass);
      await pumpEventQueue();

      first.completeError(PlatformException(code: 'unavailable'));

      expect((await a).isSuccess, isFalse);
      expect((await b).isSuccess, isTrue);
      expect(connector.state.status, SoftApStatus.connected);
    });

    test(
      'disconnect calls the platform and goes idle; safe without a connection',
      () async {
        respond((_) async => null);
        final connector = AndroidSoftApConnector();

        await connector.disconnect();
        await connector.disconnect();

        expect(calls.map((c) => c.method), ['disconnect', 'disconnect']);
        expect(connector.state, SoftApState.idle);
      },
    );

    test('failures never carry the SSID or the passphrase', () async {
      final result = await failing('unavailable');
      final connector = AndroidSoftApConnector();

      expect('${result.failure}', isNot(contains(_ssid)));
      expect('${connector.state}', isNot(contains(_pass)));
    });
  });

  group('provider', () {
    test('mock, phone and non-Android hosts get the fake', () {
      for (final env in [
        AppEnvironment.mock,
        AppEnvironment.phone,
        AppEnvironment.device,
      ]) {
        final container = ProviderContainer(
          overrides: [appEnvironmentProvider.overrideWithValue(env)],
        );
        addTearDown(container.dispose);

        // The tests run on the desktop VM, never on Android.
        expect(
          container.read(softApConnectorProvider),
          isA<FakeSoftApConnector>(),
        );
      }
    });
  });

  test('fakeAsync sanity: the fake needs no timers', () {
    fakeAsync((async) {
      final fake = FakeSoftApConnector();
      SoftApResult? result;

      fake.connect(ssid: _ssid, passphrase: _pass).then((r) => result = r);
      async.flushMicrotasks();

      expect(result?.isSuccess, isTrue);
    });
  });
}
