import 'dart:convert';
import 'dart:io';

import 'codec.dart';
import 'tof_profile.dart';

class ScenarioException implements Exception {
  final String message;
  const ScenarioException(this.message);
  @override
  String toString() => message;
}

/// One scripted console command, run `atMs` after the handshake completes. Steps run again
/// after every handshake unless [once] is set (then only after the first one).
class ScriptStep {
  final int atMs;
  final String command;
  final bool once;

  const ScriptStep(this.atMs, this.command, {this.once = false});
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

  /// Last user mode saved in flash (0 Home, 1 Saver, 2 Full); the glasses boot into it
  /// (cause=boot). Null = nothing saved: boot into Saver (decision #8).
  final int? savedMode;

  /// User mode at boot: [savedMode], else Saver.
  int get bootMode => savedMode ?? 1;

  /// Default STREAM_STATE fpsMax / jpegQuality before any STREAM_CONTROL.
  final int streamFpsMax;
  final int streamQuality;

  /// SOS_EVENT retransmit interval and attempt budget per connection (spec: 1 s, max 10).
  /// A drop keeps the SOS pending; the next HELLO_ACK restarts it at attempt 1 with a new
  /// budget (decision #6).
  final int sosIntervalMs;
  final int sosMaxAttempts;

  /// Overall SOS cap from the hold, across reconnects (decision #6: 60 s). Then "failed".
  final int sosMaxTotalMs;

  /// D2: how long the glasses wait for a phone connection when the 5 s hold completes with
  /// no completed handshake (handshake in progress, or a Wi-Fi blip). Then "failed" haptic,
  /// no call, nothing pending (SRS UC-02 2a).
  final int sosConnectGraceMs;

  /// The mock never accepts SOS_ACK (keeps retransmitting until the budget is spent).
  final bool ignoreSosAck;

  /// TOF cadence: one TOF per side every this many ms while a client is connected
  /// (decision #15: 100 ms per side). 0 disables.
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

  /// Transport ping interval (decision #9: 5 s). dart:io closes with 1001 when a ping is not
  /// answered by a pong within one more interval. 0 disables. Silent sessions never ping.
  final int pingIntervalMs;

  /// Close code of the drop. 1011 = server error. A TCP reset cannot be produced through
  /// dart:io's WebSocket, so this is the closest "abrupt" close.
  final int dropCloseCode;

  /// silent: complete the handshake, then send nothing at all.
  final bool silent;

  /// silent: also stop reading from the socket, so no transport pongs are sent either.
  final bool stopPongs;

  /// capture_no_reply: CAPTURE_REQUEST is read but never answered.
  final bool ignoreCapture;

  /// Saver burst (spec §5: ack-based, <= 1 frame in flight, ~1 s window). Started by the
  /// `burst` console command / script step (the per-side ToF trigger is not modelled).
  /// Max frames per burst; the burst also ends after [burstDurationMs].
  final int burstFrames;

  /// Minimum gap between two burst frames.
  final int burstIntervalMs;

  /// Length of the burst window (spec: ~1 s, kBurstDurationMs).
  final int burstDurationMs;

  /// The glasses send the next frame this long after FRAME_DONE arrived (capture time).
  final int frameDoneDelayMs;

  /// Without FRAME_DONE the glasses send the next frame after this timeout (spec: 1 s).
  final int burstAckTimeoutMs;

  /// True: FRAME_DONE for burst frames is ignored, as if lost on the way (only the
  /// [burstAckTimeoutMs] paces the burst).
  final bool dropFrameDone;

  /// Critical: after STATUS + MODE_STATE(override=2) the SoftAP goes off and stays off until
  /// a button press (`wake`, `b ...`, `sos`). False keeps the AP on in Critical (not firmware
  /// behaviour; lets a script continue, and lets tests exercise the window on one socket).
  final bool criticalApOff;

  /// Delay between the Critical notification and AP off (decision #11: fixed 300 ms).
  final int criticalDropDelayMs;

  /// Critical SOS window: closes this long after the last press or phone message
  /// (decision #12: 30 s) ...
  final int criticalWindowMs;

  /// ... but while an SOS is active it stays open, at most this long after it opened (60 s).
  final int criticalWindowSosMaxMs;

  /// Saver trigger (spec §4): in Saver a burst starts by itself when a side's ToF drops below
  /// [saverTriggerMm], the side re-arms above [saverRearmMm] and has a [saverCooldownMs]
  /// cooldown after its burst. Off by default: bursts then start only from the console.
  final bool saverTrigger;
  final int saverTriggerMm;
  final int saverRearmMm;
  final int saverCooldownMs;

