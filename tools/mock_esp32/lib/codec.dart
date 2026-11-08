import 'dart:convert';
import 'dart:typed_data';

/// Glasses-side protocol v2 codec (docs/device_protocol_v2.md), written
/// independently from the app's `DeviceProtocolV2`. Little-endian, `[type:1][payload]`.
///
/// Every spec message is modelled; unknown types decode to [RawMessage].

const int protoVersion = 2;
const int protoMinCompatible = 2;

/// Message type bytes.
class MsgType {
  // glasses -> phone
  static const int hello = 0x01;
  static const int tof = 0x02;
  static const int frame = 0x03;
  static const int status = 0x04;
  static const int modeState = 0x05;
  static const int buttonEvent = 0x06;
  static const int sosEvent = 0x07;
  static const int streamState = 0x08;
  // phone -> glasses
  static const int helloAck = 0x80;
  static const int haptic = 0x81;
  static const int captureRequest = 0x82;
  static const int frameDone = 0x83;
  static const int modeSet = 0x84;
  static const int streamControl = 0x85;
  static const int sosAck = 0x86;

  static const Map<int, String> names = {
    hello: 'HELLO',
    tof: 'TOF',
    frame: 'FRAME',
    status: 'STATUS',
    modeState: 'MODE_STATE',
    buttonEvent: 'BUTTON_EVENT',
    sosEvent: 'SOS_EVENT',
    streamState: 'STREAM_STATE',
    helloAck: 'HELLO_ACK',
    haptic: 'HAPTIC',
    captureRequest: 'CAPTURE_REQUEST',
    frameDone: 'FRAME_DONE',
    modeSet: 'MODE_SET',
    streamControl: 'STREAM_CONTROL',
    sosAck: 'SOS_ACK',
  };

  static String nameOf(int type) =>
      names[type] ?? 'UNKNOWN(0x${type.toRadixString(16).padLeft(2, '0')})';
}

/// A known type whose payload is too short (spec: protocol error, connection stays open).
class ProtocolFormatException implements Exception {
  final String message;
  const ProtocolFormatException(this.message);
  @override
  String toString() => 'ProtocolFormatException: $message';
}

sealed class Message {
  const Message();
  int get type;
}

class Hello extends Message {
  final int protocolVersion;
  final int minCompatible;
  final int caps;
  final String firmware;

  const Hello({
    this.protocolVersion = protoVersion,
    this.minCompatible = protoMinCompatible,
    this.caps = 0x001f,
    this.firmware = 'mock',
  });

  @override
  int get type => MsgType.hello;
}

class HelloAck extends Message {
  final int protocolVersion;
  final int minCompatible;

  /// 0 accepted, 1 rejected.
  final int status;

  const HelloAck({
    this.protocolVersion = protoVersion,
    this.minCompatible = protoMinCompatible,
    this.status = 0,
  });

  @override
  int get type => MsgType.helloAck;
}

class Tof extends Message {
  /// 0 left, 1 right (enum unchanged from v1).
  final int side;

  /// 0 valid, 1 out of range, 2 invalid (enum unchanged from v1).
  final int status;

  /// 0xFFFF = no reading.
  final int mm;
  final int deviceMs;

  const Tof({
    required this.side,
    this.status = 0,
    required this.mm,
    required this.deviceMs,
  });

  @override
  int get type => MsgType.tof;
}

class Status extends Message {
  /// 255 = unknown.
  final int batteryPct;
  final int flags;
  final int rssiDbm;

  /// 0 = unknown.
  final int batteryMv;
  final int framesDropped;

  const Status({
    this.batteryPct = 80,
    this.flags = 0x38,
    this.rssiDbm = -50,
    this.batteryMv = 3900,
    this.framesDropped = 0,
  });

  @override
  int get type => MsgType.status;
}

class ModeState extends Message {
  final int userMode;
  final int overrideKind;
  final int effectiveMode;
  final int cause;

  const ModeState({
    required this.userMode,
    required this.overrideKind,
    required this.effectiveMode,
    required this.cause,
  });

  @override
  int get type => MsgType.modeState;
}

class Frame extends Message {
  final int seq;
  final int deviceMs;

