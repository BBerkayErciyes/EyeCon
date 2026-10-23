import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/device/device_link.dart';
import 'package:mobile_app/data/device/device_protocol.dart';
import 'package:mobile_app/data/device/websocket_server.dart';
import 'package:mobile_app/data/device/ws_device_ports.dart';
import 'package:mobile_app/domain/entities/distance_reading.dart';
import 'package:mobile_app/domain/entities/haptic_command.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

// ESP32 tarafının gönderdiği mesajları üreten test yardımcıları.

Uint8List _tof(int side, int status, int mm, int deviceMs) {
  final data = ByteData(9)
    ..setUint8(0, 0x02)
    ..setUint8(1, side)
    ..setUint8(2, status)
    ..setUint16(3, mm, Endian.little)
    ..setUint32(5, deviceMs, Endian.little);

  return data.buffer.asUint8List();
}

Uint8List _frame({
  required int seq,
  required int tofLeft,
  required int tofRight,
  List<int> jpeg = const [0xFF, 0xD8, 0xFF, 0xD9],
}) {
  final header = ByteData(17)
    ..setUint8(0, 0x03)
    ..setUint32(1, seq, Endian.little)
    ..setUint32(5, 1000, Endian.little)
    ..setUint16(9, tofLeft, Endian.little)
    ..setUint16(11, tofRight, Endian.little)
    ..setUint16(13, 640, Endian.little)
    ..setUint16(15, 480, Endian.little);

  return Uint8List.fromList([...header.buffer.asUint8List(), ...jpeg]);
}

