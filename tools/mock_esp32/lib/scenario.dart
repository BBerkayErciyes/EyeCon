import 'dart:convert';
import 'dart:io';

import 'codec.dart';

class ScenarioException implements Exception {
  final String message;
  const ScenarioException(this.message);
  @override
  String toString() => message;
}

/// One scripted console command, run `atMs` after the handshake completes.
class ScriptStep {
  final int atMs;
  final String command;

  const ScriptStep(this.atMs, this.command);
}

/// Data-driven behaviour (`scenarios/NAME.json`).
class Scenario {
  final String name;
  final String description;

  /// Delay between the socket opening and HELLO. The app waits 3 s for HELLO
  /// (`handshakeTimeout`), so >3000 exercises its timeout.
  final int helloDelayMs;
  final int helloProtocolVersion;
  final int helloMinCompatible;
  final int caps;
  final String firmware;

  /// Glasses close the socket if HELLO_ACK does not arrive in this time (spec §3: 3 s).
  final int ackTimeoutMs;

  /// STATUS cadence after the handshake (spec: every 5 s). 0 disables.
  final int statusIntervalMs;

  /// User mode on the first connection (cause=boot): 0 Home, 1 Saver, 2 Full.
  /// Saver is a placeholder pending the firmware owner's answer.
  final int initialMode;

  /// Default STREAM_STATE fpsMax / jpegQuality before any STREAM_CONTROL.
  final int streamFpsMax;
  final int streamQuality;

  /// SOS_EVENT retransmit interval and attempt budget (spec: 1 s, max 10).
  final int sosIntervalMs;
  final int sosMaxAttempts;

  /// The mock never accepts SOS_ACK (keeps retransmitting until the budget is spent).
  final bool ignoreSosAck;

  /// TOF cadence: one TOF per side every this many ms while a client is connected.
  /// The v2 spec gives no rate; 50 ms is the firmware's ToF period (`kTofPeriodMs`). 0 disables.
  final int tofIntervalMs;

  /// Distance (mm) both sides report until the `tof` console command changes it.
  /// Default 0xFFFF = no obstacle (out of range, status 1): a constant 1500 mm made the app repeat
  /// its obstacle announcement forever.
  final int initialTofMm;

  /// drop_reconnect: close the socket this long after each completed handshake (null = never),
  /// refuse connections for [downMs], and repeat for the first [dropCount] handshakes.
  final int? dropAfterMs;
  final int downMs;
  final int dropCount;

  /// Close code of the drop. 1011 = server error. A TCP reset cannot be produced through
  /// dart:io's WebSocket, so this is the closest "abrupt" close.
  final int dropCloseCode;

  /// silent: complete the handshake, then send nothing at all.
  final bool silent;

  /// silent: also stop reading from the socket, so no transport pongs are sent either.
  final bool stopPongs;

  /// capture_no_reply: CAPTURE_REQUEST is read but never answered.
  final bool ignoreCapture;

  /// critical_drop: when the battery enters Critical, close the socket this long after the
  /// STATUS/MODE_STATE notification and keep the AP off until a button press (`wake`).
  /// Spec: "SoftAP off at once" (so 0). Null = the Critical SOS window is modelled without a drop.
  final int? criticalDropDelayMs;

  /// Console commands replayed after the handshake (same syntax as stdin).
  final List<ScriptStep> script;

  const Scenario({
    required this.name,
    this.description = '',
    this.helloDelayMs = 0,
    this.helloProtocolVersion = protoVersion,
    this.helloMinCompatible = protoMinCompatible,
    this.caps = 0x001f,
    this.firmware = 'mock-0.1',
    this.ackTimeoutMs = 3000,
    this.statusIntervalMs = 5000,
    this.initialMode = 1,
    this.streamFpsMax = 10,
    this.streamQuality = 12,
    this.sosIntervalMs = 1000,
    this.sosMaxAttempts = 10,
    this.ignoreSosAck = false,
    this.tofIntervalMs = 50,
    this.initialTofMm = 0xFFFF,
    this.dropAfterMs,
    this.downMs = 0,
    this.dropCount = 1,
    this.dropCloseCode = 1011,
    this.silent = false,
    this.stopPongs = false,
    this.ignoreCapture = false,
    this.criticalDropDelayMs,
    this.script = const [],
  });

