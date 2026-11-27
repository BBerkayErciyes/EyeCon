import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/device/paired_device_store.dart';
import 'package:mobile_app/data/device/android_network_adapter.dart';
import 'package:mobile_app/data/device/device_connection_config.dart';
import 'package:mobile_app/data/device/device_signal_source.dart';
import 'package:mobile_app/data/device/websocket_client_link.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/domain/ports/device_network_port.dart';

import '../fakes/fake_ws.dart';
import '../fakes/fakes.dart';

/// Experiments C (keep the network request open) and D (WifiNetworkSuggestion).
/// Both are OFF by default; nothing here has been tried on a phone or a board.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EYECON_NET_EXPERIMENT', () {
    test('default: no experiment, no warning', () {
      final config = DeviceConnectionConfig(isRelease: false);

      expect(config.experiment, DeviceNetExperiment.none);
      expect(config.warning, isNull);
    });

    test('keep and suggestion are parsed and announced in the warning', () {
      final keep = DeviceConnectionConfig(experiment: 'keep', isRelease: false);
      final suggestion = DeviceConnectionConfig(
        experiment: 'suggestion',
        isRelease: false,
      );

      expect(keep.experiment, DeviceNetExperiment.keepRequest);
      expect(suggestion.experiment, DeviceNetExperiment.suggestion);
      expect(keep.warning, contains('keep'));
      expect(suggestion.overridden, isTrue);
    });

    test('an unknown value is rejected', () {
      expect(
        () => DeviceConnectionConfig(experiment: 'fast', isRelease: false),
        throwsArgumentError,
      );
    });

    test('release ignores the experiment, even an invalid one', () {
      expect(
        DeviceConnectionConfig(experiment: 'keep', isRelease: true).experiment,
        DeviceNetExperiment.none,
      );
      expect(
        DeviceConnectionConfig(experiment: '??', isRelease: true).experiment,
        DeviceNetExperiment.none,
      );
    });
  });

  group('C: keep the network request open', () {
    DeviceSignalSource build(
      FakeAsync async,
      FakeWsConnector connector,
      FakeDeviceNetwork network, {
      required bool keep,
    }) {
      final store = PairedDeviceStore(
        devices: InMemoryDeviceRepository(),
        secrets: InMemorySecretStore(),
      );

      store.save(ssid: 'EyeCon-A1B2', passphrase: 'gizli-parola');
      async.flushMicrotasks();

      return DeviceSignalSource(
        link: WebSocketClientLink(connector: connector.call),
        network: network,
        store: store,
        keepNetworkRequest: keep,
      );
    }

    test('default (off): a loss longer than 15 s re-joins (new request)', () {
      fakeAsync((async) {
        final connector = FakeWsConnector();
        final network = FakeDeviceNetwork();
        final source = build(async, connector, network, keep: false);

        source.start();
        async.flushMicrotasks();
        expect(network.joins, hasLength(1));

        network.emit(NetworkState.lost);
        async.elapse(const Duration(seconds: 15));

        expect(network.joins, hasLength(2));
      });
    });

    test('on: no re-join while the request is held; the system re-match '
        'reconnects', () {
      fakeAsync((async) {
        final connector = FakeWsConnector();
        final network = FakeDeviceNetwork();
        final source = build(async, connector, network, keep: true);

        source.start();
        async.flushMicrotasks();
        connector.last.receive(helloBytes(fw: 'fw-0.2.0'));
        async.flushMicrotasks();

        network.emit(NetworkState.lost);
        async.elapse(const Duration(seconds: 100));

        expect(
          network.joins,
          hasLength(1),
          reason: 'no new request, no dialog',
        );

        final before = connector.uris.length;

        network.emit(NetworkState.joined); // Android matched the old request
        async.flushMicrotasks();

        expect(connector.uris.length, greaterThan(before));
        expect(network.joins, hasLength(1));
      });
    });

    test('on: falls back to a normal re-join after the hold limit', () {
      fakeAsync((async) {
        final connector = FakeWsConnector();
        final network = FakeDeviceNetwork();
        final source = build(async, connector, network, keep: true);

        source.start();
        async.flushMicrotasks();

        network.emit(NetworkState.lost);
        async.elapse(const Duration(seconds: 119));
        expect(network.joins, hasLength(1));

        async.elapse(const Duration(seconds: 1));
        expect(network.joins, hasLength(2));
      });
    });
  });

  group('D: WifiNetworkSuggestion channel methods', () {
    const channel = MethodChannel('eyecon/network');
    const events = EventChannel('eyecon/network_events');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    late List<String> methods;

    setUp(() {
      methods = [];
      messenger.setMockMethodCallHandler(channel, (call) async {
        methods.add(call.method);

        return call.method == 'suggestJoin' || call.method == 'join'
            ? 'joined'
            : null;
      });
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(onListen: (arguments, sink) {}),
      );
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockStreamHandler(events, null);
    });

    test('the default adapter keeps using join and leave', () async {
      final adapter = AndroidNetworkAdapter();

      await adapter.join(ssid: 'EyeCon-A1B2', passphrase: 'gizli-parola');
      await adapter.leave();

      expect(methods, ['join', 'leave']);
    });

    test('the suggestion adapter uses suggestJoin and suggestLeave', () async {
      final adapter = AndroidNetworkAdapter(useSuggestion: true);

      await adapter.join(ssid: 'EyeCon-A1B2', passphrase: 'gizli-parola');
      await adapter.leave();

      expect(methods, ['suggestJoin', 'suggestLeave']);
    });
  });
}