  /// 0xFFFF = no reading.
  final int tofLeftMm;
  final int tofRightMm;
  final int width;
  final int height;

  /// 0 saver burst, 1 full stream, 2 on-demand capture.
  final int reason;
  final int flags;

  /// Echo of CAPTURE_REQUEST, 0 otherwise.
  final int requestId;
  final Uint8List jpeg;

  const Frame({
    required this.seq,
    required this.deviceMs,
    this.tofLeftMm = 0xFFFF,
    this.tofRightMm = 0xFFFF,
    required this.width,
    required this.height,
    required this.reason,
    this.flags = 0,
    this.requestId = 0,
    required this.jpeg,
  });

  @override
  int get type => MsgType.frame;
}

class ButtonEvent extends Message {
  /// 0 left, 1 right.
  final int button;

  /// 0 single, 1 double, 2 triple.
  final int gesture;
  final int deviceMs;

  const ButtonEvent(
      {required this.button, required this.gesture, required this.deviceMs});

  @override
  int get type => MsgType.buttonEvent;
}

class SosEvent extends Message {
  /// 1-based.
  final int attempt;
  final int deviceMs;

  const SosEvent({required this.attempt, required this.deviceMs});

  @override
  int get type => MsgType.sosEvent;
}

class StreamState extends Message {
  final int active;
  final int fpsMax;
  final int jpegQuality;

  const StreamState(
      {required this.active, required this.fpsMax, required this.jpegQuality});

  @override
  int get type => MsgType.streamState;
}

class Haptic extends Message {
  final int side;
  final int pattern;
  final int intensity;
  final int durationMs;

  const Haptic({
    required this.side,
    required this.pattern,
    required this.intensity,
    required this.durationMs,
  });

  @override
  int get type => MsgType.haptic;
}

class CaptureRequest extends Message {
  /// 0 QVGA, 1 VGA, 2 SVGA.
  final int resolution;
  final int requestId;

  const CaptureRequest({required this.resolution, required this.requestId});

  @override
  int get type => MsgType.captureRequest;
}

class FrameDone extends Message {
  final int seq;

  const FrameDone(this.seq);

  @override
  int get type => MsgType.frameDone;
}

class ModeSet extends Message {
  final int userMode;

  const ModeSet(this.userMode);

  @override
  int get type => MsgType.modeSet;
}

class StreamControl extends Message {
  final int paused;
  final int fpsMax;
  final int jpegQuality;

  const StreamControl(
      {required this.paused, required this.fpsMax, required this.jpegQuality});

  @override
  int get type => MsgType.streamControl;
}

class SosAck extends Message {
  /// 0 call placed, 1 awaiting user confirmation, 2 failed.
  final int outcome;

  const SosAck(this.outcome);

  @override
  int get type => MsgType.sosAck;
}

/// Any message type not modelled above (TOF, unknown); payload kept verbatim.
class RawMessage extends Message {
  @override
  final int type;
  final Uint8List payload;

  const RawMessage(this.type, this.payload);
}

Uint8List _bytes(int type, int payloadLength, void Function(ByteData d) fill) {
  final data = ByteData(1 + payloadLength)..setUint8(0, type);
  fill(data);
  return data.buffer.asUint8List();
}

