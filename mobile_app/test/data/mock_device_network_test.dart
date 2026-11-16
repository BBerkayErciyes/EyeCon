import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/data/mocks/mock_device_network.dart';
import 'package:mobile_app/domain/ports/device_network_port.dart';

import '../support/test_container.dart';

void main() {
  late MockDeviceNetwork network;
  late List<NetworkState> seen;

  setUp(() {
    network = MockDeviceNetwork();
    seen = [];
    network.states.listen(seen.add);
  });

  test('join: joining -> joined; leave: idle', () async {
    await network.join(ssid: 'EyeCon-A1B2', passphrase: 'gizli-parola');
    await network.leave();
    await pumpEventQueue();

    expect(seen, [
      NetworkState.joining,
      NetworkState.joined,
      NetworkState.idle,
    ]);
    expect(network.joinCalls, 1);
    expect(network.leaveCalls, 1);
  });

  test('failWith: join bu hatayı fırlatır, durum failed', () async {
    network.failWith = const NetworkJoinException('unavailable', 'sabit metin');

    await expectLater(
      network.join(ssid: 'EyeCon-A1B2', passphrase: 'gizli-parola'),
      throwsA(
        isA<NetworkJoinException>().having(
          (e) => e.reason,
          'reason',
          'unavailable',
        ),
      ),
    );

    expect(network.state, NetworkState.failed);
  });

  test('gate: sistem penceresi bekleyen join, açılınca tamamlanır', () async {
    final gate = Completer<void>();

    network.gate = gate;

    final pending = network.join(ssid: 'a', passphrase: 'bbbbbbbb');

    await pumpEventQueue();

    expect(network.state, NetworkState.joining);

    gate.complete();
    await pending;

    expect(network.state, NetworkState.joined);
  });

  test(
    'connectionLost: yalnız katılıyken lost; geri dönüş yalnız kayıptan sonra',
    () async {
      network.simulateConnectionLost();
      network.simulateReconnect();

      expect(network.state, NetworkState.idle);

      await network.join(ssid: 'a', passphrase: 'bbbbbbbb');
      network.simulateConnectionLost();

      expect(network.state, NetworkState.lost);

      network.simulateReconnect();
      await pumpEventQueue();

      expect(network.state, NetworkState.joined);
      expect(seen, [
        NetworkState.joining,
        NetworkState.joined,
        NetworkState.lost,
        NetworkState.joined,
      ]);
    },
  );

  test('mock ortamında deviceNetworkPortProvider MockDeviceNetwork verir', () {
    final container = makeContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
      ],
    );

    expect(container.read(deviceNetworkPortProvider), isA<MockDeviceNetwork>());
  });

  test('phone ortamında mock ağ kullanılmaz', () {
    final container = makeContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(AppEnvironment.phone),
      ],
    );

    expect(
      container.read(deviceNetworkPortProvider),
      isNot(isA<MockDeviceNetwork>()),
    );
  });
}
