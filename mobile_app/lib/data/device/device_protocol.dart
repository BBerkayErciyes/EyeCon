import 'dart:convert';
import 'dart:typed_data';

import '../../domain/entities/distance_reading.dart';
import '../../domain/entities/haptic_command.dart';
import '../../domain/ports/device_ports.dart';

/// ESP32 ↔ telefon ikili protokolü (docs/device_protocol.md). Little-endian.
/// Her mesaj: 1 bayt tür + yük.
const int protocolVersion = 1;

const int _typeHello = 0x01;
const int _typeTof = 0x02;
const int _typeFrame = 0x03;
const int _typeStatus = 0x04;

const int _typeHaptic = 0x81;
const int _typeCaptureRequest = 0x82;
const int _typeFrameDone = 0x83;

/// Mesafe alanlarında "okuma yok" değeri.
const int noDistance = 0xFFFF;

sealed class DeviceMessage {
  const DeviceMessage();
}

class HelloMessage extends DeviceMessage {
  final int protocolVersion;
  final String firmware;

  const HelloMessage(this.protocolVersion, this.firmware);
}

class TofMessage extends DeviceMessage {
  final TofSide side;
  final RangeStatus status;
  final int? distanceMm;
  final int deviceMs;

  const TofMessage({
    required this.side,
    required this.status,
    required this.distanceMm,
    required this.deviceMs,
  });
}

class FrameMessage extends DeviceMessage {
  final int sequence;
  final int deviceMs;
  final int? tofLeftMm;
  final int? tofRightMm;
  final int width;
  final int height;
  final Uint8List jpegBytes;

  const FrameMessage({
    required this.sequence,
    required this.deviceMs,
    required this.tofLeftMm,
    required this.tofRightMm,
    required this.width,
    required this.height,
    required this.jpegBytes,
  });
}

class StatusMessage extends DeviceMessage {
  final int batteryPercent;
  final int rssi;

  const StatusMessage(this.batteryPercent, this.rssi);
}

class DeviceProtocolCodec {
  const DeviceProtocolCodec._();

  static const int _tofLength = 1 + 1 + 1 + 2 + 4;
  static const int _frameHeaderLength = 1 + 4 + 4 + 2 + 2 + 2 + 2;

  /// Bozuk veya bilinmeyen mesajda `FormatException` fırlatır.
  static DeviceMessage decode(Uint8List data) {
    if (data.isEmpty) throw const FormatException('Boş mesaj.');

    final view = ByteData.sublistView(data);

    switch (data[0]) {
      case _typeHello:
        _require(data, 2, 'HELLO');
        return HelloMessage(
          data[1],
          utf8.decode(data.sublist(2), allowMalformed: true),
        );

      case _typeTof:
        _require(data, _tofLength, 'TOF');
        return TofMessage(
          side: _enumAt(TofSide.values, data[1], 'TOF taraf'),
          status: _enumAt(RangeStatus.values, data[2], 'TOF durum'),
          distanceMm: _distance(view.getUint16(3, Endian.little)),
          deviceMs: view.getUint32(5, Endian.little),
        );

      case _typeFrame:
        _require(data, _frameHeaderLength + 1, 'FRAME');
        return FrameMessage(
          sequence: view.getUint32(1, Endian.little),
          deviceMs: view.getUint32(5, Endian.little),
          tofLeftMm: _distance(view.getUint16(9, Endian.little)),
          tofRightMm: _distance(view.getUint16(11, Endian.little)),
          width: view.getUint16(13, Endian.little),
          height: view.getUint16(15, Endian.little),
          jpegBytes: Uint8List.sublistView(data, _frameHeaderLength),
        );

      case _typeStatus:
        _require(data, 3, 'STATUS');
        return StatusMessage(data[1], view.getInt8(2));

      default:
        throw FormatException('Bilinmeyen mesaj türü: 0x${data[0].toRadixString(16)}');
    }
  }

  static Uint8List encodeHaptic(HapticCommand command) {
    final bytes = ByteData(1 + 1 + 1 + 1 + 2)
      ..setUint8(0, _typeHaptic)
      ..setUint8(1, command.side.index)
      ..setUint8(2, command.pattern.index)
      ..setUint8(3, command.intensity.clamp(0, 255))
      ..setUint16(
        4,
        command.duration.inMilliseconds.clamp(0, 0xFFFF),
        Endian.little,
      );

    return bytes.buffer.asUint8List();
  }

  static Uint8List encodeCaptureRequest(CaptureResolution resolution) {
    return Uint8List.fromList([_typeCaptureRequest, resolution.index]);
  }

  static Uint8List encodeFrameDone(int sequence) {
    final bytes = ByteData(5)
      ..setUint8(0, _typeFrameDone)
      ..setUint32(1, sequence, Endian.little);

    return bytes.buffer.asUint8List();
  }

  static int? _distance(int raw) => raw == noDistance ? null : raw;

  static T _enumAt<T>(List<T> values, int index, String what) {
    if (index >= values.length) {
      throw FormatException('Geçersiz $what değeri: $index');
    }

    return values[index];
  }

  static void _require(Uint8List data, int length, String type) {
    if (data.length < length) {
      throw FormatException('$type mesajı kısa: ${data.length} < $length bayt.');
    }
  }
}
