import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/device/websocket_client_link.dart';
import 'package:mobile_app/data/device/ws_device_ports.dart';
import 'package:mobile_app/data/device/ws_mode_port.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/haptic_command.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

import '../fakes/fake_ws.dart';

class _Rig {
  final connector = FakeWsConnector();
  late final WebSocketClientLink link;

  _Rig() {
    link = WebSocketClientLink(connector: connector.call);
  }

  FakeWsChannel connect(FakeAsync async) {
    link.start();
    async.flushMicrotasks();
    connector.last.receive(helloBytes());
    async.flushMicrotasks();

    return connector.last;
  }
}

void main() {
  group('WsFrameSource', () {
    test('requestCapture istek kimliğini döner ve gönderir', () {
      fakeAsync((async) {
        final rig = _Rig();
        final channel = rig.connect(async);
        final source = WsFrameSource(rig.link, ackEnabled: () => true);

        int? id;

        source.requestCapture(CaptureResolution.svga).then((v) => id = v);
        async.flushMicrotasks();

        expect(id, 1);
        expect(channel.sentOfType(0x82).single.toList(), [0x82, 2, 1, 0]);
      });
    });

    test('bağlı değilse requestCapture StateError verir', () {
      fakeAsync((async) {
        final rig = _Rig();
        final source = WsFrameSource(rig.link, ackEnabled: () => true);

        Object? error;

        source
            .requestCapture(CaptureResolution.vga)
            .then<void>((_) {}, onError: (Object e) => error = e);
        async.flushMicrotasks();

        expect(error, isA<StateError>());
      });
    });

    test('FRAME_DONE yalnızca onay açıkken gönderilir (Full modda yok)', () {
      fakeAsync((async) {
        final rig = _Rig();
        final channel = rig.connect(async);
        var ack = true;
        final source = WsFrameSource(rig.link, ackEnabled: () => ack);

        source.acknowledge(5);
        async.flushMicrotasks();
        expect(channel.sentOfType(0x83).single.toList(), [0x83, 5, 0, 0, 0]);

        ack = false;
        source.acknowledge(6);
        async.flushMicrotasks();
        expect(channel.sentOfType(0x83), hasLength(1));
      });
    });

    test(
      'FRAME_DONE kararı karenin GELDİĞİ andaki moda göre verilir (mod değişse de)',
      () {
        fakeAsync((async) {
          final rig = _Rig();
          final channel = rig.connect(async);
          var ack = false; // Full: streamed frames arrive
          final source = WsFrameSource(rig.link, ackEnabled: () => ack);

          source.frames.listen((_) {});
          channel.receive(frameBytes(sequence: 1));
          async.flushMicrotasks();

          ack = true; // mode switched to Saver while seq 1 was being analysed
          channel.receive(frameBytes(sequence: 2));
          async.flushMicrotasks();

          ack = false; // and back to Full before seq 2 finishes

          source.acknowledge(1);
          source.acknowledge(2);
          async.flushMicrotasks();

          final done = channel.sentOfType(0x83);
          expect(done, hasLength(1));
          expect(done.single.toList(), [0x83, 2, 0, 0, 0]);
        });
      },
    );

    test('kareleri bağlantıdan alır; setStream STREAM_CONTROL gönderir', () {
      fakeAsync((async) {
        final rig = _Rig();
        final channel = rig.connect(async);
        final source = WsFrameSource(rig.link, ackEnabled: () => true);
        final frames = [];

        source.frames.listen(frames.add);
        channel.receive(frameBytes(sequence: 4, requestId: 2));
        async.flushMicrotasks();

        expect(frames.single.requestId, 2);
        expect(
          source.setStream(paused: false, fpsMax: 6, jpegQuality: 15),
          isTrue,
        );
        expect(channel.sentOfType(0x85).single.toList(), [0x85, 0, 6, 15]);
      });
    });
  });

  group('diğer WS portları', () {
    test('WsHapticDriver bağlıyken gönderir, değilken StateError', () {
      fakeAsync((async) {
        final rig = _Rig();
        final driver = WsHapticDriver(rig.link);
        const command = HapticCommand(
          side: HapticSide.right,
          pattern: HapticPattern.pulse,
          intensity: 10,
          duration: Duration(milliseconds: 100),
        );

        Object? error;

        driver
            .send(command)
            .then<void>((_) {}, onError: (Object e) => error = e);
        async.flushMicrotasks();
        expect(error, isA<StateError>());

        final channel = rig.connect(async);

        driver.send(command);
        async.flushMicrotasks();
        expect(channel.sentOfType(0x81), hasLength(1));
      });
    });

    test('WsDeviceEvents düğme/SOS akıtır ve SOS_ACK gönderir', () {
      fakeAsync((async) {
        final rig = _Rig();
        final events = WsDeviceEvents(rig.link);
        final buttons = [];
        final sos = [];

        events.buttons.listen(buttons.add);
        events.sosEvents.listen(sos.add);

        final channel = rig.connect(async);

        channel
          ..receive(buttonBytes(gesture: 1))
          ..receive(sosBytes(1));
        async.flushMicrotasks();

        expect(buttons.single.gesture, ButtonGesture.double);
        expect(sos.single.attempt, 1);

        events.ackSos(SosOutcome.callPlaced);
        async.flushMicrotasks();

        expect(channel.sentOfType(0x86).single.toList(), [0x86, 0]);
      });
    });

    test('WsDeviceStatus ve WsDeviceConnection', () {
      fakeAsync((async) {
        final rig = _Rig();
        final status = WsDeviceStatus(rig.link);
        final connection = WsDeviceConnection(rig.link);
        final batteries = [];

        status.statuses.listen((s) => batteries.add(s.batteryPercent));
        expect(connection.state, DeviceConnectionState.listening);

        rig.connect(async).receive(statusBytes(battery: 33));
        async.flushMicrotasks();

        expect(connection.state, DeviceConnectionState.connected);
        expect(batteries, [33]);
      });
    });
  });

  group('WsModePort', () {
    late ModeStates states;

    test('MODE_STATE yansıtılır; durum güç etkinliğiyle birlikte', () {
      fakeAsync((async) {
        final rig = _Rig();
        final port = WsModePort(rig.link)..start();
        states = ModeStates(port);

        final channel = rig.connect(async);

        channel.receive(
          modeStateBytes(user: 2, override: 1, effective: 1, cause: 3),
        );
        async.flushMicrotasks();

        expect(port.state.userMode, OperatingMode.full);
        expect(port.state.overrideKind, ModeOverride.lowBattery);
        expect(port.state.effective, OperatingMode.saver);
        expect(port.state.cause, ModeCause.override);
        expect(port.state.power, PowerState.active);
        expect(states.seen, hasLength(1));
      });
    });

    test('kritik pilde bağlantı yalnızca SOS penceresidir', () {
      fakeAsync((async) {
        final rig = _Rig();
        final port = WsModePort(rig.link)..start();

        rig
            .connect(async)
            .receive(
              modeStateBytes(user: 1, override: 2, effective: 0, cause: 3),
            );
        async.flushMicrotasks();

        expect(port.state.power, PowerState.sosWindow);
        expect(port.state.overrideKind, ModeOverride.critical);
      });
    });

    test('bağlantı kopunca Grace; kullanıcı modu korunur, kamera yok', () {
      fakeAsync((async) {
        final rig = _Rig();
        final port = WsModePort(rig.link)..start();
        final channel = rig.connect(async);

        channel.receive(modeStateBytes(user: 2, effective: 2));
        async.flushMicrotasks();

        channel.peerClose();
        async.flushMicrotasks();

        expect(port.state.power, PowerState.grace);
        expect(port.state.userMode, OperatingMode.full);
        expect(port.state.effective, OperatingMode.home);
        expect(port.state.cameraAllowed, isFalse);
      });
    });

    test('setMode: MODE_SET gider, eşleşen MODE_STATE gelince true', () {
      fakeAsync((async) {
        final rig = _Rig();
        final port = WsModePort(rig.link)..start();
        final channel = rig.connect(async);

        bool? result;

        port.setMode(OperatingMode.full).then((v) => result = v);
        async.flushMicrotasks();
        expect(channel.sentOfType(0x84).single.toList(), [0x84, 2]);

        channel.receive(modeStateBytes(user: 2, effective: 2, cause: 1));
        async.flushMicrotasks();

        expect(result, isTrue);
      });
    });

    test('setMode: firmware başka mod bildirirse (reddetti) false', () {
      fakeAsync((async) {
        final rig = _Rig();
        final port = WsModePort(rig.link)..start();
        final channel = rig.connect(async);

        bool? result;

        port.setMode(OperatingMode.full).then((v) => result = v);
        async.flushMicrotasks();

        channel.receive(modeStateBytes(user: 1, override: 1, effective: 1));
        async.flushMicrotasks();

        expect(result, isFalse);
      });
    });

    test(
      'setMode: yanıt gelmezse zaman aşımı false; bağlı değilse hemen false',
      () {
        fakeAsync((async) {
          final rig = _Rig();
          final port = WsModePort(rig.link)..start();

          bool? offline;

          port.setMode(OperatingMode.saver).then((v) => offline = v);
          async.flushMicrotasks();
          expect(offline, isFalse);

          rig.connect(async);

          bool? timedOut;

          port.setMode(OperatingMode.saver).then((v) => timedOut = v);
          async.elapse(const Duration(seconds: 3));

          expect(timedOut, isFalse);
        });
      },
    );

    group('setMode yanıt eşleme (cause=phone/sync)', () {
      test(
        'önce override MODE_STATE, sonra yanıt: override yanıt sayılmaz',
        () {
          fakeAsync((async) {
            final rig = _Rig();
            final port = WsModePort(rig.link)..start();
            final channel = rig.connect(async);
            states = ModeStates(port);

            bool? result;

            port.setMode(OperatingMode.full).then((v) => result = v);
            async.flushMicrotasks();

            // Aynı anda pil sınırı başladı (user Saver, cause=override).
            channel.receive(
              modeStateBytes(user: 1, override: 1, effective: 1, cause: 3),
            );
            async.flushMicrotasks();

            expect(result, isNull, reason: 'override yanıt değildir');
            expect(port.state.cause, ModeCause.override);

            channel.receive(
              modeStateBytes(user: 2, override: 1, effective: 1, cause: 1),
            );
            async.flushMicrotasks();

            expect(result, isTrue);
            expect(port.state.userMode, OperatingMode.full);
            expect(port.state.effective, OperatingMode.saver);
            expect(states.seen.map((s) => s.cause), [
              ModeCause.override,
              ModeCause.phone,
            ]);
          });
        },
      );

      test(
        'önce yanıt, sonra override: yanıt eşlenir, override durum olur',
        () {
          fakeAsync((async) {
            final rig = _Rig();
            final port = WsModePort(rig.link)..start();
            final channel = rig.connect(async);

            bool? result;

            port.setMode(OperatingMode.full).then((v) => result = v);
            async.flushMicrotasks();

            channel.receive(modeStateBytes(user: 2, effective: 2, cause: 1));
            channel.receive(
              modeStateBytes(user: 2, override: 1, effective: 1, cause: 3),
            );
            async.flushMicrotasks();

            expect(result, isTrue);
            expect(port.state.cause, ModeCause.override);
            expect(port.state.effective, OperatingMode.saver);
          });
        },
      );

      for (final (name, cause) in [
        ('boot', 0),
        ('button', 2),
        ('override', 3),
      ]) {
        test(
          'yalnızca $name MODE_STATE gelirse yanıt sayılmaz: zaman aşımı false',
          () {
            fakeAsync((async) {
              final rig = _Rig();
              final port = WsModePort(rig.link)..start();
              final channel = rig.connect(async);

              bool? result;

              port.setMode(OperatingMode.full).then((v) => result = v);
              async.flushMicrotasks();

              // İstenen kullanıcı modunu taşısa bile yanıt değildir.
              channel.receive(
                modeStateBytes(user: 2, effective: 2, cause: cause),
              );
              async.flushMicrotasks();

              expect(result, isNull);
              expect(
                port.state.userMode,
                OperatingMode.full,
                reason: 'normal durum güncellemesi olarak işlenir',
              );

              async.elapse(const Duration(seconds: 2));
              expect(result, isFalse);
            });
          },
        );
      }

      test('sync yanıtı (geçersiz istek, Q1) eşlenir', () {
        fakeAsync((async) {
          final rig = _Rig();
          final port = WsModePort(rig.link)..start();
          final channel = rig.connect(async);

          bool? result;

          port.setMode(OperatingMode.saver).then((v) => result = v);
          async.flushMicrotasks();

          channel.receive(modeStateBytes(user: 1, effective: 1, cause: 4));
          async.flushMicrotasks();

          expect(result, isTrue);
        });
      });

      test(
        'beklerken bağlantı koparsa hemen false; yeni el sıkışma yanıt değil',
        () {
          fakeAsync((async) {
            final rig = _Rig();
            final port = WsModePort(rig.link)..start();
            final channel = rig.connect(async);

            bool? result;

            port.setMode(OperatingMode.full).then((v) => result = v);
            async.flushMicrotasks();

            channel.peerClose();
            async.flushMicrotasks();

            expect(result, isFalse);

            // Yeni bağlantının MODE_STATE(cause=sync) sonucu değiştirmez.
            async.elapse(const Duration(milliseconds: 500));
            rig.connector.last.receive(helloBytes());
            async.flushMicrotasks();
            rig.connector.last.receive(modeStateBytes(user: 2, effective: 2));
            async.flushMicrotasks();

            expect(result, isFalse);
          });
        },
      );

      test('yanıt gelirse ve zaman geçerse dinleyici kalmaz (tek sonuç)', () {
        fakeAsync((async) {
          final rig = _Rig();
          final port = WsModePort(rig.link)..start();
          final channel = rig.connect(async);
          final results = <bool>[];

          port.setMode(OperatingMode.full).then(results.add);
          async.flushMicrotasks();
          channel.receive(modeStateBytes(user: 2, effective: 2, cause: 1));
          async.elapse(const Duration(seconds: 5));
          channel.receive(modeStateBytes(user: 0, effective: 0, cause: 1));
          async.flushMicrotasks();

          expect(results, [true]);
        });
      });
    });

    test(
      'cycle etkisizdir (firmware yürütür) ve mevcut modu döner; uyandırma yok',
      () {
        fakeAsync((async) {
          final rig = _Rig();
          final port = WsModePort(rig.link)..start();
          final channel = rig.connect(async);

          channel.receive(modeStateBytes(user: 1, effective: 1));
          async.flushMicrotasks();

          OperatingMode? result;
          bool? woke;

          port.cycle().then((v) => result = v);
          port.wakeFromButton().then((v) => woke = v);
          async.flushMicrotasks();

          expect(result, OperatingMode.saver);
          expect(woke, isFalse);
          expect(channel.sentOfType(0x84), isEmpty);
        });
      },
    );
  });
}

class ModeStates {
  final List<ModeState> seen = [];

  ModeStates(WsModePort port) {
    port.states.listen(seen.add);
  }
}
