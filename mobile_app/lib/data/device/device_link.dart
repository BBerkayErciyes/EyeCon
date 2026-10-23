import 'dart:async';
import 'dart:typed_data';

import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/distance_reading.dart';
import '../../domain/entities/haptic_command.dart';
import '../../domain/ports/device_ports.dart';
import 'device_protocol.dart';
import 'websocket_server.dart';

/// Tek WebSocket bağlantısını ToF / kare / haptic / durum akışlarına çoğullar.
class DeviceLink {
  final WebSocketServer _server;
  final DateTime Function() _clock;

  final StreamController<DistanceReading> _readings =
      StreamController<DistanceReading>.broadcast();
  final StreamController<CameraFrame> _frames =
      StreamController<CameraFrame>.broadcast();
  final StreamController<DeviceMessage> _deviceInfo =
      StreamController<DeviceMessage>.broadcast();
  final StreamController<FormatException> _protocolErrors =
      StreamController<FormatException>.broadcast();

  late final StreamSubscription<Uint8List> _subscription;

  DeviceLink(this._server, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now {
    _subscription = _server.messages.listen(_onMessage);
  }

  Stream<DistanceReading> get readings => _readings.stream;

  Stream<CameraFrame> get frames => _frames.stream;

  /// HELLO ve STATUS mesajları.
  Stream<DeviceMessage> get deviceInfo => _deviceInfo.stream;

  /// Çözülemeyen mesajlar; bağlantı açık kalır.
  Stream<FormatException> get protocolErrors => _protocolErrors.stream;

  DeviceConnectionState get connectionState => _server.state;

  Stream<DeviceConnectionState> get connectionStates => _server.states;

  Future<void> start() => _server.start();

  void _onMessage(Uint8List data) {
    final DeviceMessage message;

    try {
      message = DeviceProtocolCodec.decode(data);
    } on FormatException catch (error) {
      _protocolErrors.add(error);
      return;
    }

    switch (message) {
      case TofMessage():
        _readings.add(
          DistanceReading(
            side: message.side,
            status: message.status,
            distanceMm: message.distanceMm,
            timestamp: _clock(),
          ),
        );
      case FrameMessage():
        _frames.add(
          CameraFrame(
            sequence: message.sequence,
            receivedAt: _clock(),
            jpegBytes: message.jpegBytes,
            width: message.width,
            height: message.height,
            tofLeftMm: message.tofLeftMm,
            tofRightMm: message.tofRightMm,
          ),
        );
      case HelloMessage() || StatusMessage():
        _deviceInfo.add(message);
    }
  }

  bool sendHaptic(HapticCommand command) =>
      _server.send(DeviceProtocolCodec.encodeHaptic(command));

  bool sendCaptureRequest(CaptureResolution resolution) =>
      _server.send(DeviceProtocolCodec.encodeCaptureRequest(resolution));

  bool sendFrameDone(int sequence) =>
      _server.send(DeviceProtocolCodec.encodeFrameDone(sequence));

  Future<void> stop() async {
    await _subscription.cancel();
    await _server.stop();

    await Future.wait([
      _readings.close(),
      _frames.close(),
      _deviceInfo.close(),
      _protocolErrors.close(),
    ]);
  }
}
