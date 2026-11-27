import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/device/paired_device_store.dart';
import 'package:mobile_app/data/device/device_signal_source.dart';
import 'package:mobile_app/data/device/websocket_client_link.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/domain/ports/device_network_port.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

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
    store = PairedDeviceStore(
      devices: devices,
      secrets: secrets,
      clock: () => now,
    );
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
      ('unsupported', 'otomatik katılamıyor'),
      ('invalid', 'geçersiz'),
    ]) {
      test(reason, () {
        fakeAsync((async) {
          final rig = _Rig(async);

          rig.network.failWith = NetworkJoinException(reason, 'x');

          Object? error;

          rig.source.start().then<void>(
            (_) {},
            onError: (Object e) => error = e,
          );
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
    for (final reason in ['unavailable', 'timeout', 'denied']) {
      test('$reason: başlatma başarılı sayılır; 3 deneme (3/6 sn), sonra '
          'networkFailed ve yavaş otomatik deneme (30 sn, sonra 60 sn)', () {
        fakeAsync((async) {
          final rig = _Rig(async);
          final states = <DeviceConnectionState>[];

          rig.link.connectionStates.listen(states.add);
          rig.network.failWith = NetworkJoinException(reason, 'x');

          var started = false;

          rig.source.start().then((_) => started = true);
          async.flushMicrotasks();

          expect(started, isTrue);
          expect(rig.network.joins, hasLength(1));

          async.elapse(const Duration(seconds: 3));
          expect(rig.network.joins, hasLength(2));

          async.elapse(const Duration(seconds: 6));
          expect(rig.network.joins, hasLength(3));
          expect(rig.link.connectionState, DeviceConnectionState.networkFailed);

          // Durmaz: 30 sn sonra, sonra her 60 sn'de bir yeniden dener.
          async.elapse(const Duration(seconds: 29));
          expect(rig.network.joins, hasLength(3));
          async.elapse(const Duration(seconds: 1));
          expect(rig.network.joins, hasLength(4));
          async.elapse(const Duration(seconds: 59));
          expect(rig.network.joins, hasLength(4));
          async.elapse(const Duration(seconds: 1));
          expect(rig.network.joins, hasLength(5));

          // Durum boyunca ekranda hata kalır; WS yalnız ağ gelince başlar.
          expect(rig.connector.uris, isEmpty);
          expect(states, [DeviceConnectionState.networkFailed]);
        });
      });
    }

    test('üçüncü denemede bulunursa bağlantı başlar, yeniden deneme biter', () {
      fakeAsync((async) {
        final rig = _Rig(async);

        rig.network.failWith = const NetworkJoinException('unavailable', 'x');
        rig.source.start();
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 3));

        rig.network.failWith = null;
        async.elapse(const Duration(seconds: 6));

        expect(rig.network.joins, hasLength(3));
        expect(rig.connector.uris, hasLength(1));
        expect(rig.link.connectionState, DeviceConnectionState.listening);

        async.elapse(const Duration(minutes: 5));
        expect(rig.network.joins, hasLength(3));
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

  group('yeniden dene', () {
    test('networkFailed: sayaçlar sıfırlanır, önce ağa katılır sonra WS', () {
      fakeAsync((async) {
        final rig = _Rig(async);

        rig.network.failWith = const NetworkJoinException('unavailable', 'x');
        rig.source.start();
        async.elapse(const Duration(seconds: 9));
        expect(rig.link.connectionState, DeviceConnectionState.networkFailed);

        // Yine başarısız: yeni bir 3 denemelik dönem başlar.
        rig.source.retry();
        async.flushMicrotasks();
        expect(rig.network.joins, hasLength(4));
        expect(rig.link.connectionState, DeviceConnectionState.listening);

        async.elapse(const Duration(seconds: 9));
        expect(rig.network.joins, hasLength(6));
        expect(rig.link.connectionState, DeviceConnectionState.networkFailed);

        // Gözlük açıldı: katılınır, WebSocket başlar.
        rig.network.failWith = null;
        rig.source.retry();
        async.flushMicrotasks();

        expect(rig.network.joins, hasLength(7));
        expect(rig.connector.uris, hasLength(1));

        rig.handshake(async);
        expect(rig.link.connectionState, DeviceConnectionState.connected);
      });
    });

    test(
      'bağlı değilken: ağa yeniden katılır ve WS geri çekilmesini atlar',
      () {
        fakeAsync((async) {
          final rig = _Rig(async);

          rig.connector.failures = 100;
          rig.source.start();
          async.flushMicrotasks();
          async.elapse(const Duration(seconds: 30)); // geri çekilme 10 sn'de
          final attempts = rig.connector.uris.length;

          rig.connector.failures = 0;
          rig.source.retry();
          async.flushMicrotasks();

          expect(rig.network.joins, hasLength(2));
          expect(rig.connector.uris, hasLength(attempts + 1));
        });
      },
    );

    test('çalışmıyorken etkisizdir', () {
      fakeAsync((async) {
        final rig = _Rig(async);

        rig.source.retry();
        async.flushMicrotasks();

        expect(rig.network.joins, isEmpty);
        expect(rig.connector.uris, isEmpty);
      });
    });
  });

  group('ağ durumu', () {
    test('ağ geri gelince (joined) WS geri çekilmesi atlanır', () {
      fakeAsync((async) {
        final rig = _Rig(async);

        rig.source.start();
        final channel = rig.handshake(async);

        rig.network.emit(NetworkState.lost);
        rig.connector.failures = 100;
        channel.peerClose();
        async.elapse(
          const Duration(seconds: 8),
        ); // sonraki WS denemesi 8,5 sn'de

        final attempts = rig.connector.uris.length;

        rig.connector.failures = 0;
        rig.network.emit(NetworkState.joined);
        async.flushMicrotasks();

        expect(rig.connector.uris, hasLength(attempts + 1));
        expect(rig.network.joins, hasLength(1), reason: 'Android geri getirdi');

        rig.handshake(async);
        expect(rig.link.connectionState, DeviceConnectionState.connected);
      });
    });

    test('kayıp 15 sn içinde biterse yeniden katılınmaz', () {
      fakeAsync((async) {
        final rig = _Rig(async);

        rig.source.start();
        rig.handshake(async);

        rig.network.emit(NetworkState.lost);
        async.elapse(const Duration(seconds: 14));
        rig.network.emit(NetworkState.joined);
        async.elapse(const Duration(minutes: 1));

        expect(rig.network.joins, hasLength(1));
      });
    });

    test('kayıp 15 sn sürerse aynı bilgilerle yeniden katılınır; WS sürer', () {
      fakeAsync((async) {
        final rig = _Rig(async);

        rig.source.start();
        final channel = rig.handshake(async);

        rig.network.emit(NetworkState.lost);
        rig.connector.failures = 100;
        channel.peerClose();
        async.elapse(const Duration(seconds: 14));

        expect(rig.network.joins, hasLength(1));
        // İlk bağlantı + 0,5/1,5/3,5/8,5 sn'deki denemeler; sonraki 18,5 sn'de.
        expect(
          rig.connector.uris,
          hasLength(5),
          reason: 'WS denemeleri kayıp sırasında sürer',
        );

        rig.connector.failures = 0;
        async.elapse(const Duration(seconds: 1));

        expect(rig.network.joins, hasLength(2));
        expect(rig.network.joins.last.ssid, 'EyeCon-A1B2');
        expect(rig.network.joins.last.passphrase, 'gizli-parola');

        // Katılınca WS geri çekilmeyi beklemeden hemen denenir.
        expect(rig.connector.uris, hasLength(6));
        rig.handshake(async);
        expect(rig.link.connectionState, DeviceConnectionState.connected);
      });
    });

    test(
      'kayıp sonrası katılma 3 kez başarısız olursa networkFailed; yavaş deneme sürer',
      () {
        fakeAsync((async) {
          final rig = _Rig(async);

          rig.source.start();
          final channel = rig.handshake(async);

          rig.network.failWith = const NetworkJoinException('unavailable', 'x');
          rig.network.emit(NetworkState.lost);
          rig.connector.failures = 100;
          channel.peerClose();

          async.elapse(const Duration(seconds: 15));
          expect(rig.network.joins, hasLength(2));
          async.elapse(const Duration(seconds: 3));
          expect(rig.network.joins, hasLength(3));
          async.elapse(const Duration(seconds: 6));
          expect(rig.network.joins, hasLength(4));

          expect(rig.link.connectionState, DeviceConnectionState.networkFailed);

          final attempts = rig.connector.uris.length;

          // Yavaş deneme sürer (30 sn sonra); başarısız oldukça WS açılmaz.
          async.elapse(const Duration(seconds: 30));
          expect(rig.network.joins, hasLength(5));
          expect(rig.connector.uris, hasLength(attempts));
          expect(rig.link.connectionState, DeviceConnectionState.networkFailed);

          // Gelen kayıp olayları ek deneme başlatmaz; yalnız yavaş zamanlayıcı çalışır.
          rig.network.emit(NetworkState.lost);
          async.elapse(const Duration(seconds: 30));
          expect(rig.network.joins, hasLength(5));
          async.elapse(const Duration(seconds: 30));
          expect(rig.network.joins, hasLength(6));
        });
      },
    );

    test(
      'kayıp sonrası katılma 5 dk içinde en çok 5 kez; 6.sı networkFailed',
      () {
        fakeAsync((async) {
          final rig = _Rig(async);

          rig.source.start();
          rig.handshake(async);

          for (var i = 0; i < 5; i++) {
            rig.network.emit(NetworkState.lost);
            async.elapse(const Duration(seconds: 15));
            rig.now = rig.now.add(const Duration(seconds: 15));
            expect(rig.network.joins, hasLength(2 + i));
            expect(
              rig.link.connectionState,
              isNot(DeviceConnectionState.networkFailed),
            );
          }

          rig.network.emit(NetworkState.lost);
          async.elapse(const Duration(seconds: 15));

          expect(
            rig.network.joins,
            hasLength(6),
            reason: 'altıncı çağrı yapılmaz',
          );
          expect(rig.link.connectionState, DeviceConnectionState.networkFailed);
        });
      },
    );

    test('pencere dolunca (5 dk) bütçe yenilenir', () {
      fakeAsync((async) {
        final rig = _Rig(async);

        rig.source.start();
        rig.handshake(async);

        for (var i = 0; i < 5; i++) {
          rig.network.emit(NetworkState.lost);
          async.elapse(const Duration(seconds: 15));
        }

        rig.now = rig.now.add(const Duration(minutes: 5));
        rig.network.emit(NetworkState.lost);
        async.elapse(const Duration(seconds: 15));

        expect(rig.network.joins, hasLength(7));
        expect(
          rig.link.connectionState,
          isNot(DeviceConnectionState.networkFailed),
        );
      });
    });
  });

  test('durdurulduktan sonra gelen geç katılma sonucu bağlantı başlatmaz', () {
    fakeAsync((async) {
      final rig = _Rig(async);

      rig.network.gate = Completer();
      rig.source.start();
      async.flushMicrotasks();

      rig.source.stop();
      async.flushMicrotasks();

      rig.network.gate!.complete();
      async.flushMicrotasks();
      async.elapse(const Duration(minutes: 1));

      expect(rig.connector.uris, isEmpty);
      expect(rig.link.isRunning, isFalse);
    });
  });

  group('otomatik toparlanma (dokunuşsuz)', () {
    test('yavaş denemede ağ bulunursa WS kendiliğinden başlar', () {
      fakeAsync((async) {
        final rig = _Rig(async);

        rig.network.failWith = const NetworkJoinException('unavailable', 'x');
        rig.source.start();
        async.elapse(const Duration(seconds: 9));
        expect(rig.link.connectionState, DeviceConnectionState.networkFailed);

        rig.network.failWith = null; // gözlük açıldı

        async.elapse(const Duration(seconds: 30));

        expect(rig.network.joins, hasLength(4));
        expect(rig.connector.uris, hasLength(1));

        rig.handshake(async);
        expect(rig.link.connectionState, DeviceConnectionState.connected);

        // Toparlandıktan sonra daha fazla katılma çağrısı olmaz.
        async.elapse(const Duration(minutes: 10));
        expect(rig.network.joins, hasLength(4));
      });
    });

    test('yavaş deneme aralığı tavanda 60 sn kalır (sınırsız, hız sabit)', () {
      fakeAsync((async) {
        final rig = _Rig(async);

        rig.network.failWith = const NetworkJoinException('timeout', 'x');
        rig.source.start();
        async.elapse(const Duration(seconds: 9));

        final before = rig.network.joins.length;

        async.elapse(const Duration(hours: 1));

        // 30 sn + 59 x 60 sn = 3570 sn içinde 60 deneme.
        expect(rig.network.joins.length - before, 60);
      });
    });

    test('"Yeniden dene" yavaş zamanlayıcıyı sıfırlar ve çifte deneme açmaz', () {
      fakeAsync((async) {
        final rig = _Rig(async);

        rig.network.failWith = const NetworkJoinException('unavailable', 'x');
        rig.source.start();
        async.elapse(const Duration(seconds: 9));
        expect(rig.network.joins, hasLength(3));

        async.elapse(const Duration(seconds: 20));
        rig.source.retry();
        async.flushMicrotasks();
        expect(rig.network.joins, hasLength(4));

        // "Yeniden dene" kendi 3 denemelik döngüsünü başlatır (4., 5., 6.).
        // Eski 30 sn'lik zamanlayıcı (10 sn sonra dolacaktı) 7. denemeyi eklememeli.
        async.elapse(const Duration(seconds: 10));
        expect(rig.network.joins, hasLength(6));
      });
    });

    test('durdurulunca yavaş deneme de sona erer', () {
      fakeAsync((async) {
        final rig = _Rig(async);

        rig.network.failWith = const NetworkJoinException('unavailable', 'x');
        rig.source.start();
        async.elapse(const Duration(seconds: 9));

        rig.source.stop();
        async.flushMicrotasks();

        final joins = rig.network.joins.length;

        async.elapse(const Duration(minutes: 10));
        expect(rig.network.joins, hasLength(joins));
      });
    });

    test(
      'ağ Android tarafından kendiliğinden geri gelirse (joined) bağlanır',
      () {
        fakeAsync((async) {
          final rig = _Rig(async);

          rig.network.failWith = const NetworkJoinException('unavailable', 'x');
          rig.source.start();
          async.elapse(const Duration(seconds: 9));
          expect(rig.link.connectionState, DeviceConnectionState.networkFailed);

          rig.network.emit(NetworkState.joined);
          async.flushMicrotasks();

          expect(rig.connector.uris, hasLength(1));
        });
      },
    );

    test(
      'kayıp sonrası 5 dk / 5 hak: aşılınca hızlı döngü durur, yavaş sürer',
      () {
        fakeAsync((async) {
          final rig = _Rig(async);

          rig.source.start();
          rig.handshake(async);

          for (var i = 0; i < 5; i++) {
            rig.network.emit(NetworkState.lost);
            async.elapse(const Duration(seconds: 15));
          }

          rig.network.emit(NetworkState.lost);
          async.elapse(const Duration(seconds: 15));
          expect(rig.link.connectionState, DeviceConnectionState.networkFailed);
          expect(rig.network.joins, hasLength(6));

          // Hızlı bütçe bitti, ama yavaş döngü 60 sn tavanıyla sürer.
          async.elapse(const Duration(minutes: 3));
          expect(rig.network.joins.length, greaterThan(6));
          expect(rig.network.joins.length, lessThanOrEqualTo(6 + 4));
        });
      },
    );
  });

  group('başarısız deneme sayacı (sesli yönlendirme için)', () {
    test('her başarısızlıkta artar, toparlanınca sıfırlanır', () {
      fakeAsync((async) {
        final rig = _Rig(async);
        final streaks = <int>[];

        rig.source.joinFailureStreak.listen(streaks.add);
        rig.network.failWith = const NetworkJoinException('unavailable', 'x');
        rig.source.start();
        async.elapse(const Duration(seconds: 9));

        expect(streaks, [1, 2, 3]);

        async.elapse(const Duration(seconds: 30));
        expect(streaks, [1, 2, 3, 4]);

        rig.network.failWith = null;
        async.elapse(const Duration(seconds: 60));
        expect(streaks.last, 0);
      });
    });

    test('"Yeniden dene" sayacı sıfırlamaz (aynı kesinti)', () {
      fakeAsync((async) {
        final rig = _Rig(async);
        final streaks = <int>[];

        rig.source.joinFailureStreak.listen(streaks.add);
        rig.network.failWith = const NetworkJoinException('unavailable', 'x');
        rig.source.start();
        async.elapse(const Duration(seconds: 9));
        rig.source.retry();
        async.flushMicrotasks();

        expect(streaks.last, 4);
      });
    });

    test('durdurulunca sayaç sıfırlanır', () {
      fakeAsync((async) {
        final rig = _Rig(async);
        final streaks = <int>[];

        rig.source.joinFailureStreak.listen(streaks.add);
        rig.network.failWith = const NetworkJoinException('unavailable', 'x');
        rig.source.start();
        async.elapse(const Duration(seconds: 9));
        rig.source.stop();
        async.flushMicrotasks();

        expect(streaks.last, 0);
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
