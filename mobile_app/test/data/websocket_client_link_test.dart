import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/device/websocket_client_link.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/distance_reading.dart';
import 'package:mobile_app/domain/entities/haptic_command.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

import '../fakes/fake_ws.dart';

class _Harness {
  final FakeWsConnector connector = FakeWsConnector();
  final List<DeviceConnectionState> states = [];
  DateTime now = DateTime(2026, 5, 1, 12);

  late final WebSocketClientLink link;

  _Harness() {
    link = WebSocketClientLink(connector: connector.call, clock: () => now);
    link.connectionStates.listen(states.add);
  }

  /// Bağlanır ve geçerli HELLO ile el sıkışmayı tamamlar.
  FakeWsChannel connect(FakeAsync async) {
    link.start();
    async.flushMicrotasks();

    final channel = connector.last;

    channel.receive(helloBytes());
    async.flushMicrotasks();

    return channel;
  }
}

void main() {
  group('bağlanma ve el sıkışma', () {
    test('SoftAP adresine bağlanır; HELLO gelene kadar bağlı sayılmaz', () {
      fakeAsync((async) {
        final h = _Harness();

        h.link.start();
        async.flushMicrotasks();

        expect(h.connector.uris.single.toString(), 'ws://192.168.4.1:8765/ws');
        expect(h.link.connectionState, DeviceConnectionState.listening);
        expect(h.link.isConnected, isFalse);
      });
    });

    test('uyumlu HELLO: HELLO_ACK(kabul) gönderilir ve bağlı olunur', () {
      fakeAsync((async) {
        final h = _Harness();
        final channel = h.connect(async);

        expect(channel.sent.single, [0x80, 2, 2, 0]);
        expect(h.link.connectionState, DeviceConnectionState.connected);
        expect(h.link.hello!.firmware, 'fw');
        expect(h.states, [DeviceConnectionState.connected]);
      });
    });

    test('daha yeni ama uyumlu gözlük kabul edilir', () {
      fakeAsync((async) {
        final h = _Harness();

        h.link.start();
        async.flushMicrotasks();
        h.connector.last.receive(helloBytes(version: 3, minCompatible: 2));
        async.flushMicrotasks();

        expect(h.link.connectionState, DeviceConnectionState.connected);
      });
    });

    test('v1 gözlük: reddedilir, 4001 ile kapanır, yeniden bağlanılmaz', () {
      fakeAsync((async) {
        final h = _Harness();

        h.link.start();
        async.flushMicrotasks();

        final channel = h.connector.last;

        channel.receive(helloBytes(version: 1, minCompatible: 1));
        async.flushMicrotasks();

        expect(channel.sent.single, [0x80, 2, 2, 1]);
        expect(channel.closeCode, 4001);
        expect(channel.closeReason, 'protocol_mismatch');
        expect(h.link.connectionState, DeviceConnectionState.incompatible);

        async.elapse(const Duration(minutes: 5));

        expect(h.connector.channels, hasLength(1));
      });
    });

    test('gözlük daha yeni uygulama istiyorsa (min 3) uyumsuz', () {
      fakeAsync((async) {
        final h = _Harness();

        h.link.start();
        async.flushMicrotasks();
        h.connector.last.receive(helloBytes(version: 3, minCompatible: 3));
        async.flushMicrotasks();

        expect(h.link.connectionState, DeviceConnectionState.incompatible);
      });
    });

    test('retry() uyumsuzluktan sonra yeniden bağlanmayı dener', () {
      fakeAsync((async) {
        final h = _Harness();

        h.link.start();
        async.flushMicrotasks();
        h.connector.last.receive(helloBytes(version: 1, minCompatible: 1));
        async.flushMicrotasks();

        h.link.retry();
        async.flushMicrotasks();

        expect(h.connector.channels, hasLength(2));
        expect(h.link.connectionState, DeviceConnectionState.listening);

        h.connector.last.receive(helloBytes());
        async.flushMicrotasks();

        expect(h.link.connectionState, DeviceConnectionState.connected);
      });
    });

    test('el sıkışmadan önce gelen mesajlar atılır', () {
      fakeAsync((async) {
        final h = _Harness();
        final readings = <DistanceReading>[];

        h.link.readings.listen(readings.add);
        h.link.start();
        async.flushMicrotasks();

        h.connector.last.receive(tofBytes());
        async.flushMicrotasks();
        expect(readings, isEmpty);

        h.connector.last.receive(helloBytes());
        h.connector.last.receive(tofBytes());
        async.flushMicrotasks();
        expect(readings, hasLength(1));
      });
    });

    test(
      '3 sn içinde HELLO gelmezse bağlantı kapatılır ve yeniden denenir',
      () {
        fakeAsync((async) {
          final h = _Harness();

          h.link.start();
          async.flushMicrotasks();

          async.elapse(const Duration(seconds: 3));
          expect(h.connector.channels.first.closed, isTrue);

          async.elapse(const Duration(milliseconds: 500));
          expect(h.connector.channels, hasLength(2));
        });
      },
    );
  });

  group('yeniden bağlanma', () {
    test('başarısız denemelerde bekleme artar: 0.5, 1, 2 sn', () {
      fakeAsync((async) {
        final h = _Harness();

        h.connector.failures = 3;
        h.link.start();
        async.flushMicrotasks();
        expect(h.connector.uris, hasLength(1));

        async.elapse(const Duration(milliseconds: 499));
        expect(h.connector.uris, hasLength(1));
        async.elapse(const Duration(milliseconds: 1));
        expect(h.connector.uris, hasLength(2));

        async.elapse(const Duration(milliseconds: 999));
        expect(h.connector.uris, hasLength(2));
        async.elapse(const Duration(milliseconds: 1));
        expect(h.connector.uris, hasLength(3));

        async.elapse(const Duration(milliseconds: 1999));
        expect(h.connector.uris, hasLength(3));
        async.elapse(const Duration(milliseconds: 1));
        expect(h.connector.uris, hasLength(4));
        expect(h.connector.channels, hasLength(1));
      });
    });

    test('bekleme son değerde (10 sn) sabitlenir', () {
      fakeAsync((async) {
        final h = _Harness();

        h.connector.failures = 100;
        h.link.start();
        async.elapse(const Duration(seconds: 60));

        final before = h.connector.uris.length;

        async.elapse(const Duration(seconds: 30));

        // 30 sn / 10 sn = 3 deneme.
        expect(h.connector.uris.length - before, 3);
      });
    });

    test('başarılı el sıkışma beklemeyi sıfırlar', () {
      fakeAsync((async) {
        final h = _Harness();

        h.connector.failures = 3;
        h.link.start();
        async.elapse(const Duration(seconds: 4));
        h.connector.last.receive(helloBytes());
        async.flushMicrotasks();
        expect(h.link.isConnected, isTrue);

        h.connector.last.peerClose();
        async.flushMicrotasks();
        expect(h.link.connectionState, DeviceConnectionState.listening);

        final count = h.connector.channels.length;

        async.elapse(const Duration(milliseconds: 499));
        expect(h.connector.channels, hasLength(count));
        async.elapse(const Duration(milliseconds: 1));
        expect(h.connector.channels, hasLength(count + 1));
      });
    });

    test(
      'kopunca durum listening olur ve yeni bağlantıda yeniden el sıkışılır',
      () {
        fakeAsync((async) {
          final h = _Harness();
          final first = h.connect(async);

          first.peerClose();
          async.flushMicrotasks();
          async.elapse(const Duration(milliseconds: 500));

          final second = h.connector.last;

          expect(second, isNot(same(first)));
          second.receive(helloBytes());
          async.flushMicrotasks();

          expect(second.sent.single, [0x80, 2, 2, 0]);
          expect(h.states, [
            DeviceConnectionState.connected,
            DeviceConnectionState.listening,
            DeviceConnectionState.connected,
          ]);
        });
      },
    );

    test(
      'canlılık: 12 sn mesaj gelmezse kopmuş sayılır; mesaj sayacı sıfırlar',
      () {
        fakeAsync((async) {
          final h = _Harness();
          final channel = h.connect(async);

          async.elapse(const Duration(seconds: 11));
          expect(h.link.isConnected, isTrue);

          channel.receive(tofBytes());
          async.elapse(const Duration(seconds: 11));
          expect(h.link.isConnected, isTrue);

          async.elapse(const Duration(seconds: 1));
          expect(h.link.isConnected, isFalse);
          expect(channel.closed, isTrue);
          expect(h.link.connectionState, DeviceConnectionState.listening);

          async.elapse(const Duration(milliseconds: 500));
          expect(h.connector.channels, hasLength(2));
        });
      },
    );

    test('stop(): bağlantı kapanır ve yeniden bağlanılmaz', () {
      fakeAsync((async) {
        final h = _Harness();
        final channel = h.connect(async);

        h.link.stop();
        async.flushMicrotasks();

        expect(channel.closed, isTrue);
        expect(channel.closeCode, 1000);
        expect(h.link.connectionState, DeviceConnectionState.listening);

        async.elapse(const Duration(minutes: 2));

        expect(h.connector.channels, hasLength(1));
      });
    });

    test('start() tekrar çağrılırsa ikinci bağlantı açılmaz', () {
      fakeAsync((async) {
        final h = _Harness();

        h.link.start();
        h.link.start();
        async.flushMicrotasks();

        expect(h.connector.channels, hasLength(1));
      });
    });
  });

  group('gelen mesajların dağıtımı', () {
    test('TOF, FRAME, STATUS, MODE_STATE, BUTTON, SOS, STREAM_STATE', () {
      fakeAsync((async) {
        final h = _Harness();
        final readings = <DistanceReading>[];
        final frames = [];
        final statuses = [];
        final modes = [];
        final buttons = [];
        final sos = [];
        final streams = [];

        h.link.readings.listen(readings.add);
        h.link.frames.listen(frames.add);
        h.link.statuses.listen(statuses.add);
        h.link.modeStates.listen(modes.add);
        h.link.buttons.listen(buttons.add);
        h.link.sosEvents.listen(sos.add);
        h.link.streamStates.listen(streams.add);

        final channel = h.connect(async);

        channel
          ..receive(tofBytes(side: 1, mm: 900))
          ..receive(frameBytes(sequence: 9, reason: 2, requestId: 7))
          ..receive(statusBytes(battery: 42))
          ..receive(
            modeStateBytes(user: 2, override: 1, effective: 1, cause: 3),
          )
          ..receive(buttonBytes(button: 1, gesture: 2))
          ..receive(sosBytes(3))
          ..receive(streamStateBytes());
        async.flushMicrotasks();

        expect(readings.single.side, TofSide.right);
        expect(readings.single.distanceMm, 900);
        expect(readings.single.timestamp, h.now);

        expect(frames.single.sequence, 9);
        expect(frames.single.requestId, 7);
        expect(frames.single.tofRightMm, isNull);
        expect(frames.single.tofLeftMm, 800);

        expect(statuses.single.batteryPercent, 42);
        expect(h.link.lastStatus!.rssi, -50);

        expect(modes.single.userMode, OperatingMode.full);
        expect(modes.single.overrideKind, ModeOverride.lowBattery);
        expect(modes.single.effective, OperatingMode.saver);

        expect(buttons.single.side, ButtonSide.right);
        expect(buttons.single.gesture, ButtonGesture.triple);

        expect(sos.single.attempt, 3);
        expect(streams.single.fpsMax, 10);
      });
    });

    test('akış karesinde requestId 0 -> null', () {
      fakeAsync((async) {
        final h = _Harness();
        final frames = [];

        h.link.frames.listen(frames.add);
        h.connect(async).receive(frameBytes(requestId: 0));
        async.flushMicrotasks();

        expect(frames.single.requestId, isNull);
      });
    });

    test(
      'bilinmeyen tür sayılır ve yok sayılır; bozuk mesaj bağlantıyı düşürmez',
      () {
        fakeAsync((async) {
          final h = _Harness();
          final errors = [];

          h.link.protocolErrors.listen(errors.add);

          final channel = h.connect(async);

          channel
            ..receive(Uint8List.fromList([0x7f, 0x00]))
            ..receive(Uint8List.fromList([0x02, 0x00]));
          async.flushMicrotasks();

          expect(h.link.unknownMessages, 1);
          expect(errors, hasLength(1));
          expect(h.link.isConnected, isTrue);
        });
      },
    );
  });

  group('giden mesajlar', () {
    test('bağlı değilken hiçbiri gönderilmez', () {
      fakeAsync((async) {
        final h = _Harness();

        expect(
          h.link.sendHaptic(
            const HapticCommand(
              side: HapticSide.left,
              pattern: HapticPattern.pulse,
              intensity: 1,
              duration: Duration(milliseconds: 1),
            ),
          ),
          isFalse,
        );
        expect(h.link.sendFrameDone(1), isFalse);
        expect(h.link.sendModeSet(OperatingMode.full), isFalse);
        expect(
          h.link.sendStreamControl(paused: false, fpsMax: 5, jpegQuality: 10),
          isFalse,
        );
        expect(h.link.sendCaptureRequest(CaptureResolution.vga), isNull);
      });
    });

    test('el sıkışma bitmeden de gönderilmez', () {
      fakeAsync((async) {
        final h = _Harness();

        h.link.start();
        async.flushMicrotasks();

        expect(h.link.sendModeSet(OperatingMode.saver), isFalse);
        expect(h.connector.last.sent, isEmpty);
      });
    });

    test('MODE_SET, FRAME_DONE, STREAM_CONTROL ve HAPTIC kodlanır', () {
      fakeAsync((async) {
        final h = _Harness();
        final channel = h.connect(async);

        expect(h.link.sendModeSet(OperatingMode.full), isTrue);
        expect(h.link.sendFrameDone(7), isTrue);
        expect(
          h.link.sendStreamControl(paused: true, fpsMax: 8, jpegQuality: 20),
          isTrue,
        );
        expect(
          h.link.sendHaptic(
            const HapticCommand(
              side: HapticSide.both,
              pattern: HapticPattern.continuous,
              intensity: 100,
              duration: Duration(milliseconds: 300),
            ),
          ),
          isTrue,
        );

        expect(channel.sent.skip(1).map((m) => m.toList()), [
          [0x84, 2],
          [0x83, 7, 0, 0, 0],
          [0x85, 1, 8, 20],
          [0x81, 2, 3, 100, 0x2c, 0x01],
        ]);
      });
    });

    test(
      'requestId 1\'den başlar, artar, 65535\'ten sonra 0 atlanıp 1\'e döner',
      () {
        fakeAsync((async) {
          final h = _Harness();
          final channel = h.connect(async);

          expect(h.link.sendCaptureRequest(CaptureResolution.svga), 1);
          expect(h.link.sendCaptureRequest(CaptureResolution.vga), 2);

          // Gönderilen mesajda kimlik little-endian taşınır.
          expect(channel.sentOfType(0x82).first.toList(), [0x82, 2, 1, 0]);
          expect(channel.sentOfType(0x82)[1].toList(), [0x82, 1, 2, 0]);

          late int last;

          for (var i = 3; i <= 65535; i++) {
            last = h.link.sendCaptureRequest(CaptureResolution.qvga)!;
          }

          expect(last, 65535);
          expect(h.link.sendCaptureRequest(CaptureResolution.qvga), 1);
        });
      },
    );
  });

  group('SOS_EVENT yeniden gönderimi ve SOS_ACK', () {
    test('gözlük onay gelene kadar yeniden gönderir; her deneme iletilir', () {
      fakeAsync((async) {
        final h = _Harness();
        final attempts = <int>[];

        h.link.sosEvents.listen((e) => attempts.add(e.attempt));

        final channel = h.connect(async);

        // Gözlük davranışı: SOS_ACK görene kadar saniyede bir yeniden gönder.
        var attempt = 0;

        Timer.periodic(const Duration(seconds: 1), (timer) {
          if (channel.sentOfType(0x86).isNotEmpty) {
            timer.cancel();
            return;
          }

          channel.receive(sosBytes(++attempt));
        });

        async.elapse(const Duration(milliseconds: 3500));
        expect(attempts, [1, 2, 3]);

        h.link.ackSos(SosOutcome.callPlaced);
        async.elapse(const Duration(seconds: 10));

        expect(channel.sentOfType(0x86).single.toList(), [0x86, 0]);
        expect(attempts, [1, 2, 3]);
      });
    });

    test('SOS_ACK sonucu protokol koduna eşlenir', () {
      fakeAsync((async) {
        final h = _Harness();
        final channel = h.connect(async);

        h.link.ackSos(SosOutcome.awaitingUser);

        expect(channel.sentOfType(0x86).single.toList(), [0x86, 1]);
      });
    });

    test('bağlantı yokken verilen onay, yeniden bağlanınca iletilir', () {
      fakeAsync((async) {
        final h = _Harness();
        final first = h.connect(async);

        first.peerClose();
        async.flushMicrotasks();
        h.link.ackSos(SosOutcome.callPlaced);

        expect(first.sentOfType(0x86), isEmpty);

        async.elapse(const Duration(milliseconds: 500));
        h.connector.last.receive(helloBytes());
        async.flushMicrotasks();

        expect(h.connector.last.sentOfType(0x86).single.toList(), [0x86, 0]);
      });
    });

    test('bekleyen onay 60 sn sonra düşer (eski SOS\'a ait olabilir)', () {
      fakeAsync((async) {
        final h = _Harness();
        final first = h.connect(async);

        first.peerClose();
        async.flushMicrotasks();
        h.link.ackSos(SosOutcome.callPlaced);

        h.now = h.now.add(const Duration(seconds: 61));
        async.elapse(const Duration(milliseconds: 500));
        h.connector.last.receive(helloBytes());
        async.flushMicrotasks();

        expect(h.connector.last.sentOfType(0x86), isEmpty);
      });
    });

    test('iletilen onay yeniden bağlanınca tekrar gönderilmez', () {
      fakeAsync((async) {
        final h = _Harness();
        final first = h.connect(async);

        h.link.ackSos(SosOutcome.callPlaced);
        first.peerClose();
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 500));
        h.connector.last.receive(helloBytes());
        async.flushMicrotasks();

        expect(h.connector.last.sentOfType(0x86), isEmpty);
      });
    });
  });

  group('gözlüğün kapanış kodu', () {
    test(
      '4001: uyumsuz; yeniden bağlanma döngüsü yok (el sıkışmadan sonra)',
      () {
        fakeAsync((async) {
          final h = _Harness();
          final channel = h.connect(async);

          channel.peerClose(4001);
          async.flushMicrotasks();

          expect(h.link.connectionState, DeviceConnectionState.incompatible);
          expect(h.states, [
            DeviceConnectionState.connected,
            DeviceConnectionState.incompatible,
          ]);

          async.elapse(const Duration(minutes: 5));
          expect(h.connector.channels, hasLength(1));

          // "Yeniden dene" uyumsuzluktan çıkarır.
          h.link.retry();
          async.flushMicrotasks();
          expect(h.connector.channels, hasLength(2));
        });
      },
    );

    test('4001: HELLO gelmeden kapanışta da uyumsuz', () {
      fakeAsync((async) {
        final h = _Harness();

        h.link.start();
        async.flushMicrotasks();
        h.connector.last.peerClose(4001);
        async.flushMicrotasks();

        expect(h.link.connectionState, DeviceConnectionState.incompatible);
        async.elapse(const Duration(minutes: 1));
        expect(h.connector.channels, hasLength(1));
      });
    });

    for (final code in [1000, 1001, 1006, 1011, null]) {
      test('$code: normal geri çekilme', () {
        fakeAsync((async) {
          final h = _Harness();
          final channel = h.connect(async);

          channel.peerClose(code);
          async.flushMicrotasks();

          expect(h.link.connectionState, DeviceConnectionState.listening);

          async.elapse(const Duration(milliseconds: 500));
          expect(h.connector.channels, hasLength(2));
        });
      });
    }
  });

  group('ağ beklemesi (networkFailed)', () {
    test('holdForNetwork: bağlantı kapanır, denemeler durur', () {
      fakeAsync((async) {
        final h = _Harness();
        final channel = h.connect(async);

        h.link.holdForNetwork();
        async.flushMicrotasks();

        expect(channel.closed, isTrue);
        expect(h.link.connectionState, DeviceConnectionState.networkFailed);

        async.elapse(const Duration(minutes: 5));
        expect(h.connector.channels, hasLength(1));
      });
    });

    test('clearNetworkHold listening yapar ama bağlanmaz; retry bağlanır', () {
      fakeAsync((async) {
        final h = _Harness();

        h.connect(async);
        h.link.holdForNetwork();
        async.flushMicrotasks();

        h.link.clearNetworkHold();
        async.elapse(const Duration(minutes: 1));

        expect(h.link.connectionState, DeviceConnectionState.listening);
        expect(h.connector.channels, hasLength(1));

        h.link.retry();
        async.flushMicrotasks();
        expect(h.connector.channels, hasLength(2));
      });
    });

    test('çalışmıyorken de tutulabilir; start() çıkarır ve bağlanır', () {
      fakeAsync((async) {
        final h = _Harness();

        h.link.holdForNetwork();
        expect(h.link.connectionState, DeviceConnectionState.networkFailed);
        expect(h.link.isRunning, isFalse);

        h.link.start();
        async.flushMicrotasks();

        expect(h.link.connectionState, DeviceConnectionState.listening);
        expect(h.connector.channels, hasLength(1));
      });
    });

    test('uyumsuz durumda clearNetworkHold etkisizdir', () {
      fakeAsync((async) {
        final h = _Harness();

        h.link.start();
        async.flushMicrotasks();
        h.connector.last.receive(helloBytes(version: 1, minCompatible: 1));
        async.flushMicrotasks();

        h.link.clearNetworkHold();

        expect(h.link.connectionState, DeviceConnectionState.incompatible);
      });
    });
  });

  group('kapsam: ağ hatası ve eski bağlantı', () {
    test('akış hatası kopma sayılır: listening, sonra yeniden bağlanır', () {
      fakeAsync((async) {
        final h = _Harness();
        final first = h.connect(async);

        expect(h.link.isConnected, isTrue);

        first.failWithError();
        async.flushMicrotasks();

        expect(h.link.connectionState, DeviceConnectionState.listening);
        expect(h.link.isConnected, isFalse);

        final count = h.connector.channels.length;

        async.elapse(const Duration(milliseconds: 500));

        expect(h.connector.channels, hasLength(count + 1));
      });
    });

    test('bağlantı kurulurken Stop gelirse geç gelen kanal kapatılır', () {
      fakeAsync((async) {
        final pending = Completer<FakeWsChannel>();
        final channel = FakeWsChannel();
        final link = WebSocketClientLink(
          connector: (uri) => pending.future,
          clock: () => DateTime(2026, 5, 1, 12),
        );

        link.start();
        async.flushMicrotasks();
        unawaited(link.stop());
        async.flushMicrotasks();

        pending.complete(channel);
        async.flushMicrotasks();

        expect(channel.closed, isTrue);
        expect(channel.closeCode, 1000);
        expect(link.isConnected, isFalse);

        // Nothing reconnects after Stop.
        async.elapse(const Duration(minutes: 1));
        expect(link.isConnected, isFalse);
      });
    });
  });
}
