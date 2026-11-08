import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/application/settings/connection_test_controller.dart';
import 'package:mobile_app/data/device/device_connection_config.dart';
import 'package:mobile_app/domain/ports/device_network_port.dart';

import '../fakes/fakes.dart';

const _ssid = 'EyeCon-A1B2';
const _passphrase = 'gizli-parola-77';

/// Asistanın evresini elle ayarlamak için.
class _PhaseAssistant extends AssistantController {
  final AssistantPhase initial;

  _PhaseAssistant(this.initial);

  @override
  AssistantState build() => AssistantState(phase: initial);
}

/// Beklenmeyen hata fırlatan ağ (NetworkJoinException dışı).
class _ThrowingNetwork extends FakeDeviceNetwork {
  bool failLeave = false;

  @override
  Future<void> join({required String ssid, required String passphrase}) async {
    joins.add((ssid: ssid, passphrase: passphrase));
    throw StateError('platform');
  }

  @override
  Future<void> leave() async {
    leaveCount++;
    if (failLeave) throw StateError('leave');
  }
}

void main() {
  late FakeDeviceNetwork network;
  late List<String> printed;
  DebugPrintCallback? originalPrint;

  ProviderContainer makeContainer({
    AssistantPhase phase = AssistantPhase.idle,
    DeviceNetworkPort? port,
    List<Override> extra = const [],
  }) {
    final container = ProviderContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(AppEnvironment.device),
        deviceNetworkPortProvider.overrideWithValue(port ?? network),
        assistantControllerProvider.overrideWith(() => _PhaseAssistant(phase)),
        ...extra,
      ],
    );
    addTearDown(container.dispose);

    return container;
  }

  setUp(() {
    network = FakeDeviceNetwork();
    printed = [];
    originalPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) printed.add(message);
    };
  });

  tearDown(() => debugPrint = originalPrint!);

  ConnectionTestController controllerOf(ProviderContainer c) =>
      c.read(connectionTestControllerProvider.notifier);

  ConnectionTestState stateOf(ProviderContainer c) =>
      c.read(connectionTestControllerProvider);

  void expectNoSecrets(ProviderContainer c) {
    final message = stateOf(c).message ?? '';

    expect(message, isNot(contains(_ssid)));
    expect(message, isNot(contains(_passphrase)));
    expect(printed.where((l) => l.contains(_ssid)), isEmpty);
    expect(printed.where((l) => l.contains(_passphrase)), isEmpty);
  }

  test(
    'başarı: tek katılma, sonra leave; "Gözlük ağına bağlanıldı."',
    () async {
      final c = makeContainer();

      await controllerOf(c).test(ssid: '  $_ssid ', passphrase: _passphrase);

      expect(
        network.joins.single.ssid,
        _ssid,
        reason: 'baştaki/sondaki boşluk atılır',
      );
      expect(network.joins.single.passphrase, _passphrase);
      expect(network.leaveCount, 1);
      expect(stateOf(c).status, ConnectionTestStatus.success);
      expect(stateOf(c).message, 'Gözlük ağına bağlanıldı.');
      expectNoSecrets(c);
    },
  );

  for (final reason in ['unavailable', 'denied', 'timeout', 'beklenmeyen']) {
    test(
      '$reason: "katılınamadı" mesajı (büyük/küçük harf uyarısıyla); leave',
      () async {
        final c = makeContainer();

        network.failWith = NetworkJoinException(reason, 'Kotlin: $_ssid');

        await controllerOf(c).test(ssid: _ssid, passphrase: _passphrase);

        expect(network.leaveCount, 1);
        expect(stateOf(c).status, ConnectionTestStatus.failed);
        expect(stateOf(c).message, ConnectionTestController.failedMessage);
        expect(stateOf(c).message, contains('büyük ve küçük harfe dikkat'));
        expectNoSecrets(c);
      },
    );
  }

  test('unsupported: telefon sürümü desteklemiyor; leave', () async {
    final c = makeContainer();

    network.failWith = const NetworkJoinException('unsupported', 'x');

    await controllerOf(c).test(ssid: _ssid, passphrase: _passphrase);

    expect(network.leaveCount, 1);
    expect(
      stateOf(c).message,
      'Bu telefon sürümü gözlük bağlantısını desteklemiyor.',
    );
  });

  test('platform invalid: genel geçersiz mesajı; leave', () async {
    final c = makeContainer();

    network.failWith = const NetworkJoinException('invalid', 'x');

    await controllerOf(c).test(ssid: _ssid, passphrase: _passphrase);

    expect(network.leaveCount, 1);
    expect(stateOf(c).message, ConnectionTestController.invalidMessage);
  });

  test('geçersiz bilgi: mevcut doğrulama mesajı; katılma denenmez', () async {
    final c = makeContainer();

    await controllerOf(c).test(ssid: '', passphrase: 'kısa');

    expect(network.joins, isEmpty);
    expect(network.leaveCount, 0);
    expect(stateOf(c).status, ConnectionTestStatus.failed);
    expect(stateOf(c).message, contains('ağ adını girin'));
    expect(stateOf(c).message, contains('8 ile 63'));
  });

  test('zaman aşımı 20 sn: "katılınamadı"; leave', () {
    fakeAsync((async) {
      final c = makeContainer();

      network.gate = Completer<void>(); // sistem hiç yanıt vermez

      controllerOf(c).test(ssid: _ssid, passphrase: _passphrase);
      async.flushMicrotasks();

      expect(stateOf(c).testing, isTrue);

      async.elapse(const Duration(seconds: 19));
      expect(stateOf(c).testing, isTrue);
      expect(network.leaveCount, 0);

      async.elapse(const Duration(seconds: 1));

      expect(stateOf(c).testing, isFalse);
      expect(stateOf(c).message, ConnectionTestController.failedMessage);
      expect(network.leaveCount, 1);
    });
  });

  test('deneme sürerken ikinci çağrı yeni deneme başlatmaz', () async {
    final c = makeContainer();

    network.gate = Completer<void>();

    final first = controllerOf(c).test(ssid: _ssid, passphrase: _passphrase);
    await pumpEventQueue();
    await controllerOf(c).test(ssid: _ssid, passphrase: _passphrase);

    expect(network.joins, hasLength(1));

    network.gate!.complete();
    await first;

    expect(network.leaveCount, 1);
    expect(stateOf(c).status, ConnectionTestStatus.success);
  });

  for (final phase in [
    AssistantPhase.starting,
    AssistantPhase.running,
    AssistantPhase.stopping,
  ]) {
    test('asistan ${phase.name}: deneme yapılmaz, bağlantı bozulmaz', () async {
      final c = makeContainer(phase: phase);

      expect(controllerOf(c).blocked, isTrue);

      await controllerOf(c).test(ssid: _ssid, passphrase: _passphrase);

      expect(network.joins, isEmpty);
      expect(
        network.leaveCount,
        0,
        reason: 'çalışan bağlantının ağı bırakılmaz',
      );
      expect(stateOf(c).status, ConnectionTestStatus.idle);
    });
  }

  test(
    'beklenmeyen hata ve leave hatası: "katılınamadı", leave denenir',
    () async {
      final throwing = _ThrowingNetwork()..failLeave = true;
      final c = makeContainer(port: throwing);

      await controllerOf(c).test(ssid: _ssid, passphrase: _passphrase);

      expect(throwing.leaveCount, 1);
      expect(stateOf(c).message, ConnectionTestController.failedMessage);
      expectNoSecrets(c);
    },
  );

  test('reset önceki sonucu siler; deneme sürerken etkisiz', () async {
    final c = makeContainer();

    await controllerOf(c).test(ssid: _ssid, passphrase: _passphrase);
    controllerOf(c).reset();
    expect(stateOf(c).message, isNull);

    network.gate = Completer<void>();
    unawaited(controllerOf(c).test(ssid: _ssid, passphrase: _passphrase));
    await pumpEventQueue();
    controllerOf(c).reset();
    expect(stateOf(c).testing, isTrue);

    network.gate!.complete();
    await pumpEventQueue();
  });

  test('Android dışı platform: deneme yapılmaz (sahte başarı yok)', () async {
    final c = makeContainer(
      extra: [connectionTestPlatformSupportedProvider.overrideWithValue(false)],
    );

    expect(controllerOf(c).available, isFalse);

    await controllerOf(c).test(ssid: _ssid, passphrase: _passphrase);

    expect(network.joins, isEmpty);
    expect(network.leaveCount, 0);
    expect(stateOf(c).status, ConnectionTestStatus.idle);
  });

  test('EYECON_NET=none (debug/profile): deneme yapılmaz', () async {
    final c = makeContainer(
      extra: [
        deviceConnectionConfigProvider.overrideWithValue(
          DeviceConnectionConfig(net: 'none', isRelease: false),
        ),
      ],
    );

    expect(controllerOf(c).available, isFalse);

    await controllerOf(c).test(ssid: _ssid, passphrase: _passphrase);

    expect(network.joins, isEmpty);
  });

  test('release benzeri: EYECON_NET=none yok sayılır', () async {
    final c = makeContainer(
      extra: [
        deviceConnectionConfigProvider.overrideWithValue(
          DeviceConnectionConfig(net: 'none', isRelease: true),
        ),
      ],
    );

    expect(controllerOf(c).available, isTrue);

    await controllerOf(c).test(ssid: _ssid, passphrase: _passphrase);

    expect(network.joins, hasLength(1));
    expect(network.leaveCount, 1);
  });

  test('platform sağlayıcısı: yalnızca Android true', () {
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;

      final c = ProviderContainer();

      expect(
        c.read(connectionTestPlatformSupportedProvider),
        platform == TargetPlatform.android,
        reason: platform.name,
      );
      c.dispose();
    }

    debugDefaultTargetPlatformOverride = null;
  });
}
