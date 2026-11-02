import 'dart:async';
import 'dart:typed_data';

import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/device_events.dart';
import '../../domain/entities/distance_reading.dart';
import '../../domain/entities/operating_mode.dart';
import 'frame_image_source.dart';
import 'scenario.dart';

/// Senaryoyu ESP32 gibi oynatır: her tick'te iki ToF okuması yayınlar; en yakın
/// mesafe `triggerMm` altındaysa JPEG kare gönderir. Firmware kuralları taklit
/// edilir: aynı anda tek kare uçuşta (onay veya zaman aşımı beklenir) ve kareler
/// arası en az `frameInterval`.
///
/// `tick()` elle de çağrılabilir; testlerde zaman böylece deterministik ilerler.
class ScenarioEngine {
  final FrameImageSource _images;
  final DateTime Function() _clock;

  final Duration tickInterval;
  final Duration frameInterval;
  final Duration frameAckTimeout;
  final int triggerMm;

  /// Full modda kareler arası süre (onay beklenmez, eski kare atılır).
  final Duration fullFrameInterval;

  /// Etkin mod. Home: otomatik kare yok; Saver: ToF tetikli, onaylı; Full:
  /// sürekli akış, onaysız. Varsayılan Saver (modsuz eski davranış).
  final OperatingMode Function() _mode;

  final StreamController<DistanceReading> _readings =
      StreamController<DistanceReading>.broadcast();
  final StreamController<CameraFrame> _frames =
      StreamController<CameraFrame>.broadcast();
  final StreamController<ButtonEvent> _buttons =
      StreamController<ButtonEvent>.broadcast();
  final StreamController<SosEvent> _sos = StreamController<SosEvent>.broadcast();
  final StreamController<DeviceStatus> _statuses =
      StreamController<DeviceStatus>.broadcast();
  final StreamController<bool> _connection = StreamController<bool>.broadcast();

  List<ScenarioEvent> _events = const [];
  int _nextEvent = 0;

  Scenario? _scenario;
  Uint8List? _jpeg;
  Timer? _timer;
  Completer<void>? _finished;

  Duration _elapsed = Duration.zero;
  int? _lastLeft;
  int? _lastRight;

  int _sequence = 0;
  DateTime? _lastFrameAt;
  DateTime? _inFlightSince;
  int? _inFlightSequence;

  ScenarioEngine({
    required FrameImageSource images,
    this.tickInterval = const Duration(milliseconds: 50),
    this.frameInterval = const Duration(milliseconds: 600),
    this.frameAckTimeout = const Duration(seconds: 1),
    this.triggerMm = 2000,
    this.fullFrameInterval = const Duration(milliseconds: 100),
    OperatingMode Function()? modeProvider,
    DateTime Function()? clock,
  })  : _images = images,
        _mode = modeProvider ?? (() => OperatingMode.saver),
        _clock = clock ?? DateTime.now;

  Stream<DistanceReading> get readings => _readings.stream;

  Stream<CameraFrame> get frames => _frames.stream;

  Stream<ButtonEvent> get buttons => _buttons.stream;

  Stream<SosEvent> get sosEvents => _sos.stream;

  Stream<DeviceStatus> get statuses => _statuses.stream;

  /// `false`: gözlükle telefon arasındaki bağlantı koptu, `true`: döndü.
  Stream<bool> get connection => _connection.stream;

  bool get isRunning => _scenario != null;

  Scenario? get scenario => _scenario;

  Duration get elapsed => _elapsed;

  /// Senaryo bitince (veya durdurulunca) tamamlanır.
  Future<void> get finished => _finished?.future ?? Future<void>.value();

  Future<void> play(Scenario scenario, {bool autoTick = true}) async {
    stop();

    _jpeg = await _images.load(scenario.image);
    _scenario = scenario;
    _elapsed = Duration.zero;
    _lastLeft = null;
    _lastRight = null;
    _lastFrameAt = null;
    _inFlightSince = null;
    _inFlightSequence = null;
    _events = [...scenario.events]..sort((a, b) => a.at.compareTo(b.at));
    _nextEvent = 0;
    _finished = Completer<void>();

    if (autoTick) {
      _timer = Timer.periodic(tickInterval, (_) => tick());
    }
  }