Uint8List encode(Message m) {
  switch (m) {
    case Hello():
      final fw = utf8.encode(m.firmware);
      final out = _bytes(MsgType.hello, 4 + fw.length, (d) {
        d
          ..setUint8(1, m.protocolVersion)
          ..setUint8(2, m.minCompatible)
          ..setUint16(3, m.caps, Endian.little);
      });
      out.setRange(5, 5 + fw.length, fw);
      return out;
    case HelloAck():
      return _bytes(MsgType.helloAck, 3, (d) {
        d
          ..setUint8(1, m.protocolVersion)
          ..setUint8(2, m.minCompatible)
          ..setUint8(3, m.status);
      });
    case Tof():
      return _bytes(MsgType.tof, 8, (d) {
        d
          ..setUint8(1, m.side)
          ..setUint8(2, m.status)
          ..setUint16(3, m.mm, Endian.little)
          ..setUint32(5, m.deviceMs, Endian.little);
      });
    case Status():
      return _bytes(MsgType.status, 7, (d) {
        d
          ..setUint8(1, m.batteryPct)
          ..setUint8(2, m.flags)
          ..setInt8(3, m.rssiDbm)
          ..setUint16(4, m.batteryMv, Endian.little)
          ..setUint16(6, m.framesDropped, Endian.little);
      });
    case ModeState():
      return _bytes(MsgType.modeState, 4, (d) {
        d
          ..setUint8(1, m.userMode)
          ..setUint8(2, m.overrideKind)
          ..setUint8(3, m.effectiveMode)
          ..setUint8(4, m.cause);
      });
    case Frame():
      final out = _bytes(MsgType.frame, 20 + m.jpeg.length, (d) {
        d
          ..setUint32(1, m.seq, Endian.little)
          ..setUint32(5, m.deviceMs, Endian.little)
          ..setUint16(9, m.tofLeftMm, Endian.little)
          ..setUint16(11, m.tofRightMm, Endian.little)
          ..setUint16(13, m.width, Endian.little)
          ..setUint16(15, m.height, Endian.little)
          ..setUint8(17, m.reason)
          ..setUint8(18, m.flags)
          ..setUint16(19, m.requestId, Endian.little);
      });
      out.setRange(21, 21 + m.jpeg.length, m.jpeg);
      return out;
    case ButtonEvent():
      return _bytes(MsgType.buttonEvent, 6, (d) {
        d
          ..setUint8(1, m.button)
          ..setUint8(2, m.gesture)
          ..setUint32(3, m.deviceMs, Endian.little);
      });
    case SosEvent():
      return _bytes(MsgType.sosEvent, 5, (d) {
        d
          ..setUint8(1, m.attempt)
          ..setUint32(2, m.deviceMs, Endian.little);
      });
    case StreamState():
      return _bytes(MsgType.streamState, 3, (d) {
        d
          ..setUint8(1, m.active)
          ..setUint8(2, m.fpsMax)
          ..setUint8(3, m.jpegQuality);
      });
    case Haptic():
      return _bytes(MsgType.haptic, 5, (d) {
        d
          ..setUint8(1, m.side)
          ..setUint8(2, m.pattern)
          ..setUint8(3, m.intensity)
          ..setUint16(4, m.durationMs, Endian.little);
      });
    case CaptureRequest():
      return _bytes(MsgType.captureRequest, 3, (d) {
        d
          ..setUint8(1, m.resolution)
          ..setUint16(2, m.requestId, Endian.little);
      });
    case FrameDone():
      return _bytes(
          MsgType.frameDone, 4, (d) => d.setUint32(1, m.seq, Endian.little));
    case ModeSet():
      return _bytes(MsgType.modeSet, 1, (d) => d.setUint8(1, m.userMode));
    case StreamControl():
      return _bytes(MsgType.streamControl, 3, (d) {
        d
          ..setUint8(1, m.paused)
          ..setUint8(2, m.fpsMax)
          ..setUint8(3, m.jpegQuality);
      });
    case SosAck():
      return _bytes(MsgType.sosAck, 1, (d) => d.setUint8(1, m.outcome));
    case RawMessage():
      return Uint8List.fromList([m.type, ...m.payload]);
  }
}

