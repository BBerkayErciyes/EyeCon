import 'dart:async';
import 'dart:typed_data';

import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/camera_frame.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/detection_result.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/ports/background_ports.dart';
import 'package:mobile_app/domain/ports/barcode_reader_port.dart';
import 'package:mobile_app/domain/ports/emergency_call_port.dart';
import 'package:mobile_app/domain/ports/mode_ports.dart';
import 'package:mobile_app/domain/entities/distance_reading.dart';
import 'package:mobile_app/domain/entities/haptic_command.dart';
import 'package:mobile_app/domain/ports/device_network_port.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/domain/ports/object_detector_port.dart';
import 'package:mobile_app/domain/ports/signal_source_port.dart';
import 'package:mobile_app/domain/ports/text_reader_port.dart';
import 'package:mobile_app/domain/ports/tts_port.dart';

class FakeFrameSource implements FrameSourcePort {
  final StreamController<CameraFrame> controller =
      StreamController<CameraFrame>.broadcast();
  final List<int> acknowledged = [];

  @override
  Stream<CameraFrame> get frames => controller.stream;

  @override
  Future<void> acknowledge(int sequence) async => acknowledged.add(sequence);

  /// `requestCapture` çağrılınca çalışır (ör. sahte bir kare yayınlamak için).
  void Function()? onRequestCapture;

  /// Doluysa `requestCapture` bu hatayı fırlatır (kamera çalışmıyor senaryosu).
  Object? requestCaptureError;

  /// `requestCapture`ın döndüreceği istek kimliği (null: kimlik kullanmayan kaynak).
  int? captureRequestId;

  /// Every accepted `requestCapture` resolution, in order.
  final List<CaptureResolution> requested = [];

  @override
  Future<int?> requestCapture(CaptureResolution resolution) async {
    final error = requestCaptureError;

    if (error != null) throw error;

    requested.add(resolution);
    onRequestCapture?.call();

    return captureRequestId;
  }
}

class FakeTextReader implements TextReaderPort {
  String result = '';

  /// All lines, also the unsure ones; null: the same as [result].
  String? allText;
  Object? failWith;
  int calls = 0;
  final List<Uint8List> seen = [];

  /// Doluysa `readText` bu tamamlanana kadar bekler.
  Completer<void>? gate;

  @override
  Future<OcrReading> readText(Uint8List jpegBytes) async {
    calls++;
    seen.add(jpegBytes);

    await gate?.future;

    final error = failWith;

    if (error != null) throw error;

    return OcrReading(result, allText: allText);
  }

  @override
  Future<void> dispose() async {}
}

class FakeDistanceSensor implements DistanceSensorPort {
  final StreamController<DistanceReading> controller =
      StreamController<DistanceReading>.broadcast();

  @override
  Stream<DistanceReading> get readings => controller.stream;
}

/// Her `detect` çağrısı, testin elle tamamlayacağı bir Completer bekler.
class FakeDetector implements ObjectDetectorPort {
  final List<Completer<DetectionResult?>> calls = [];
  final List<Uint8List> seenBytes = [];

  /// Doluysa `detect` bu tespitlerle hemen döner (uçtan uca testler için).
  List<Detection>? autoResult;

  @override
  String get name => 'fake';

  @override
  bool get isBusy => false;

  int initializeCount = 0;
  Object? failInitialize;

  @override
  Future<void> initialize() async {
    initializeCount++;

    final error = failInitialize;

    if (error != null) throw error;
  }

  @override
  Future<DetectionResult?> detect(Uint8List jpegBytes) {
    final auto = autoResult;

    if (auto != null) {
      return Future.value(
        DetectionResult(
          detections: auto,
          timings: const StageTimings(inference: Duration(milliseconds: 1)),
        ),
      );
    }

    final completer = Completer<DetectionResult?>();

    calls.add(completer);
    seenBytes.add(jpegBytes);

    return completer.future;
  }

  void completeWith(int call, [List<Detection> detections = const []]) {
    calls[call].complete(
      DetectionResult(
        detections: detections,
        timings: const StageTimings(inference: Duration(milliseconds: 150)),
      ),
    );
  }

  void failWith(int call, Object error) => calls[call].completeError(error);

  @override
  Future<void> dispose() async {}
}

CameraFrame frameAt(
  int sequence,
  DateTime receivedAt, {
  int? tofLeftMm,
  int? tofRightMm,
  int? requestId,
}) {
  return CameraFrame(
    sequence: sequence,
    receivedAt: receivedAt,
    jpegBytes: Uint8List.fromList([sequence]),
    width: 640,
    height: 480,
    tofLeftMm: tofLeftMm,
    tofRightMm: tofRightMm,
    requestId: requestId,
  );
}

