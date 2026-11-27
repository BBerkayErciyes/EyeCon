import 'dart:convert';
import 'dart:typed_data';

import '../../domain/entities/device_events.dart';
import '../../domain/entities/distance_reading.dart';
import '../../domain/entities/haptic_command.dart';
import '../../domain/entities/operating_mode.dart';
import '../../domain/entities/thermal_level.dart';
import '../../domain/ports/device_ports.dart';

/// ESP32 <-> telefon ikili protokolü v2 (docs/device_protocol_v2.md).
/// Little-endian; her mesaj `[tür:1][yük]`.
const int protocolV2Version = 2;
const int protocolV2MinCompatible = 2;

/// Mesafe alanlarında "okuma yok".
const int noDistanceV2 = 0xFFFF;

/// STATUS pil alanında "bilinmiyor".
const int batteryUnknownV2 = 255;

// Gözlük -> telefon
const int _typeHello = 0x01;
const int _typeTof = 0x02;
const int _typeFrame = 0x03;
const int _typeStatus = 0x04;
const int _typeModeState = 0x05;
const int _typeButtonEvent = 0x06;
const int _typeSosEvent = 0x07;
const int _typeStreamState = 0x08;

// Telefon -> gözlük
const int _typeHelloAck = 0x80;
const int _typeHaptic = 0x81;
const int _typeCaptureRequest = 0x82;
const int _typeFrameDone = 0x83;
const int _typeModeSet = 0x84;
const int _typeStreamControl = 0x85;
const int _typeSosAck = 0x86;

/// FRAME `reason` alanı.
enum FrameReason { saverBurst, fullStream, onDemand }

sealed class V2Message {
  const V2Message();
}

class V2Hello extends V2Message {
  final int protocolVersion;
  final int minCompatible;
  final int capabilities;
  final String firmware;

  const V2Hello({
    required this.protocolVersion,
    required this.minCompatible,
    required this.capabilities,
    required this.firmware,
  });
}

class V2Tof extends V2Message {
  final TofSide side;
  final RangeStatus status;
  final int? distanceMm;
  final int deviceMs;

  const V2Tof({
    required this.side,
    required this.status,
    required this.distanceMm,
    required this.deviceMs,
  });
}

class V2Frame extends V2Message {
  final int sequence;
  final int deviceMs;
  final int? tofLeftMm;
  final int? tofRightMm;
  final int width;
  final int height;
  final FrameReason reason;
  final int flags;

  /// CAPTURE_REQUEST'in `requestId`'si; 0 = istek yok (akış/patlama karesi).
  final int requestId;
  final Uint8List jpegBytes;

  const V2Frame({
    required this.sequence,
    required this.deviceMs,
    required this.tofLeftMm,
    required this.tofRightMm,
    required this.width,
    required this.height,
    required this.reason,
    required this.flags,
    required this.requestId,
    required this.jpegBytes,
  });

  bool get firstOfBurst => flags & 0x01 != 0;
  bool get leftTriggered => flags & 0x02 != 0;
  bool get rightTriggered => flags & 0x04 != 0;
}

class V2Status extends V2Message {
  /// `null` = bilinmiyor.
  final int? batteryPercent;
  final int flags;
  final int rssi;

  /// `null` = bilinmiyor.
  final int? batteryMv;
  final int framesDropped;

  /// Die temperature in whole degrees Celsius from the STATUS temperature extension
  /// (PROPOSAL, docs/device_protocol_v2.md); `null` = not sent or unknown.
  final int? chipTempC;

  /// Firmware thermal level from the same extension; `null` = not sent or unknown.
  final ThermalLevel? thermalLevel;

  const V2Status({
    required this.batteryPercent,
    required this.flags,
    required this.rssi,
    required this.batteryMv,
    required this.framesDropped,
    this.chipTempC,
    this.thermalLevel,
  });

  bool get charging => flags & 0x01 != 0;
  bool get lowBattery => flags & 0x02 != 0;
  bool get critical => flags & 0x04 != 0;
  bool get cameraReady => flags & 0x08 != 0;
  bool get tofLeftOk => flags & 0x10 != 0;
  bool get tofRightOk => flags & 0x20 != 0;
}

