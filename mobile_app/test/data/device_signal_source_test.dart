import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/device/paired_device_store.dart';
import 'package:mobile_app/data/device/device_signal_source.dart';
import 'package:mobile_app/data/device/websocket_client_link.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/domain/ports/device_network_port.dart';

import '../fakes/fake_ws.dart';
import '../fakes/fakes.dart';

class _Rig {
  final connector = FakeWsConnector();
  final network = FakeDeviceNetwork();
  final devices = InMemoryDeviceRepository();
  final secrets = InMemorySecretStore();
  DateTime now = DateTime(2026, 5, 1, 12);

  late final WebSocketClientLink link;
  late final PairedDeviceStore store;
  late final DeviceSignalSource source;

  _Rig(FakeAsync async, {bool paired = true}) {
    link = WebSocketClientLink(connector: connector.call, clock: () => now);
    store = PairedDeviceStore(devices: devices, secrets: secrets, clock: () => now);
    source = DeviceSignalSource(
      link: link,
      network: network,
      store: store,
      clock: () => now,
    );

    if (paired) {
      store.save(ssid: 'EyeCon-A1B2', passphrase: 'gizli-parola');
      async.flushMicrotasks();
    }
  }

  /// Bağlanır ve el sıkışmayı tamamlar.
  FakeWsChannel handshake(FakeAsync async) {
    async.flushMicrotasks();
    connector.last.receive(helloBytes(fw: 'fw-0.2.0'));
    async.flushMicrotasks();

    return connector.last;
  }
}