void main() {
  group('DeviceProtocolCodec', () {
    test('TOF çözülür; 0xFFFF mesafe "yok" sayılır', () {
      final ok = DeviceProtocolCodec.decode(_tof(1, 0, 420, 77)) as TofMessage;
      final none =
          DeviceProtocolCodec.decode(_tof(0, 2, noDistance, 1)) as TofMessage;

      expect(ok.side, TofSide.right);
      expect(ok.status, RangeStatus.valid);
      expect(ok.distanceMm, 420);
      expect(ok.deviceMs, 77);
      expect(none.status, RangeStatus.invalid);
      expect(none.distanceMm, isNull);
    });

    test('FRAME başlığı ve JPEG yükü ayrıştırılır', () {
      final message = DeviceProtocolCodec.decode(
        _frame(seq: 9, tofLeft: 800, tofRight: noDistance),
      ) as FrameMessage;

      expect(message.sequence, 9);
      expect(message.tofLeftMm, 800);
      expect(message.tofRightMm, isNull);
      expect(message.width, 640);
      expect(message.height, 480);
      expect(message.jpegBytes, [0xFF, 0xD8, 0xFF, 0xD9]);
    });

    test('HELLO ve STATUS çözülür', () {
      final hello = DeviceProtocolCodec.decode(
        Uint8List.fromList([0x01, 1, ...'fw-0.1'.codeUnits]),
      ) as HelloMessage;
      final status = DeviceProtocolCodec.decode(
        Uint8List.fromList([0x04, 87, 0xC4]),
      ) as StatusMessage;

      expect(hello.protocolVersion, 1);
      expect(hello.firmware, 'fw-0.1');
      expect(status.batteryPercent, 87);
      expect(status.rssi, -60);
    });

    test('bozuk mesajlar FormatException fırlatır', () {
      for (final bad in [
        Uint8List(0),
        Uint8List.fromList([0x7F]),
        Uint8List.fromList([0x02, 0, 0]),
        Uint8List.fromList([0x02, 9, 0, 0, 0, 0, 0, 0, 0]),
        Uint8List.fromList([0x03, 0, 0, 0, 0]),
      ]) {
        expect(() => DeviceProtocolCodec.decode(bad), throwsFormatException);
      }
    });

    test('telefon → ESP32 mesajları beklenen baytları üretir', () {
      final haptic = DeviceProtocolCodec.encodeHaptic(
        const HapticCommand(
          side: HapticSide.left,
          pattern: HapticPattern.rapid,
          intensity: 300,
          duration: Duration(milliseconds: 500),
        ),
      );

      expect(haptic, [0x81, 0, 2, 255, 0xF4, 0x01]);
      expect(
        DeviceProtocolCodec.encodeCaptureRequest(CaptureResolution.vga),
        [0x82, 1],
      );
      expect(DeviceProtocolCodec.encodeFrameDone(258), [0x83, 2, 1, 0, 0]);
    });
  });

  group('WebSocketServer + DeviceLink (sahte ESP32 istemcisiyle)', () {
    late WebSocketServer server;
    late DeviceLink link;
    late WebSocket device;

    Future<void> connect() async {
      final connected = server.states
          .firstWhere((state) => state == DeviceConnectionState.connected);

      device = await WebSocket.connect(
        'ws://127.0.0.1:${server.boundPort}/ws',
      );

      await connected;
    }

    setUp(() async {
      server = WebSocketServer(port: 0);
      link = DeviceLink(server, clock: () => DateTime(2026, 1, 1));

      await link.start();
    });

    tearDown(() async {
      await device.close();
      await link.stop();
    });

    test('ToF ve FRAME mesajları port akışlarına düşer', () async {
      await connect();

      final reading = link.readings.first;
      final frame = link.frames.first;

      device
        ..add(_tof(0, 0, 350, 5))
        ..add(_frame(seq: 3, tofLeft: 350, tofRight: noDistance));

      final r = await reading.timeout(const Duration(seconds: 2));
      final f = await frame.timeout(const Duration(seconds: 2));

      expect(r.side, TofSide.left);
      expect(r.distanceMm, 350);
      expect(r.timestamp, DateTime(2026, 1, 1));
      expect(f.sequence, 3);
      expect(f.tofRightMm, isNull);
      expect(f.receivedAt, DateTime(2026, 1, 1));
    });

    test('haptic komutu ESP32 tarafında beklenen baytlarla alınır', () async {
      await connect();

      final received = device.first;

      await WsHapticDriver(link).send(
        const HapticCommand(
          side: HapticSide.right,
          pattern: HapticPattern.pulse,
          intensity: 200,
          duration: Duration(milliseconds: 250),
        ),
      );

      final data = await received.timeout(const Duration(seconds: 2));

      expect(data, [0x81, 1, 0, 200, 0xFA, 0x00]);
    });

    test('bozuk mesaj protocolErrors\'a düşer, bağlantı açık kalır', () async {
      await connect();

      final error = link.protocolErrors.first;
      final reading = link.readings.first;

      device
        ..add(Uint8List.fromList([0x7F]))
        ..add(_tof(1, 0, 900, 6));

      expect(await error.timeout(const Duration(seconds: 2)),
          isA<FormatException>());
      expect((await reading.timeout(const Duration(seconds: 2))).distanceMm,
          900);
      expect(link.connectionState, DeviceConnectionState.connected);
    });

    test('istemci kopunca listening, bağlı değilken haptic hata verir', () async {
      await connect();

      final dropped = server.states
          .firstWhere((state) => state == DeviceConnectionState.listening);

      await device.close();
      await dropped.timeout(const Duration(seconds: 2));

      await expectLater(
        WsHapticDriver(link).send(
          const HapticCommand(
            side: HapticSide.both,
            pattern: HapticPattern.continuous,
            intensity: 255,
            duration: Duration(milliseconds: 100),
          ),
        ),
        throwsStateError,
      );
    });

    test('yeni istemci eskisinin yerini alır, durum bağlı kalır', () async {
      await connect();

      // Kapatma çerçevesi ancak dinlenen bir akışta işlenir.
      final firstClosed = Completer<void>();
      device.listen((_) {}, onDone: firstClosed.complete);

      // Durum zaten connected olduğundan değişim olayı beklenmez.
      device = await WebSocket.connect(
        'ws://127.0.0.1:${server.boundPort}/ws',
      );

      await firstClosed.future.timeout(const Duration(seconds: 2));

      expect(link.connectionState, DeviceConnectionState.connected);

      final reading = link.readings.first;
      device.add(_tof(0, 0, 640, 8));

      expect((await reading.timeout(const Duration(seconds: 2))).distanceMm,
          640);
    });
  });
}