class V2ModeState extends V2Message {
  final OperatingMode userMode;
  final ModeOverride overrideKind;
  final OperatingMode effective;
  final ModeCause cause;

  const V2ModeState({
    required this.userMode,
    required this.overrideKind,
    required this.effective,
    required this.cause,
  });
}

class V2ButtonEvent extends V2Message {
  final ButtonSide side;
  final ButtonGesture gesture;
  final int deviceMs;

  const V2ButtonEvent({
    required this.side,
    required this.gesture,
    required this.deviceMs,
  });
}

class V2SosEvent extends V2Message {
  final int attempt;
  final int deviceMs;

  const V2SosEvent({required this.attempt, required this.deviceMs});
}

class V2StreamState extends V2Message {
  final bool active;
  final int fpsMax;
  final int jpegQuality;

  const V2StreamState({
    required this.active,
    required this.fpsMax,
    required this.jpegQuality,
  });
}

/// Bilinmeyen tür: sürüm uyumluysa yok sayılır ve sayılır (hata değildir).
class V2Unknown extends V2Message {
  final int type;

  const V2Unknown(this.type);
}

class DeviceProtocolV2 {
  const DeviceProtocolV2._();

  static const int _tofLength = 9;
  static const int _frameHeaderLength = 21;
  static const int _statusLength = 8;
  static const int _statusTempOffset = 8;
  static const int _statusLevelOffset = 9;

  /// STATUS temperature byte meaning "unknown" (i8 -128).
  static const int _tempUnknown = -128;
  static const int _modeStateLength = 5;
  static const int _buttonLength = 7;
  static const int _sosLength = 6;
  static const int _streamStateLength = 4;

  /// Bilinen türün yükü kısaysa veya bir değer aralık dışıysa `FormatException`.
  /// Bilinmeyen tür `V2Unknown` döner. Uzun yükler kabul edilir (ileri uyumluluk).
  static V2Message decode(Uint8List data) {
    if (data.isEmpty) throw const FormatException('Boş mesaj.');

    final view = ByteData.sublistView(data);

    switch (data[0]) {
      case _typeHello:
        _require(data, 5, 'HELLO');
        return V2Hello(
          protocolVersion: data[1],
          minCompatible: data[2],
          capabilities: view.getUint16(3, Endian.little),
          firmware: utf8.decode(data.sublist(5), allowMalformed: true),
        );

      case _typeTof:
        _require(data, _tofLength, 'TOF');
        return V2Tof(
          side: _enumAt(TofSide.values, data[1], 'TOF taraf'),
          status: _enumAt(RangeStatus.values, data[2], 'TOF durum'),
          distanceMm: _distance(view.getUint16(3, Endian.little)),
          deviceMs: view.getUint32(5, Endian.little),
        );

      case _typeFrame:
        _require(data, _frameHeaderLength + 1, 'FRAME');
        return V2Frame(
          sequence: view.getUint32(1, Endian.little),
          deviceMs: view.getUint32(5, Endian.little),
          tofLeftMm: _distance(view.getUint16(9, Endian.little)),
          tofRightMm: _distance(view.getUint16(11, Endian.little)),
          width: view.getUint16(13, Endian.little),
          height: view.getUint16(15, Endian.little),
          reason: _enumAt(FrameReason.values, data[17], 'FRAME reason'),
          flags: data[18],
          requestId: view.getUint16(19, Endian.little),
          jpegBytes: Uint8List.sublistView(data, _frameHeaderLength),
        );

      case _typeStatus:
        _require(data, _statusLength, 'STATUS');
        final mv = view.getUint16(4, Endian.little);
        return V2Status(
          batteryPercent: data[1] == batteryUnknownV2 ? null : data[1],
          flags: data[2],
          rssi: view.getInt8(3),
          batteryMv: mv == 0 ? null : mv,
          framesDropped: view.getUint16(6, Endian.little),
          chipTempC: _tempOf(data, view),
          thermalLevel: data.length > _statusLevelOffset
              ? ThermalLevel.fromWire(data[_statusLevelOffset])
              : null,
        );

      case _typeModeState:
        _require(data, _modeStateLength, 'MODE_STATE');
        return V2ModeState(
          userMode: _enumAt(OperatingMode.values, data[1], 'MODE_STATE mod'),
          overrideKind: _enumAt(
            ModeOverride.values,
            data[2],
            'MODE_STATE override',
          ),
          effective: _enumAt(
            OperatingMode.values,
            data[3],
            'MODE_STATE etkin mod',
          ),
          cause: _enumAt(ModeCause.values, data[4], 'MODE_STATE neden'),
        );

      case _typeButtonEvent:
        _require(data, _buttonLength, 'BUTTON_EVENT');
        return V2ButtonEvent(
          side: _enumAt(ButtonSide.values, data[1], 'BUTTON_EVENT düğme'),
          gesture: _enumAt(
            ButtonGesture.values,
            data[2],
            'BUTTON_EVENT hareket',
          ),
          deviceMs: view.getUint32(3, Endian.little),
        );

      case _typeSosEvent:
        _require(data, _sosLength, 'SOS_EVENT');
        return V2SosEvent(
          attempt: data[1],
          deviceMs: view.getUint32(2, Endian.little),
        );

      case _typeStreamState:
        _require(data, _streamStateLength, 'STREAM_STATE');
        return V2StreamState(
          active: data[1] != 0,
          fpsMax: data[2],
          jpegQuality: data[3],
        );

      default:
        return V2Unknown(data[0]);
    }
  }

