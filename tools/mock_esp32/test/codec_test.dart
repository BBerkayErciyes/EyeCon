import 'dart:convert';
import 'dart:io';

import 'package:mock_esp32/codec.dart';
import 'package:test/test.dart';

/// Runs against the same file the app's `device_protocol_v2_test.dart` uses.
final List<Map<String, dynamic>> vectors = (jsonDecode(
        File('../../docs/protocol_vectors.json').readAsStringSync())['vectors']
    as List)
    .cast<Map<String, dynamic>>();

Map<String, dynamic> vector(String name) =>
    vectors.firstWhere((v) => v['name'] == name);

void main() {
  group('handshake vectors', () {
    test('hello: encode(fields) == hex, decode(hex) == fields', () {
      final hexStr = vector('hello')['hex'] as String;

      expect(
        hex(encode(const Hello(protocolVersion: 2, minCompatible: 2, caps: 0x001f, firmware: 'fw2'))),
        hexStr,
      );

      final m = decode(fromHex(hexStr)) as Hello;
      expect(m.protocolVersion, 2);
      expect(m.minCompatible, 2);
      expect(m.caps, 0x001f);
      expect(m.firmware, 'fw2');
    });

    test('hello_ack: encode(fields) == hex, decode(hex) == fields', () {
      final hexStr = vector('hello_ack')['hex'] as String;

      expect(
        hex(encode(const HelloAck(protocolVersion: 2, minCompatible: 2, status: 0))),
        hexStr,
      );

      final m = decode(fromHex(hexStr)) as HelloAck;
      expect(m.protocolVersion, 2);
      expect(m.minCompatible, 2);
      expect(m.status, 0);
    });

    test('hello_ack rejected encodes status 1', () {
      expect(hex(encode(const HelloAck(status: 1))), '80020201');
    });
  });

  group('messages the mock sends after the handshake', () {
    test('status', () {
      final hexStr = vector('status')['hex'] as String;
      const status = Status(
          batteryPct: 15, flags: 0x3a, rssiDbm: -60, batteryMv: 3650, framesDropped: 3);

      expect(hex(encode(status)), hexStr);

      final m = decode(fromHex(hexStr)) as Status;
      expect(m.batteryPct, 15);
      expect(m.rssiDbm, -60);
      expect(m.batteryMv, 3650);
      expect(m.framesDropped, 3);
    });

    test('status_unknown', () {
      final hexStr = vector('status_unknown')['hex'] as String;

      expect(
        hex(encode(const Status(
            batteryPct: 255, flags: 0, rssiDbm: 0, batteryMv: 0, framesDropped: 0))),
        hexStr,
      );
      expect((decode(fromHex(hexStr)) as Status).batteryPct, 255);
    });

    test('mode_state', () {
      final hexStr = vector('mode_state')['hex'] as String;

      expect(
        hex(encode(const ModeState(userMode: 1, overrideKind: 1, effectiveMode: 1, cause: 3))),
        hexStr,
      );

      final m = decode(fromHex(hexStr)) as ModeState;
      expect([m.userMode, m.overrideKind, m.effectiveMode, m.cause], [1, 1, 1, 3]);
    });
  });

  group('flow messages (step 3): every vector, both directions', () {
    Message dec(String name) => decode(fromHex(vector(name)['hex'] as String));
    String enc(Message m) => hex(encode(m));
    String h(String name) => vector(name)['hex'] as String;

    test('frame (sent): fields and byte-exact re-encode', () {
      final m = dec('frame') as Frame;

      expect([m.seq, m.deviceMs, m.tofLeftMm, m.tofRightMm, m.width, m.height],
          [7, 2000, 800, 0xFFFF, 640, 480]);
      expect([m.reason, m.flags, m.requestId], [2, 3, 5]);
      expect(hex(m.jpeg), 'ffd8ff');
      expect(enc(m), h('frame'));
    });

    test('button_event (sent)', () {
      final m = dec('button_event') as ButtonEvent;

      expect([m.button, m.gesture, m.deviceMs], [1, 2, 5000]);
      expect(enc(m), h('button_event'));
    });

    test('sos_event (sent)', () {
      final m = dec('sos_event') as SosEvent;

      expect([m.attempt, m.deviceMs], [2, 9000]);
      expect(enc(m), h('sos_event'));
    });

    test('stream_state (sent)', () {
      final m = dec('stream_state') as StreamState;

      expect([m.active, m.fpsMax, m.jpegQuality], [1, 10, 12]);
      expect(enc(m), h('stream_state'));
    });

    test('haptic (received)', () {
      final m = dec('haptic') as Haptic;

      expect([m.side, m.pattern, m.intensity, m.durationMs], [0, 2, 200, 500]);
      expect(enc(m), h('haptic'));
    });

    test('capture_request (received)', () {
      final m = dec('capture_request') as CaptureRequest;

      expect([m.resolution, m.requestId], [2, 0x0102]);
      expect(enc(m), h('capture_request'));
    });

    test('frame_done (received)', () {
      final m = dec('frame_done') as FrameDone;

      expect(m.seq, 7);
      expect(enc(m), h('frame_done'));
    });

    test('mode_set (received)', () {
      final m = dec('mode_set') as ModeSet;

      expect(m.userMode, 2);
      expect(enc(m), h('mode_set'));
    });

    test('stream_control (received)', () {
      final m = dec('stream_control') as StreamControl;

      expect([m.paused, m.fpsMax, m.jpegQuality], [0, 10, 12]);
      expect(enc(m), h('stream_control'));
    });

    test('sos_ack (received)', () {
      final m = dec('sos_ack') as SosAck;

      expect(m.outcome, 1);
      expect(enc(m), h('sos_ack'));
    });

    test('tof', () {
      final m = decode(fromHex(h('tof'))) as Tof;
      expect([m.side, m.status, m.mm, m.deviceMs], [0, 0, 1500, 1000]);
      expect(enc(m), h('tof'));
    });

    test('every vector in the file is covered by a typed or generic test', () {
      const typed = {
        'hello', 'hello_ack', 'status', 'status_unknown', 'mode_state', 'frame',
        'button_event', 'sos_event', 'stream_state', 'haptic', 'capture_request',
        'frame_done', 'mode_set', 'stream_control', 'sos_ack', 'tof',
      };
      const generic = {'unknown'};

      expect(vectors.map((v) => v['name']).toSet().difference({...typed, ...generic}), isEmpty);
    });

    test('too-short flow messages are protocol errors', () {
      for (final bad in ['02', '020000dc05', '03', '0601', '0702', '0801', '8100', '8202', '8301', '84', '8500', '86']) {
        expect(() => decode(fromHex(bad)), throwsA(isA<ProtocolFormatException>()), reason: bad);
      }
    });
  });

  group('the remaining vectors (unknown) pass through the generic path', () {
    const modelled = {
      'hello', 'hello_ack', 'status', 'status_unknown', 'mode_state', 'frame',
      'button_event', 'sos_event', 'stream_state', 'haptic', 'capture_request',
      'frame_done', 'mode_set', 'stream_control', 'sos_ack', 'tof',
    };

    for (final v in vectors.where((v) => !modelled.contains(v['name']))) {
      test('${v['name']}: decoded as RawMessage, re-encodes byte for byte', () {
        final bytes = fromHex(v['hex'] as String);
        final m = decode(bytes);

        expect(m, isA<RawMessage>());
        expect(m.type, bytes[0]);
        expect(hex(encode(m)), v['hex']);
      });
    }

    test('unknown type 0x7f is ignorable, not an error', () {
      expect(decode(fromHex(vector('unknown')['hex'] as String)).type, 0x7f);
    });
  });

  group('requestId (log only)', () {
    test('capture_request vector carries 0x0102', () {
      expect(requestIdOf(fromHex(vector('capture_request')['hex'] as String)), 0x0102);
    });

    test('frame vector carries 5', () {
      expect(requestIdOf(fromHex(vector('frame')['hex'] as String)), 5);
    });

    test('messages without a requestId give null', () {
      expect(requestIdOf(fromHex(vector('hello')['hex'] as String)), isNull);
      expect(requestIdOf(fromHex(vector('hello_ack')['hex'] as String)), isNull);
    });
  });

  group('errors and compatibility', () {
    test('short known types throw, longer ones are accepted', () {
      expect(() => decode(fromHex('0102')), throwsA(isA<ProtocolFormatException>()));
      expect(() => decode(fromHex('8002')), throwsA(isA<ProtocolFormatException>()));
      expect(() => decode(fromHex('0402')), throwsA(isA<ProtocolFormatException>()));
      expect(() => decode(fromHex('')), throwsA(isA<ProtocolFormatException>()));
      expect(decode(fromHex('80020200ff')), isA<HelloAck>());
    });

    test('isCompatible follows spec section 3', () {
      expect(isCompatible(peerVersion: 2, peerMinCompatible: 2), isTrue);
      expect(isCompatible(peerVersion: 3, peerMinCompatible: 2), isTrue);
      expect(isCompatible(peerVersion: 1, peerMinCompatible: 1), isFalse);
      expect(isCompatible(peerVersion: 3, peerMinCompatible: 3), isFalse);
    });
  });
}