  /// Named distance-over-time curves, started with the `profile <name>` command.
  final Map<String, TofProfile> tofProfiles;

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
    this.savedMode,
    this.streamFpsMax = 10,
    this.streamQuality = 12,
    this.sosIntervalMs = 1000,
    this.sosMaxAttempts = 10,
    this.sosMaxTotalMs = 60000,
    this.sosConnectGraceMs = 5000,
    this.ignoreSosAck = false,
    this.tofIntervalMs = 100,
    this.initialTofMm = 0xFFFF,
    this.dropAfterMs,
    this.downMs = 0,
    this.dropCount = 1,
    this.pingIntervalMs = 5000,
    this.dropCloseCode = 1011,
    this.silent = false,
    this.stopPongs = false,
    this.ignoreCapture = false,
    this.burstFrames = 5,
    this.burstIntervalMs = 100,
    this.burstDurationMs = 1000,
    this.frameDoneDelayMs = 0,
    this.burstAckTimeoutMs = 1000,
    this.dropFrameDone = false,
    this.criticalApOff = true,
    this.criticalDropDelayMs = 300,
    this.criticalWindowMs = 30000,
    this.criticalWindowSosMaxMs = 60000,
    this.saverTrigger = false,
    this.saverTriggerMm = 2000,
    this.saverRearmMm = 2500,
    this.saverCooldownMs = 3000,
    this.tofProfiles = const {},
    this.script = const [],
  });

  factory Scenario.fromJson(Map<String, dynamic> json) {
    int intOf(String key, int fallback, {int max = 0x7fffffff}) {
      final v = json[key];
      if (v == null) return fallback;
      if (v is! int || v < 0 || v > max) {
        throw ScenarioException(
          'scenario field "$key" must be an integer in 0..$max, got $v',
        );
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
        final once = item is Map ? item['once'] ?? false : null;
        if (at is! int ||
            at < 0 ||
            cmd is! String ||
            cmd.isEmpty ||
            once is! bool) {
          throw ScenarioException(
            'script step must be {"atMs": <int>=0, "cmd": "<console command>", "once": <bool, optional>}, got $item',
          );
        }
        steps.add(ScriptStep(at, cmd, once: once));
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

    bool boolOr(String key, bool fallback) =>
        json[key] == null ? fallback : boolOf(key);

    if (json.containsKey('initialMode')) {
      throw const ScenarioException(
        'scenario field "initialMode" was renamed to "savedMode" (last mode saved in flash; '
        'omit it for "nothing saved" = Saver)',
      );
    }

    final dropCloseCode = intOf('dropCloseCode', 1011, max: 4999);
    // dart:io rejects reserved close codes (1004-1006, 1012-2999 ...).
    if (dropCloseCode != 1000 &&
        dropCloseCode != 1001 &&
        dropCloseCode != 1002 &&
        dropCloseCode != 1003 &&
        !(dropCloseCode >= 1007 && dropCloseCode <= 1011) &&
        dropCloseCode < 3000) {
      throw ScenarioException(
        'scenario field "dropCloseCode" $dropCloseCode is a reserved WebSocket code',
      );
    }

    final rawProfiles = json['tofProfiles'];
    final profiles = <String, TofProfile>{};
    if (rawProfiles != null) {
      if (rawProfiles is! Map<String, dynamic>) {
        throw const ScenarioException(
          'scenario field "tofProfiles" must be an object of named profiles',
        );
      }
      for (final entry in rawProfiles.entries) {
        final value = entry.value;
        if (value is! Map<String, dynamic>) {
          throw ScenarioException(
            'tofProfiles.${entry.key} must be an object with "left" and/or "right"',
          );
        }
        profiles[entry.key] = TofProfile.fromJson(entry.key, value);
      }
    }

    return Scenario(
      name: name,
      description: (json['description'] as String?) ?? '',
      helloDelayMs: intOf('helloDelayMs', 0),
      helloProtocolVersion: intOf(
        'helloProtocolVersion',
        protoVersion,
        max: 255,
      ),
      helloMinCompatible: intOf(
        'helloMinCompatible',
        protoMinCompatible,
        max: 255,
      ),
      caps: intOf('caps', 0x001f, max: 0xffff),
      firmware: (json['firmware'] as String?) ?? 'mock-0.1',
      ackTimeoutMs: intOf('ackTimeoutMs', 3000),
      statusIntervalMs: intOf('statusIntervalMs', 5000),
      savedMode: optInt('savedMode', max: 2),
      streamFpsMax: intOf('streamFpsMax', 10, max: 255),
      streamQuality: intOf('streamQuality', 12, max: 63),
      sosIntervalMs: intOf('sosIntervalMs', 1000),
      sosMaxAttempts: intOf('sosMaxAttempts', 10, max: 255),
      sosMaxTotalMs: intOf('sosMaxTotalMs', 60000),
      sosConnectGraceMs: intOf('sosConnectGraceMs', 5000),
      ignoreSosAck: boolOf('ignoreSosAck'),
      tofIntervalMs: intOf('tofIntervalMs', 100),
      initialTofMm: intOf('initialTofMm', 0xFFFF, max: 0xffff),
      dropAfterMs: optInt('dropAfterMs'),
      downMs: intOf('downMs', 0),
      dropCount: intOf('dropCount', 1),
      pingIntervalMs: intOf('pingIntervalMs', 5000),
      dropCloseCode: dropCloseCode,
      silent: boolOf('silent'),
      stopPongs: boolOf('stopPongs'),
      ignoreCapture: boolOf('ignoreCapture'),
      burstFrames: intOf('burstFrames', 5, max: 255),
      burstIntervalMs: intOf('burstIntervalMs', 100),
      burstDurationMs: intOf('burstDurationMs', 1000),
      frameDoneDelayMs: intOf('frameDoneDelayMs', 0),
      burstAckTimeoutMs: intOf('burstAckTimeoutMs', 1000),
      dropFrameDone: boolOf('dropFrameDone'),
      criticalApOff: boolOr('criticalApOff', true),
      criticalDropDelayMs: intOf('criticalDropDelayMs', 300),
      criticalWindowMs: intOf('criticalWindowMs', 30000),
      criticalWindowSosMaxMs: intOf('criticalWindowSosMaxMs', 60000),
      saverTrigger: boolOf('saverTrigger'),
      saverTriggerMm: intOf('saverTriggerMm', 2000, max: 0xfffe),
      saverRearmMm: intOf('saverRearmMm', 2500, max: 0xfffe),
      saverCooldownMs: intOf('saverCooldownMs', 3000),
      tofProfiles: profiles,
      script: steps,
    );
  }

  Scenario copyWith({int? helloDelayMs, int? savedMode}) => Scenario(
    name: name,
    description: description,
    helloDelayMs: helloDelayMs ?? this.helloDelayMs,
    helloProtocolVersion: helloProtocolVersion,
    helloMinCompatible: helloMinCompatible,
    caps: caps,
    firmware: firmware,
    ackTimeoutMs: ackTimeoutMs,
    statusIntervalMs: statusIntervalMs,
    savedMode: savedMode ?? this.savedMode,
    streamFpsMax: streamFpsMax,
    streamQuality: streamQuality,
    sosIntervalMs: sosIntervalMs,
    sosMaxAttempts: sosMaxAttempts,
    sosMaxTotalMs: sosMaxTotalMs,
    sosConnectGraceMs: sosConnectGraceMs,
    ignoreSosAck: ignoreSosAck,
    tofIntervalMs: tofIntervalMs,
    initialTofMm: initialTofMm,
    dropAfterMs: dropAfterMs,
    downMs: downMs,
    dropCount: dropCount,
    pingIntervalMs: pingIntervalMs,
    dropCloseCode: dropCloseCode,
    silent: silent,
    stopPongs: stopPongs,
    ignoreCapture: ignoreCapture,
    burstFrames: burstFrames,
    burstIntervalMs: burstIntervalMs,
    burstDurationMs: burstDurationMs,
    frameDoneDelayMs: frameDoneDelayMs,
    burstAckTimeoutMs: burstAckTimeoutMs,
    dropFrameDone: dropFrameDone,
    criticalApOff: criticalApOff,
    criticalDropDelayMs: criticalDropDelayMs,
    criticalWindowMs: criticalWindowMs,
    criticalWindowSosMaxMs: criticalWindowSosMaxMs,
    saverTrigger: saverTrigger,
    saverTriggerMm: saverTriggerMm,
    saverRearmMm: saverRearmMm,
    saverCooldownMs: saverCooldownMs,
    tofProfiles: tofProfiles,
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
      'Scenario file ${file.path} is not valid JSON: ${e.message}',
    );
  }
  if (decoded is! Map<String, dynamic>) {
    throw ScenarioException(
      'Scenario file ${file.path} must contain a JSON object',
    );
  }
  return Scenario.fromJson(decoded);
}