/// Decodes any message in either direction (the type byte decides).
/// Longer-than-expected payloads are accepted (additive changes, spec §3);
/// a known modelled type that is too short throws [ProtocolFormatException].
Message decode(Uint8List bytes) {
  if (bytes.isEmpty) throw const ProtocolFormatException('empty message');

  final type = bytes[0];
  final d = ByteData.sublistView(bytes);

  void need(int total) {
    if (bytes.length < total) {
      throw ProtocolFormatException(
          '${MsgType.nameOf(type)} needs $total bytes, got ${bytes.length}');
    }
  }

  switch (type) {
    case MsgType.hello:
      need(5);
      return Hello(
        protocolVersion: d.getUint8(1),
        minCompatible: d.getUint8(2),
        caps: d.getUint16(3, Endian.little),
        // Spec says "utf8 firmware"; malformed UTF-8 is replaced, not an error.
        firmware: utf8.decode(bytes.sublist(5), allowMalformed: true),
      );
    case MsgType.helloAck:
      need(4);
      return HelloAck(
        protocolVersion: d.getUint8(1),
        minCompatible: d.getUint8(2),
        status: d.getUint8(3),
      );
    case MsgType.tof:
      need(9);
      return Tof(
        side: d.getUint8(1),
        status: d.getUint8(2),
        mm: d.getUint16(3, Endian.little),
        deviceMs: d.getUint32(5, Endian.little),
      );
    case MsgType.status:
      need(8);
      return Status(
        batteryPct: d.getUint8(1),
        flags: d.getUint8(2),
        rssiDbm: d.getInt8(3),
        batteryMv: d.getUint16(4, Endian.little),
        framesDropped: d.getUint16(6, Endian.little),
      );
    case MsgType.modeState:
      need(5);
      return ModeState(
        userMode: d.getUint8(1),
        overrideKind: d.getUint8(2),
        effectiveMode: d.getUint8(3),
        cause: d.getUint8(4),
      );
    case MsgType.frame:
      need(21);
      return Frame(
        seq: d.getUint32(1, Endian.little),
        deviceMs: d.getUint32(5, Endian.little),
        tofLeftMm: d.getUint16(9, Endian.little),
        tofRightMm: d.getUint16(11, Endian.little),
        width: d.getUint16(13, Endian.little),
        height: d.getUint16(15, Endian.little),
        reason: d.getUint8(17),
        flags: d.getUint8(18),
        requestId: d.getUint16(19, Endian.little),
        jpeg: Uint8List.fromList(bytes.sublist(21)),
      );
    case MsgType.buttonEvent:
      need(7);
      return ButtonEvent(
        button: d.getUint8(1),
        gesture: d.getUint8(2),
        deviceMs: d.getUint32(3, Endian.little),
      );
    case MsgType.sosEvent:
      need(6);
      return SosEvent(
          attempt: d.getUint8(1), deviceMs: d.getUint32(2, Endian.little));
    case MsgType.streamState:
      need(4);
      return StreamState(
          active: d.getUint8(1), fpsMax: d.getUint8(2), jpegQuality: d.getUint8(3));
    case MsgType.haptic:
      need(6);
      return Haptic(
        side: d.getUint8(1),
        pattern: d.getUint8(2),
        intensity: d.getUint8(3),
        durationMs: d.getUint16(4, Endian.little),
      );
    case MsgType.captureRequest:
      need(4);
      return CaptureRequest(
          resolution: d.getUint8(1), requestId: d.getUint16(2, Endian.little));
    case MsgType.frameDone:
      need(5);
      return FrameDone(d.getUint32(1, Endian.little));
    case MsgType.modeSet:
      need(2);
      return ModeSet(d.getUint8(1));
    case MsgType.streamControl:
      need(4);
      return StreamControl(
          paused: d.getUint8(1), fpsMax: d.getUint8(2), jpegQuality: d.getUint8(3));
    case MsgType.sosAck:
      need(2);
      return SosAck(d.getUint8(1));
    default:
      return RawMessage(type, Uint8List.fromList(bytes.sublist(1)));
  }
}

/// Spec §3: compatible iff `peer.proto >= self.min` and `self.proto >= peer.min`.
bool isCompatible({
  required int peerVersion,
  required int peerMinCompatible,
  int version = protoVersion,
  int minCompatible = protoMinCompatible,
}) =>
    peerVersion >= minCompatible && version >= peerMinCompatible;

/// requestId for logging only: CAPTURE_REQUEST (u16 at offset 2) and FRAME (u16 at
/// offset 19). Null for every other message or when the bytes are too short.
int? requestIdOf(Uint8List bytes) {
  if (bytes.isEmpty) return null;
  final d = ByteData.sublistView(bytes);
  if (bytes[0] == MsgType.captureRequest && bytes.length >= 4) {
    return d.getUint16(2, Endian.little);
  }
  if (bytes[0] == MsgType.frame && bytes.length >= 21) {
    return d.getUint16(19, Endian.little);
  }
  return null;
}

String hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

Uint8List fromHex(String s) => Uint8List.fromList([
      for (var i = 0; i < s.length; i += 2)
        int.parse(s.substring(i, i + 2), radix: 16),
    ]);
