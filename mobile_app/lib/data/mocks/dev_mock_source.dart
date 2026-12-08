import 'dart:async';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/dev_feed.dart';
import '../../domain/entities/device_events.dart';
import '../../domain/entities/distance_reading.dart';
import '../../domain/entities/thermal_level.dart';
import '../../domain/ports/device_ports.dart';

/// Simulated distance of one side at time [t] (seconds): a triangle wave between
/// [minMm] and [maxMm], so the whole 0.2 / 2.0 / 2.5 m duty range is visited. [phase] shifts
/// the second sensor. Deterministic (tests rely on it).
int mockTofMm(double t, {double phase = 0, int minMm = 150, int maxMm = 2800}) {
  const period = 14.0;
  final x = ((t + phase) % period) / period; // 0..1
  final tri = x < 0.5 ? x * 2 : (1 - x) * 2; // 0..1..0

  return (minMm + (maxMm - minMm) * tri).round();
}

/// The MOCK feed of the developer screen: simulated ToF, buttons, STATUS and frames, with no
/// glasses. Everything it emits is fake; the screen marks the source "MOCK". Frames are tiny
/// generated pictures held in memory only.
class DevMockSource {
  static const Duration tofEvery = Duration(milliseconds: 66);
  static const Duration frameEvery = Duration(milliseconds: 200);
  static const Duration buttonEvery = Duration(seconds: 5);
  static const Duration statusEvery = Duration(seconds: 1);

  final DateTime Function() _clock;
  final DateTime _start;

  final StreamController<DistanceReading> _readings =
      StreamController<DistanceReading>.broadcast();
  final StreamController<CameraFrame> _frames =
      StreamController<CameraFrame>.broadcast();
  final StreamController<ButtonEvent> _buttons =
      StreamController<ButtonEvent>.broadcast();
  final StreamController<SosEvent> _sos =
      StreamController<SosEvent>.broadcast();
  final StreamController<DeviceStatus> _statuses =
      StreamController<DeviceStatus>.broadcast();
  final List<Timer> _timers = [];

  int _sequence = 0;
  int _buttonIndex = 0;

  DevMockSource({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now,
      _start = (clock ?? DateTime.now)();

  double get _t => _clock().difference(_start).inMilliseconds / 1000.0;

  void start() {
    if (_timers.isNotEmpty) return;

    _timers.addAll([
      Timer.periodic(tofEvery, (_) => _emitTof()),
      Timer.periodic(frameEvery, (_) => _emitFrame()),
      Timer.periodic(buttonEvery, (_) => _emitButton()),
      Timer.periodic(statusEvery, (_) => _emitStatus()),
    ]);
    _emitStatus();
  }

  void _emitTof() {
    final now = _clock();

    for (final side in TofSide.values) {
      final phase = side == kTofASide ? 0.0 : 5.0;

      _readings.add(
        DistanceReading(
          side: side,
          status: RangeStatus.valid,
          distanceMm: mockTofMm(_t, phase: phase),
          timestamp: now,
        ),
      );
    }
  }

  void _emitFrame() {
    final now = _clock();
    final bytes = _picture(_sequence);

    _frames.add(
      CameraFrame(
        sequence: _sequence++,
        receivedAt: now,
        jpegBytes: bytes,
        width: 160,
        height: 120,
      ),
    );
  }

  /// A 160x120 gradient with a moving square: the cheapest picture that visibly changes.
  static Uint8List _picture(int n) {
    final image = img.Image(width: 160, height: 120);

    for (var y = 0; y < 120; y++) {
      for (var x = 0; x < 160; x++) {
        image.setPixelRgb(x, y, 30 + x ~/ 2, 40 + y ~/ 2, 90);
      }
    }

    final left = (n * 6) % 130;

    img.fillRect(
      image,
      x1: left,
      y1: 40,
      x2: left + 28,
      y2: 68,
      color: img.ColorRgb8(240, 200, 60),
    );

    return Uint8List.fromList(img.encodeJpg(image, quality: 60));
  }

  void _emitButton() {
    // Rotates single / double / triple on alternating sides. Fake events.
    final gesture = ButtonGesture.values[_buttonIndex % 3];
    final side = _buttonIndex.isEven ? ButtonSide.left : ButtonSide.right;

    _buttonIndex++;
    _buttons.add(ButtonEvent(gesture: gesture, side: side, at: _clock()));

    if (_buttonIndex % 12 == 0) {
      _sos.add(SosEvent(at: _clock()));
    }
  }

  void _emitStatus() {
    // Fake STATUS: 76 % battery as in the reference card, a slowly moving fake chip temperature.
    final wobble = (_t / 10).floor() % 4;

    _statuses.add(
      DeviceStatus(
        batteryPercent: 76,
        rssiDbm: -55,
        chipTempC: 44 + wobble,
        thermalLevel: ThermalLevel.normal,
      ),
    );
  }

  DevFeed asFeed() => DevFeed(
    label: 'MOCK',
    isMock: true,
    readings: _readings.stream,
    frames: _frames.stream,
    buttons: _buttons.stream,
    sosEvents: _sos.stream,
    statuses: _statuses.stream,
    connection: () => DeviceConnectionState.connected,
  );

  Future<void> dispose() async {
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
    await Future.wait([
      _readings.close(),
      _frames.close(),
      _buttons.close(),
      _sos.close(),
      _statuses.close(),
    ]);
  }
}
