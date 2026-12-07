import '../ports/device_ports.dart';
import 'camera_frame.dart';
import 'device_events.dart';
import 'distance_reading.dart';

/// ToF A is the right sensor and ToF B the left one on the bench wiring. UNVERIFIED mapping:
/// the screen says so next to the values.
const TofSide kTofASide = TofSide.right;
const TofSide kTofBSide = TofSide.left;

/// Read-only link facts (device source only).
class DevLinkInfo {
  final int? helloVersion;
  final int? helloMinCompatible;
  final String? firmware;
  final int reconnectAttempts;
  final int? lastCloseCode;
  final int frameDoneSent;
  final int unknownMessages;

  const DevLinkInfo({
    this.helloVersion,
    this.helloMinCompatible,
    this.firmware,
    this.reconnectAttempts = 0,
    this.lastCloseCode,
    this.frameDoneSent = 0,
    this.unknownMessages = 0,
  });
}

/// Everything the developer screen reads: one bundle of streams from the chosen source
/// (glasses, phone camera or the clearly marked MOCK feed).
class DevFeed {
  final String label;
  final bool isMock;
  final Stream<DistanceReading> readings;
  final Stream<CameraFrame> frames;
  final Stream<ButtonEvent> buttons;
  final Stream<SosEvent> sosEvents;
  final Stream<DeviceStatus> statuses;
  final Stream<DeviceConnectionState>? connectionStates;
  final DeviceConnectionState? Function() connection;

  /// One event per analysed frame (detections reported by the pipeline), for detection fps.
  final Stream<void> detections;
  final DevLinkInfo? Function() linkInfo;

  const DevFeed({
    required this.label,
    required this.isMock,
    this.readings = const Stream<DistanceReading>.empty(),
    this.frames = const Stream<CameraFrame>.empty(),
    this.buttons = const Stream<ButtonEvent>.empty(),
    this.sosEvents = const Stream<SosEvent>.empty(),
    this.statuses = const Stream<DeviceStatus>.empty(),
    this.connectionStates,
    this.connection = _noConnection,
    this.detections = const Stream<void>.empty(),
    this.linkInfo = _noLink,
  });

  static DeviceConnectionState? _noConnection() => null;
  static DevLinkInfo? _noLink() => null;
}