  factory Scenario.fromJson(Map<String, dynamic> json) {
    int intOf(String key, int fallback, {int max = 0x7fffffff}) {
      final v = json[key];
      if (v == null) return fallback;
      if (v is! int || v < 0 || v > max) {
        throw ScenarioException(
            'scenario field "$key" must be an integer in 0..$max, got $v');
      }
      return v;
    }

    final name = json['name'];
    if (name is! String || name.isEmpty) {
      throw const ScenarioException('scenario needs a "name" string');
    }

    final rawScript = json['script'];
    final steps = <ScriptStep>[];
    if (rawScript != null) {
      if (rawScript is! List) {
        throw const ScenarioException('scenario field "script" must be a list');
      }
      for (final item in rawScript) {
        final at = item is Map ? item['atMs'] : null;
        final cmd = item is Map ? item['cmd'] : null;
        if (at is! int || at < 0 || cmd is! String || cmd.isEmpty) {
          throw ScenarioException(
              'script step must be {"atMs": <int>=0, "cmd": "<console command>"}, got $item');
        }
        steps.add(ScriptStep(at, cmd));
      }
    }

    bool boolOf(String key) {
      final v = json[key];
      if (v != null && v is! bool) {
        throw ScenarioException('scenario field "$key" must be true or false');
      }
      return v == true;
    }

    int? optInt(String key, {int max = 0x7fffffff}) =>
        json[key] == null ? null : intOf(key, 0, max: max);

    final dropCloseCode = intOf('dropCloseCode', 1011, max: 4999);
    // dart:io rejects reserved close codes (1004-1006, 1012-2999 ...).
    if (dropCloseCode != 1000 &&
        dropCloseCode != 1001 &&
        dropCloseCode != 1002 &&
        dropCloseCode != 1003 &&
        !(dropCloseCode >= 1007 && dropCloseCode <= 1011) &&
        dropCloseCode < 3000) {
      throw ScenarioException(
          'scenario field "dropCloseCode" $dropCloseCode is a reserved WebSocket code');
    }

    return Scenario(
      name: name,
      description: (json['description'] as String?) ?? '',
      helloDelayMs: intOf('helloDelayMs', 0),
      helloProtocolVersion: intOf('helloProtocolVersion', protoVersion, max: 255),
      helloMinCompatible: intOf('helloMinCompatible', protoMinCompatible, max: 255),
      caps: intOf('caps', 0x001f, max: 0xffff),
      firmware: (json['firmware'] as String?) ?? 'mock-0.1',
      ackTimeoutMs: intOf('ackTimeoutMs', 3000),
      statusIntervalMs: intOf('statusIntervalMs', 5000),
      initialMode: intOf('initialMode', 1, max: 2),
      streamFpsMax: intOf('streamFpsMax', 10, max: 255),
      streamQuality: intOf('streamQuality', 12, max: 63),
      sosIntervalMs: intOf('sosIntervalMs', 1000),
      sosMaxAttempts: intOf('sosMaxAttempts', 10, max: 255),
      ignoreSosAck: boolOf('ignoreSosAck'),
      tofIntervalMs: intOf('tofIntervalMs', 50),
      initialTofMm: intOf('initialTofMm', 0xFFFF, max: 0xffff),
      dropAfterMs: optInt('dropAfterMs'),
      downMs: intOf('downMs', 0),
      dropCount: intOf('dropCount', 1),
      dropCloseCode: dropCloseCode,
      silent: boolOf('silent'),
      stopPongs: boolOf('stopPongs'),
      ignoreCapture: boolOf('ignoreCapture'),
      criticalDropDelayMs: optInt('criticalDropDelayMs'),
      script: steps,
    );
  }

  Scenario copyWith({int? helloDelayMs, int? initialMode}) => Scenario(
        name: name,
        description: description,
        helloDelayMs: helloDelayMs ?? this.helloDelayMs,
        helloProtocolVersion: helloProtocolVersion,
        helloMinCompatible: helloMinCompatible,
        caps: caps,
        firmware: firmware,
        ackTimeoutMs: ackTimeoutMs,
        statusIntervalMs: statusIntervalMs,
        initialMode: initialMode ?? this.initialMode,
        streamFpsMax: streamFpsMax,
        streamQuality: streamQuality,
        sosIntervalMs: sosIntervalMs,
        sosMaxAttempts: sosMaxAttempts,
        ignoreSosAck: ignoreSosAck,
        tofIntervalMs: tofIntervalMs,
        initialTofMm: initialTofMm,
        dropAfterMs: dropAfterMs,
        downMs: downMs,
        dropCount: dropCount,
        dropCloseCode: dropCloseCode,
        silent: silent,
        stopPongs: stopPongs,
        ignoreCapture: ignoreCapture,
        criticalDropDelayMs: criticalDropDelayMs,
        script: script,
      );
}

List<String> availableScenarios(Directory dir) {
  if (!dir.existsSync()) return const [];
  return dir
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.json'))
      .map((f) => f.uri.pathSegments.last.replaceAll('.json', ''))
      .toList()
    ..sort();
}

/// Loads `DIR/NAME.json`. Unknown names fail with the list of known ones.
Scenario loadScenario(String name, Directory dir) {
  final valid = RegExp(r'^[A-Za-z0-9_\-]+$');
  final file = File('${dir.path}${Platform.pathSeparator}$name.json');

  if (!valid.hasMatch(name) || !file.existsSync()) {
    final known = availableScenarios(dir);
    throw ScenarioException(
      'Unknown scenario "$name". Available in ${dir.path}: '
      '${known.isEmpty ? '(none found)' : known.join(', ')}',
    );
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(file.readAsStringSync());
  } on FormatException catch (e) {
    throw ScenarioException(
        'Scenario file ${file.path} is not valid JSON: ${e.message}');
  }
  if (decoded is! Map<String, dynamic>) {
    throw ScenarioException(
        'Scenario file ${file.path} must contain a JSON object');
  }
  return Scenario.fromJson(decoded);
}