Detection detectionAt(String className, double left, double right) {
  return Detection(
    className: className,
    confidence: 0.8,
    box: BoundingBox(left: left, top: 0.2, right: right, bottom: 0.9),
  );
}

/// `speak` testin `finishCurrent()` çağırmasını bekler; `stop()` mevcut
/// konuşmayı hemen bitirir.
class FakeTts implements TtsPort {
  final List<String> spoken = [];
  int stopCount = 0;
  TtsStatus status = TtsStatus.ready;

  Completer<void>? _current;

  /// `configure` çağrıları: (hız, ses).
  final List<(double, double)> configured = [];

  /// Default: no events. Tests push into [eventsController].
  final StreamController<TtsEvent> eventsController =
      StreamController<TtsEvent>.broadcast();

  @override
  Stream<TtsEvent> get events => eventsController.stream;

  @override
  Future<void> configure({
    required double rate,
    required double volume,
    String? voice,
  }) async {
    configured.add((rate, volume));
    configuredVoice = voice;
  }

  String? configuredVoice;
  List<String> availableVoices = const [];

  @override
  Future<List<String>> voices() async => availableVoices;

  @override
  Future<TtsStatus> checkStatus() async => status;

  @override
  Future<void> speak(String text) {
    spoken.add(text);

    final completer = Completer<void>();
    _current = completer;

    return completer.future;
  }

  @override
  Future<void> stop() async {
    stopCount++;
    finishCurrent();
  }

  void finishCurrent() {
    final current = _current;
    _current = null;

    if (current != null && !current.isCompleted) current.complete();
  }
}

class FakeHaptic implements HapticPort {
  final List<HapticCommand> sent = [];
  bool connected = true;

  @override
  Future<void> send(HapticCommand command) async {
    if (!connected) throw StateError('Cihaz bağlı değil.');

    sent.add(command);
  }
}

class FakeConnection implements DeviceConnectionPort {
  final StreamController<DeviceConnectionState> controller =
      StreamController<DeviceConnectionState>.broadcast();

  @override
  DeviceConnectionState state = DeviceConnectionState.connected;

  @override
  Stream<DeviceConnectionState> get states => controller.stream;

  void emit(DeviceConnectionState next) {
    state = next;
    controller.add(next);
  }
}

class FakeSignalSource implements SignalSourcePort {
  int startCount = 0;
  int stopCount = 0;
  Object? failOnStart;

  /// `start` çağrıldığında, hata fırlatmadan önce çalışır (sıra doğrulaması).
  void Function()? onStart;

  Completer<void> _finished = Completer<void>();

  @override
  String get label => 'fake';

  @override
  Future<void> get finished => _finished.future;

  /// Kaynağın kendiliğinden bittiğini (ör. senaryo sonu) simüle eder.
  void finish() {
    if (!_finished.isCompleted) _finished.complete();
  }

  @override
  Future<void> start() async {
    startCount++;
    _finished = Completer<void>();
    onStart?.call();

    final error = failOnStart;

    if (error != null) throw error;
  }

  @override
  Future<void> stop() async {
    stopCount++;
    finish();
  }
}

class FakeEmergencyCall implements EmergencyCallPort {
  final List<String> calls = [];
  SosOutcome result = SosOutcome.callPlaced;
  bool permissionGranted = true;
  int prepareCount = 0;

  /// Doluysa `call` bu tamamlanana kadar bekler.
  Completer<void>? gate;

  @override
  Future<bool> hasPermission() async => permissionGranted;

  @override
  Future<bool> prepare() async {
    prepareCount++;

    return permissionGranted;
  }

  @override
  Future<SosOutcome> call(String number) async {
    calls.add(number);

    await gate?.future;

    return result;
  }
}

class FakeDeviceEvents implements DeviceEventPort {
  final StreamController<ButtonEvent> buttonController =
      StreamController<ButtonEvent>.broadcast();
  final StreamController<SosEvent> sosController =
      StreamController<SosEvent>.broadcast();
  final List<SosOutcome> acks = [];

  @override
  Stream<ButtonEvent> get buttons => buttonController.stream;

  @override
  Stream<SosEvent> get sosEvents => sosController.stream;

  @override
  Future<void> ackSos(SosOutcome outcome) async => acks.add(outcome);

  void press(ButtonGesture gesture) =>
      buttonController.add(ButtonEvent(gesture: gesture, at: DateTime.now()));

  void sos([int attempt = 1]) =>
      sosController.add(SosEvent(at: DateTime.now(), attempt: attempt));
}

