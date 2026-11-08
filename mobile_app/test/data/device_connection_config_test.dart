import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/application/device/paired_device_store.dart';
import 'package:mobile_app/data/device/device_connection_config.dart';
import 'package:mobile_app/data/device/device_signal_source.dart';
import 'package:mobile_app/data/device/websocket_client_link.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';

import '../fakes/fake_ws.dart';
import '../fakes/fakes.dart';

void main() {
  group('DeviceConnectionConfig', () {
    test('varsayılan: SoftAP adresi, Wi-Fi katılımı, uyarı yok', () {
      final config = DeviceConnectionConfig(isRelease: false);

      expect(config.uri, Uri.parse('ws://192.168.4.1:8765/ws'));
      expect(config.netMode, DeviceNetMode.wifi);
      expect(config.skipNetwork, isFalse);
      expect(config.overridden, isFalse);
      expect(config.warning, isNull);
    });

    test('geçerli ws ve wss adresleri kabul edilir ve uyarı verir', () {
      final ws = DeviceConnectionConfig(
        uri: 'ws://10.0.2.2:8765/ws',
        isRelease: false,
      );
      final wss = DeviceConnectionConfig(
        uri: 'wss://pc.local:9000/x',
        isRelease: false,
      );

      expect(ws.uri, Uri.parse('ws://10.0.2.2:8765/ws'));
      expect(ws.overridden, isTrue);
      expect(ws.warning, contains('ws://10.0.2.2:8765/ws'));
      expect(wss.uri.scheme, 'wss');
    });

    test('ws/wss dışı şema ya da host yok reddedilir', () {
      for (final bad in [
        'http://x:1/ws',
        'tcp://x:1',
        'x:8765/ws',
        'ws://',
        '192.168.1.5',
      ]) {
        expect(
          () => DeviceConnectionConfig(uri: bad, isRelease: false),
          throwsArgumentError,
          reason: bad,
        );
      }
    });

    test(
      'EYECON_NET: none ağı atlar, wifi varsayılan, bilinmeyen değer reddedilir',
      () {
        final none = DeviceConnectionConfig(net: 'none', isRelease: false);

        expect(none.skipNetwork, isTrue);
        expect(none.overridden, isTrue);
        expect(none.uri, WebSocketClientLink.defaultUri);
        expect(
          DeviceConnectionConfig(net: 'wifi', isRelease: false).skipNetwork,
          isFalse,
        );
        expect(
          () => DeviceConnectionConfig(net: 'lan', isRelease: false),
          throwsArgumentError,
        );
      },
    );

    test(
      'release derlemesinde geçersiz kılmalar yok sayılır (geçersiz olanlar bile)',
      () {
        final config = DeviceConnectionConfig(
          uri: 'ws://10.0.2.2:8765/ws',
          net: 'none',
          isRelease: true,
        );
        final garbage = DeviceConnectionConfig(
          uri: 'http://x',
          net: '??',
          isRelease: true,
        );

        for (final c in [config, garbage]) {
          expect(c.uri, WebSocketClientLink.defaultUri);
          expect(c.skipNetwork, isFalse);
          expect(c.overridden, isFalse);
          expect(c.warning, isNull);
        }
      },
    );

    test('fromEnvironment tanımsızken varsayılanı verir', () {
      final config = DeviceConnectionConfig.fromEnvironment(isRelease: false);

      expect(config.uri, WebSocketClientLink.defaultUri);
      expect(config.skipNetwork, isFalse);
    });
  });

  group('sağlayıcı bağlantısı', () {
    ProviderContainer containerFor(
      DeviceConnectionConfig config,
      FakeWsConnector connector,
    ) {
      return ProviderContainer(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.device),
          deviceConnectionConfigProvider.overrideWithValue(config),
          wsConnectorProvider.overrideWithValue(connector.call),
          deviceNetworkPortProvider.overrideWithValue(FakeDeviceNetwork()),
        ],
      );
    }

    test('istemci ayardaki adrese bağlanır', () async {
      final connector = FakeWsConnector();
      final container = containerFor(
        DeviceConnectionConfig(uri: 'ws://10.0.2.2:8765/ws', isRelease: false),
        connector,
      );
      addTearDown(container.dispose);

      container.read(webSocketClientLinkProvider).start();
      await pumpEventQueue();

      expect(connector.uris.single, Uri.parse('ws://10.0.2.2:8765/ws'));
    });

    test('varsayılan ayarda SoftAP adresi kullanılır', () async {
      final connector = FakeWsConnector();
      final container = containerFor(
        DeviceConnectionConfig(isRelease: false),
        connector,
      );
      addTearDown(container.dispose);

      container.read(webSocketClientLinkProvider).start();
      await pumpEventQueue();

      expect(connector.uris.single, Uri.parse('ws://192.168.4.1:8765/ws'));
    });

    test('net=none: kayıtlı gözlük ve ağ katılımı olmadan başlar', () async {
      final connector = FakeWsConnector();
      final network = FakeDeviceNetwork();
      final container = ProviderContainer(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.device),
          deviceConnectionConfigProvider.overrideWithValue(
            DeviceConnectionConfig(
              uri: 'ws://10.0.2.2:8765/ws',
              net: 'none',
              isRelease: false,
            ),
          ),
          wsConnectorProvider.overrideWithValue(connector.call),
          deviceNetworkPortProvider.overrideWithValue(network),
        ],
      );
      addTearDown(container.dispose);

      final source = container.read(signalSourceProvider);

      expect(source, isA<DeviceSignalSource>());
      expect((source as DeviceSignalSource).skipNetwork, isTrue);

      await source.start(); // eşleştirilmiş gözlük yok: yine de hata vermez
      await pumpEventQueue();

      expect(network.joins, isEmpty);
      expect(connector.uris.single, Uri.parse('ws://10.0.2.2:8765/ws'));

      await source.stop();

      expect(network.leaveCount, 0);
    });

    test('net=wifi (varsayılan): kayıtlı gözlük şartı sürer', () async {
      final container = containerFor(
        DeviceConnectionConfig(isRelease: false),
        FakeWsConnector(),
      );
      addTearDown(container.dispose);

      final source = container.read(signalSourceProvider);

      expect((source as DeviceSignalSource).skipNetwork, isFalse);
      await expectLater(source.start(), throwsA(isA<DeviceSetupException>()));
    });
  });

  test('DeviceSignalSource skipNetwork: ağ ve kimlik bilgisi gerekmez', () {
    fakeAsync((async) {
      final connector = FakeWsConnector();
      final network = FakeDeviceNetwork();
      final link = WebSocketClientLink(connector: connector.call);
      final store = PairedDeviceStore(
        devices: InMemoryDeviceRepository(),
        secrets: InMemorySecretStore(),
      );
      final source = DeviceSignalSource(
        link: link,
        network: network,
        store: store,
        skipNetwork: true,
      );

      source.start();
      async.flushMicrotasks();

      expect(network.joins, isEmpty);
      expect(connector.uris, hasLength(1));
    });
  });
}