  void tick() {
    final scenario = _scenario;

    if (scenario == null) return;

    final now = _clock();

    _fireDueEvents(now);

    final left = _sample(scenario, _elapsed, (k) => k.leftMm);
    final right = _sample(scenario, _elapsed, (k) => k.rightMm);

    _lastLeft = left;
    _lastRight = right;

    _emitReading(TofSide.left, left, now);
    _emitReading(TofSide.right, right, now);
    _maybeEmitFrame(left, right, now);

    _elapsed += tickInterval;

    if (_elapsed > scenario.duration) stop();
  }

  /// Telefonun `CAPTURE_REQUEST` isteğine karşılık anlık kare.
  void captureNow() {
    if (_scenario == null) return;

    _emitFrame(_lastLeft, _lastRight, _clock());
  }

  /// `FRAME_DONE`: uçuştaki kare işlendi, sonraki gönderilebilir.
  void acknowledge(int sequence) {
    if (sequence == _inFlightSequence) _inFlightSince = null;
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _scenario = null;

    final finished = _finished;

    if (finished != null && !finished.isCompleted) finished.complete();
  }

  Future<void> dispose() async {
    stop();

    await _readings.close();
    await _frames.close();
    await _buttons.close();
    await _sos.close();
    await _statuses.close();
    await _connection.close();
  }

  void _fireDueEvents(DateTime now) {
    while (_nextEvent < _events.length && _events[_nextEvent].at <= _elapsed) {
      final event = _events[_nextEvent++];

      switch (event) {
        case ButtonScenarioEvent():
          _buttons.add(ButtonEvent(gesture: event.gesture, at: now));
        case BatteryScenarioEvent():
          _statuses.add(
            DeviceStatus(
              batteryPercent: event.percent,
              rssiDbm: event.rssiDbm,
            ),
          );
        case SosScenarioEvent():
          _sos.add(SosEvent(at: now));
        case ConnectionScenarioEvent():
          _connection.add(event.connected);
      }
    }
  }

  void _emitReading(TofSide side, int? mm, DateTime now) {
    _readings.add(
      DistanceReading(
        side: side,
        status: mm == null ? RangeStatus.invalid : RangeStatus.valid,
        distanceMm: mm,
        timestamp: now,
      ),
    );
  }

  void _maybeEmitFrame(int? left, int? right, DateTime now) {
    switch (_mode()) {
      case OperatingMode.home:
        return;
      case OperatingMode.full:
        // Onay yok: gönderen eski kareyi bekletmez, kendi hızında akıtır.
        final last = _lastFrameAt;

        if (last == null || now.difference(last) >= fullFrameInterval) {
          _emitFrame(left, right, now);
        }
        return;
      case OperatingMode.saver:
        break;
    }

    final nearest = [left, right].whereType<int>().fold<int?>(
          null,
          (min, value) => min == null || value < min ? value : min,
        );

    if (nearest == null || nearest >= triggerMm) return;

    final inFlight = _inFlightSince;

    if (inFlight != null && now.difference(inFlight) < frameAckTimeout) return;

    final last = _lastFrameAt;

    if (last != null && now.difference(last) < frameInterval) return;

    _emitFrame(left, right, now);
  }

  void _emitFrame(int? left, int? right, DateTime now) {
    final jpeg = _jpeg;

    if (jpeg == null) return;

    final sequence = ++_sequence;

    _lastFrameAt = now;
    _inFlightSince = now;
    _inFlightSequence = sequence;

    _frames.add(
      CameraFrame(
        sequence: sequence,
        receivedAt: now,
        jpegBytes: jpeg,
        width: 640,
        height: 480,
        tofLeftMm: left,
        tofRightMm: right,
      ),
    );
  }

  int? _sample(
    Scenario scenario,
    Duration at,
    int? Function(ScenarioKeyframe) pick,
  ) {
    final frames = scenario.keyframes;
    ScenarioKeyframe? previous;
    ScenarioKeyframe? next;

    for (final frame in frames) {
      if (frame.at <= at) {
        previous = frame;
      } else {
        next = frame;
        break;
      }
    }

    if (previous == null) return pick(frames.first);
    if (next == null) return pick(previous);

    final from = pick(previous);
    final to = pick(next);

    // Ucu "okuma yok" olan aralıkta önceki değer korunur.
    if (from == null || to == null) return from;

    final span = (next.at - previous.at).inMicroseconds;
    final fraction = (at - previous.at).inMicroseconds / span;

    return (from + (to - from) * fraction).round();
  }
}