/// Sabit durumlu `ModePort`; çağrıları kaydeder.
class FakeModePort implements ModePort {
  final StreamController<ModeState> controller =
      StreamController<ModeState>.broadcast();
  final List<OperatingMode> setModes = [];
  int cycleCount = 0;
  int sosAckCount = 0;
  bool wake = false;
  OperatingMode? cycleResult = OperatingMode.saver;
  int startCount = 0;
  int stopCount = 0;

  @override
  void start() => startCount++;

  @override
  Future<void> stop() async => stopCount++;

  @override
  ModeState state = const ModeState(power: PowerState.active);

  @override
  Stream<ModeState> get states => controller.stream;

  void emit(ModeState next) {
    state = next;
    controller.add(next);
  }

  /// `setMode` cevabı (reddi simüle etmek için).
  bool setModeResult = true;

  @override
  Future<bool> setMode(OperatingMode mode) async {
    setModes.add(mode);

    return setModeResult;
  }

  @override
  Future<OperatingMode?> cycle() async {
    cycleCount++;

    return cycleResult;
  }

  @override
  Future<bool> wakeFromButton() async => wake;

  @override
  Future<void> sosAcknowledged() async => sosAckCount++;
}

/// Ön plan servisi + bildirim izni; çağrıları sırayla `log`a yazar.
class FakeBackground
    implements BackgroundServicePort, NotificationPermissionPort {
  final List<String> log;

  NotificationPermission notification = NotificationPermission.denied;
  bool grantOnRequest = true;
  bool startResult = true;
  int requestCount = 0;

  FakeBackground([List<String>? log]) : log = log ?? [];

  @override
  Future<bool> start() async {
    log.add('service:start');

    return startResult;
  }

  @override
  Future<void> stop() async => log.add('service:stop');

  @override
  Future<NotificationPermission> status() async => notification;

  @override
  Future<bool> request() async {
    requestCount++;
    log.add('notification:request');

    if (grantOnRequest) notification = NotificationPermission.granted;

    return grantOnRequest;
  }
}

/// Ağ katılımı: çağrıları kaydeder; başarısızlık ve ağ olayları elle tetiklenir.
class FakeDeviceNetwork implements DeviceNetworkPort {
  final StreamController<NetworkState> controller =
      StreamController<NetworkState>.broadcast();
  final List<({String ssid, String passphrase})> joins = [];
  int leaveCount = 0;

  /// Doluysa `join` bu hatayı fırlatır.
  NetworkJoinException? failWith;

  /// Doluysa `join` bu tamamlanana kadar bekler.
  Completer<void>? gate;

  @override
  NetworkState state = NetworkState.idle;

  @override
  Stream<NetworkState> get states => controller.stream;

  void emit(NetworkState next) {
    state = next;
    controller.add(next);
  }

  @override
  Future<void> join({required String ssid, required String passphrase}) async {
    joins.add((ssid: ssid, passphrase: passphrase));
    emit(NetworkState.joining);

    await gate?.future;

    final error = failWith;

    if (error != null) {
      emit(NetworkState.failed);
      throw error;
    }

    emit(NetworkState.joined);
  }

  @override
  Future<void> leave() async {
    leaveCount++;
    emit(NetworkState.idle);
  }
}

class FakeBarcodeReader implements BarcodeReaderPort {
  List<BarcodeResult> result = const [];
  Object? failWith;
  int calls = 0;
  final List<Uint8List> seen = [];

  @override
  Future<List<BarcodeResult>> read(Uint8List jpegBytes) async {
    calls++;
    seen.add(jpegBytes);

    final error = failWith;

    if (error != null) throw error;

    return result;
  }

  @override
  Future<void> dispose() async {}
}

class FakeCameraPermission implements CameraPermissionPort {
  bool granted = true;
  int requests = 0;

  @override
  Future<bool> request() async {
    requests++;

    return granted;
  }
}

class FakeBatteryOptimization implements BatteryOptimizationPort {
  BatteryOptimization current = BatteryOptimization.restricted;

  /// `requestExemption` sonrası durum (kullanıcı "İzin ver" dediyse exempt).
  BatteryOptimization afterRequest = BatteryOptimization.exempt;
  int requests = 0;

  @override
  Future<BatteryOptimization> optimizationStatus() async => current;

  @override
  Future<bool> requestExemption() async {
    requests++;
    current = afterRequest;

    return true;
  }
}

class FakePermissionSettings implements PermissionSettingsPort {
  final Set<AppPermission> permanent = {};
  int openCount = 0;

  @override
  Future<bool> isPermanentlyDenied(
    AppPermission permission, {
    bool assumeAsked = false,
  }) async => permanent.contains(permission);

  @override
  Future<bool> openAppSettings() async {
    openCount++;

    return true;
  }
}
