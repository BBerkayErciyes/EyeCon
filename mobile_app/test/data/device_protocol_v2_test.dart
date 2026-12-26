import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/device/device_protocol_v2.dart';
import 'package:mobile_app/data/device/handshake_policy.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/distance_reading.dart';
import 'package:mobile_app/domain/entities/haptic_command.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

Uint8List _bytes(String hex) => Uint8List.fromList([
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
]);

void main() {
  // Aynı dosya ileride firmware ana makine testlerinde de kullanılacak.
  final vectors =
      (jsonDecode(File('../docs/protocol_vectors.json').readAsStringSync())
              as Map<String, dynamic>)['vectors']
          as List<dynamic>;

  Uint8List vector(String name) {
    final entry = vectors.cast<Map<String, dynamic>>().firstWhere(
      (v) => v['name'] == name,
      orElse: () => throw StateError('Vektör yok: $name'),
    );

    return _bytes(entry['hex'] as String);
  }

  T decoded<T extends V2Message>(String name) =>
      DeviceProtocolV2.decode(vector(name)) as T;

  group('gözlük -> telefon (ortak vektörler)', () {
    test('HELLO', () {
      final m = decoded<V2Hello>('hello');

      expect(m.protocolVersion, 2);
      expect(m.minCompatible, 2);
      expect(m.capabilities, 0x1f);
      expect(m.firmware, 'fw2');
    });

    test('TOF', () {
      final m = decoded<V2Tof>('tof');

      expect(m.side, TofSide.left);
      expect(m.status, RangeStatus.valid);
      expect(m.distanceMm, 1500);
      expect(m.deviceMs, 1000);
    });

    test('FRAME: 21 baytlık başlık, reason/flags/requestId ve JPEG', () {
      final m = decoded<V2Frame>('frame');

      expect(m.sequence, 7);
      expect(m.deviceMs, 2000);
      expect(m.tofLeftMm, 800);
      expect(m.tofRightMm, isNull);
      expect(m.width, 640);
      expect(m.height, 480);
      expect(m.reason, FrameReason.onDemand);
      expect(m.firstOfBurst, isTrue);
      expect(m.leftTriggered, isTrue);
      expect(m.rightTriggered, isFalse);
      expect(m.requestId, 5);
      expect(m.jpegBytes, [0xff, 0xd8, 0xff]);
    });

    test('STATUS: pil, bayraklar, rssi, mV, düşen kare', () {
      final m = decoded<V2Status>('status');

      expect(m.batteryPercent, 15);
      expect(m.lowBattery, isTrue);
      expect(m.critical, isFalse);
      expect(m.charging, isFalse);
      expect(m.cameraReady, isTrue);
      expect(m.tofLeftOk, isTrue);
      expect(m.tofRightOk, isTrue);
      expect(m.rssi, -60);
      expect(m.batteryMv, 3650);
      expect(m.framesDropped, 3);
    });

    test('STATUS: bilinmeyen pil ve mV null olur', () {
      final m = decoded<V2Status>('status_unknown');

      expect(m.batteryPercent, isNull);
      expect(m.batteryMv, isNull);
    });

    test('MODE_STATE', () {
      final m = decoded<V2ModeState>('mode_state');

      expect(m.userMode, OperatingMode.saver);
      expect(m.overrideKind, ModeOverride.lowBattery);
      expect(m.effective, OperatingMode.saver);
      expect(m.cause, ModeCause.override);
    });

    test('BUTTON_EVENT', () {
      final m = decoded<V2ButtonEvent>('button_event');

      expect(m.side, ButtonSide.right);
      expect(m.gesture, ButtonGesture.triple);
      expect(m.deviceMs, 5000);
    });

    test('SOS_EVENT', () {
      final m = decoded<V2SosEvent>('sos_event');

      expect(m.attempt, 2);
      expect(m.deviceMs, 9000);
    });

    test('STREAM_STATE', () {
      final m = decoded<V2StreamState>('stream_state');

      expect(m.active, isTrue);
      expect(m.fpsMax, 10);
      expect(m.jpegQuality, 12);
    });

    test('bilinmeyen tür hata değil, V2Unknown döner', () {
      expect(decoded<V2Unknown>('unknown').type, 0x7f);
    });
  });

  group('telefon -> gözlük (ortak vektörler)', () {
    test('HELLO_ACK', () {
      expect(
        DeviceProtocolV2.encodeHelloAck(
          protocolVersion: 2,
          minCompatible: 2,
          accepted: true,
        ),
        vector('hello_ack'),
      );
    });

    test('HELLO_ACK reddedildi: durum 1', () {
      expect(
        DeviceProtocolV2.encodeHelloAck(
          protocolVersion: 2,
          minCompatible: 2,
          accepted: false,
        ).last,
        1,
      );
    });

    test('HAPTIC', () {
      expect(
        DeviceProtocolV2.encodeHaptic(
          const HapticCommand(
            side: HapticSide.left,
            pattern: HapticPattern.rapid,
            intensity: 200,
            duration: Duration(milliseconds: 500),
          ),
        ),
        vector('haptic'),
      );
    });

    test('CAPTURE_REQUEST requestId ile', () {
      expect(
        DeviceProtocolV2.encodeCaptureRequest(CaptureResolution.svga, 0x0102),
        vector('capture_request'),
      );
    });

    test('CAPTURE_REQUEST uxga is code 3 (proposal)', () {
      expect(DeviceProtocolV2.encodeCaptureRequest(CaptureResolution.uxga, 1), [
        0x82,
        3,
        1,
        0,
      ]);
    });

    test('FRAME_DONE', () {
      expect(DeviceProtocolV2.encodeFrameDone(7), vector('frame_done'));
    });

    test('MODE_SET', () {
      expect(
        DeviceProtocolV2.encodeModeSet(OperatingMode.full),
        vector('mode_set'),
      );
    });

    test('STREAM_CONTROL', () {
      expect(
        DeviceProtocolV2.encodeStreamControl(
          paused: false,
          fpsMax: 10,
          jpegQuality: 12,
        ),
        vector('stream_control'),
      );
    });

    test('STREAM_CONTROL değerleri sınırlar (fps 1-15, kalite 0-63)', () {
      expect(
        DeviceProtocolV2.encodeStreamControl(
          paused: true,
          fpsMax: 99,
          jpegQuality: 200,
        ),
        [0x85, 1, 15, 63],
      );
    });

    test('SOS_ACK', () {
      expect(
        DeviceProtocolV2.encodeSosAck(SosOutcome.awaitingUser),
        vector('sos_ack'),
      );
    });
  });

  group('bozuk girdiler', () {
    test('boş mesaj', () {
      expect(
        () => DeviceProtocolV2.decode(Uint8List(0)),
        throwsFormatException,
      );
    });

    test('bilinen tür kısaysa FormatException', () {
      for (final hex in [
        '01',
        '0200',
        '03000000',
        '0403',
        '0501',
        '0601',
        '0701',
        '0801',
      ]) {
        expect(
          () => DeviceProtocolV2.decode(_bytes(hex)),
          throwsFormatException,
          reason: hex,
        );
      }
    });

    test('FRAME başlığı var ama JPEG yoksa FormatException', () {
      final header = vector('frame').sublist(0, 21);

      expect(() => DeviceProtocolV2.decode(header), throwsFormatException);
    });

    test('aralık dışı sabit değerler FormatException', () {
      expect(
        () => DeviceProtocolV2.decode(_bytes('0509000000')),
        throwsFormatException,
      );
      expect(
        () => DeviceProtocolV2.decode(_bytes('0501090000')),
        throwsFormatException,
      );
      expect(
        () => DeviceProtocolV2.decode(_bytes('0501000009')),
        throwsFormatException,
      );
      expect(
        () => DeviceProtocolV2.decode(_bytes('06090000000000')),
        throwsFormatException,
      );
      expect(
        () => DeviceProtocolV2.decode(_bytes('020900dc05e8030000')),
        throwsFormatException,
      );
    });

    test('uzun yük kabul edilir (ileri uyumluluk)', () {
      final longer = Uint8List.fromList([...vector('mode_state'), 0xaa, 0xbb]);

      expect(DeviceProtocolV2.decode(longer), isA<V2ModeState>());
    });
  });

  group('HandshakePolicy', () {
    const policy = HandshakePolicy();

    test('v2 / min 2 karşılıklı uyumlu', () {
      expect(policy.isCompatible(peerVersion: 2, peerMinCompatible: 2), isTrue);
    });

    test('daha yeni gözlük eski uygulamayı kabul ediyorsa uyumlu', () {
      expect(policy.isCompatible(peerVersion: 3, peerMinCompatible: 2), isTrue);
    });

    test('gözlük daha yeni uygulama istiyorsa uyumsuz (min > bizim sürüm)', () {
      expect(
        policy.isCompatible(peerVersion: 3, peerMinCompatible: 3),
        isFalse,
      );
    });

    test('v1 gözlük uyumsuz (min altında)', () {
      expect(
        policy.isCompatible(peerVersion: 1, peerMinCompatible: 1),
        isFalse,
      );
    });
  });

  test('vektör dosyasındaki her vektör için en az bir test vardır', () {
    final names = vectors.map((v) => (v as Map)['name']).toSet();

    expect(
      names,
      containsAll([
        'hello',
        'tof',
        'frame',
        'status',
        'mode_state',
        'button_event',
        'sos_event',
        'stream_state',
        'unknown',
        'hello_ack',
        'haptic',
        'capture_request',
        'frame_done',
        'mode_set',
        'stream_control',
        'sos_ack',
      ]),
    );
  });
}