  // --- Telefon -> gözlük ---

  static Uint8List encodeHelloAck({
    required int protocolVersion,
    required int minCompatible,
    required bool accepted,
  }) {
    return Uint8List.fromList([
      _typeHelloAck,
      protocolVersion,
      minCompatible,
      accepted ? 0 : 1,
    ]);
  }

  static Uint8List encodeHaptic(HapticCommand command) {
    final bytes = ByteData(6)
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

  /// `requestId` 1..65535 olmalıdır (0 "istek yok" demektir).
  static Uint8List encodeCaptureRequest(
    CaptureResolution resolution,
    int requestId,
  ) {
    assert(requestId > 0 && requestId <= 0xFFFF);

    final bytes = ByteData(4)
      ..setUint8(0, _typeCaptureRequest)
      ..setUint8(1, resolution.index)
      ..setUint16(2, requestId, Endian.little);

    return bytes.buffer.asUint8List();
  }

  static Uint8List encodeFrameDone(int sequence) {
    final bytes = ByteData(5)
      ..setUint8(0, _typeFrameDone)
      ..setUint32(1, sequence, Endian.little);

    return bytes.buffer.asUint8List();
  }

  static Uint8List encodeModeSet(OperatingMode mode) =>
      Uint8List.fromList([_typeModeSet, mode.index]);

  static Uint8List encodeStreamControl({
    required bool paused,
    required int fpsMax,
    required int jpegQuality,
  }) {
    return Uint8List.fromList([
      _typeStreamControl,
      paused ? 1 : 0,
      fpsMax.clamp(1, 15),
      jpegQuality.clamp(0, 63),
    ]);
  }

  static Uint8List encodeSosAck(SosOutcome outcome) =>
      Uint8List.fromList([_typeSosAck, outcome.index]);

  static int? _distance(int raw) => raw == noDistanceV2 ? null : raw;

  static T _enumAt<T>(List<T> values, int index, String what) {
    if (index >= values.length) {
      throw FormatException('Geçersiz $what değeri: $index');
    }

    return values[index];
  }

  static int? _tempOf(Uint8List data, ByteData view) {
    if (data.length <= _statusTempOffset) return null;

    final value = view.getInt8(_statusTempOffset);

    return value == _tempUnknown ? null : value;
  }

  static void _require(Uint8List data, int length, String type) {
    if (data.length < length) {
      throw FormatException(
        '$type mesajı kısa: ${data.length} < $length bayt.',
      );
    }
  }
}