void main() {
  test('gözlük tanımlı değilse başlatma anlaşılır bir hata verir', () {
    fakeAsync((async) {
      final rig = _Rig(async, paired: false);

      Object? error;

      rig.source.start().then<void>((_) {}, onError: (Object e) => error = e);
      async.flushMicrotasks();

      expect(error, isA<DeviceSetupException>());
      expect('$error', contains('Ayarlar > Gözlük'));
      expect(rig.network.joins, isEmpty);
      expect(rig.connector.uris, isEmpty);
    });
  });

  test('ağa kayıtlı bilgilerle katılır, sonra bağlantıyı başlatır', () {
    fakeAsync((async) {
      final rig = _Rig(async);

      rig.source.start();
      async.flushMicrotasks();

      expect(rig.network.joins.single.ssid, 'EyeCon-A1B2');
      expect(rig.network.joins.single.passphrase, 'gizli-parola');
      expect(rig.connector.uris.single.toString(), 'ws://192.168.4.1:8765/ws');
    });
  });

  test('ağa katılmadan WebSocket başlamaz', () {
    fakeAsync((async) {
      final rig = _Rig(async);

      rig.network.gate = Completer();
      rig.source.start();
      async.flushMicrotasks();

      expect(rig.connector.uris, isEmpty);

      rig.network.gate!.complete();
      async.flushMicrotasks();

      expect(rig.connector.uris, hasLength(1));
    });
  });

  group('kalıcı katılım hataları başlatmayı durdurur', () {
    for (final (reason, expected) in [
      ('denied', 'izni verilmedi'),
      ('unsupported', 'otomatik katılamıyor'),
      ('invalid', 'geçersiz'),
    ]) {
      test(reason, () {
        fakeAsync((async) {
          final rig = _Rig(async);

          rig.network.failWith = NetworkJoinException(reason, 'x');

          Object? error;

          rig.source.start().then<void>((_) {}, onError: (Object e) => error = e);
          async.flushMicrotasks();

          expect(error, isA<DeviceSetupException>());
          expect('$error', contains(expected));
          expect(rig.connector.uris, isEmpty);

          // Hata sonrası arka plan yeniden deneme kalmaz.
          async.elapse(const Duration(minutes: 5));
          expect(rig.network.joins, hasLength(1));
        });
      });
    }
  });

  group('geçici katılım hatası', () {
    test('başlatma başarılı sayılır; artan beklemeyle yeniden denenir', () {
      fakeAsync((async) {
        final rig = _Rig(async);

        rig.network.failWith = const NetworkJoinException('unavailable', 'x');

        var started = false;

        rig.source.start().then((_) => started = true);
        async.flushMicrotasks();

        expect(started, isTrue);
        expect(rig.network.joins, hasLength(1));

        async.elapse(const Duration(seconds: 3));
        expect(rig.network.joins, hasLength(2));

        async.elapse(const Duration(seconds: 6));
        expect(rig.network.joins, hasLength(3));

        // Üçüncü denemede gözlük bulunur: bağlantı başlar, yeniden deneme biter.
        rig.network.failWith = null;
        async.elapse(const Duration(seconds: 12));

        expect(rig.network.joins, hasLength(4));
        expect(rig.connector.uris, hasLength(1));

        async.elapse(const Duration(minutes: 5));
        expect(rig.network.joins, hasLength(4));
      });
    });

    test('durdurulunca yeniden deneme sona erer', () {
      fakeAsync((async) {
        final rig = _Rig(async);

        rig.network.failWith = const NetworkJoinException('timeout', 'x');
        rig.source.start();
        async.flushMicrotasks();

        rig.source.stop();
        async.flushMicrotasks();

        final joins = rig.network.joins.length;

        async.elapse(const Duration(minutes: 5));

        expect(rig.network.joins, hasLength(joins));
        expect(rig.connector.uris, isEmpty);
      });
    });
  });

  group('kayıt', () {
    test('bağlanınca son bağlantı, yazılım ve protokol sürümü yazılır', () {
      fakeAsync((async) {
        final rig = _Rig(async);

        rig.source.start();
        rig.handshake(async);

        final device = rig.devices.records.single;

        expect(device.lastConnectedAt, rig.now);
        expect(device.firmware, 'fw-0.2.0');
        expect(device.protoVersion, 2);
      });
    });

    test('pil yüzdesi en çok 5 dakikada bir kaydedilir', () {
      fakeAsync((async) {
        final rig = _Rig(async);

        rig.source.start();

        final channel = rig.handshake(async);

        channel.receive(statusBytes(battery: 80));
        async.flushMicrotasks();
        expect(rig.devices.records.single.lastBatteryPercent, 80);

        rig.now = rig.now.add(const Duration(minutes: 1));
        channel.receive(statusBytes(battery: 79));
        async.flushMicrotasks();
        expect(rig.devices.records.single.lastBatteryPercent, 80);

        rig.now = rig.now.add(const Duration(minutes: 5));
        channel.receive(statusBytes(battery: 75));
        async.flushMicrotasks();
        expect(rig.devices.records.single.lastBatteryPercent, 75);
      });
    });

    test('bilinmeyen pil (255) kaydedilmez', () {
      fakeAsync((async) {
        final rig = _Rig(async);

        rig.source.start();
        rig.handshake(async).receive(statusBytes(battery: 255));
        async.flushMicrotasks();

        expect(rig.devices.records.single.lastBatteryPercent, isNull);
      });
    });
  });

  test('stop: bağlantı kapanır, ağ bırakılır; yeniden başlatılabilir', () {
    fakeAsync((async) {
      final rig = _Rig(async);

      rig.source.start();
      final channel = rig.handshake(async);

      rig.source.stop();
      async.flushMicrotasks();

      expect(channel.closed, isTrue);
      expect(rig.network.leaveCount, 1);

      async.elapse(const Duration(minutes: 1));
      expect(rig.connector.channels, hasLength(1));

      rig.source.start();
      async.flushMicrotasks();

      expect(rig.network.joins, hasLength(2));
      expect(rig.connector.channels, hasLength(2));
    });
  });

  test('gerçek cihaz kaynağı hiç kendiliğinden bitmez', () {
    fakeAsync((async) {
      final rig = _Rig(async);
      var finished = false;

      rig.source.finished.then((_) => finished = true);
      async.elapse(const Duration(hours: 1));

      expect(finished, isFalse);
      expect(rig.source.label, contains('Gözlük'));
    });
  });
}
