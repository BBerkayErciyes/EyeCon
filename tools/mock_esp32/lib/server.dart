import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'battery.dart';
import 'codec.dart';
import 'sample_jpeg.dart';
import 'saver_trigger.dart';
import 'scenario.dart';
import 'tof_profile.dart';

typedef LogSink = void Function(String line);

/// One HAPTIC message the phone sent (the PC has no motors; tests read these).
class HapticRecord {
  final int side;
  final int pattern;
  final int intensity;
  final int durationMs;

  const HapticRecord(this.side, this.pattern, this.intensity, this.durationMs);

  @override
  String toString() =>
      'HAPTIC side=$side pattern=$pattern intensity=$intensity ${durationMs}ms';
}

/// One Saver burst, for tests: when it started/ended (`deviceMs`), which sides triggered
/// (mask: left 2, right 4) and how many frames went out.
class BurstRecord {
  final int startMs;
  final int sides;
  int frames = 0;
  int? endMs;
  bool aborted = false;

  BurstRecord(this.startMs, this.sides);
}

/// Close code the app expects on a version mismatch (spec §3, `protocol_mismatch`).
const int mismatchCloseCode = 4001;
const String mismatchCloseReason = 'protocol_mismatch';

/// MODE_STATE `cause` values (spec §2.1).
class Cause {
  static const int boot = 0;
  static const int phone = 1;
  static const int button = 2;
  static const int override = 3;
  static const int sync = 4;
}

/// Console help, printed at startup and by the `help` command.
const String consoleHelp = '''
Commands (type + Enter):
  b <single|double|triple> [left|right]   emit BUTTON_EVENT (triple also cycles the mode, also in
                                          Low; in Critical a press only opens/extends the SOS window)
                                          'short' = single; a 5 s hold is not a gesture: use 'sos'
  sos                                     5 s hold: SOS_EVENT, retransmit 1 s until SOS_ACK (10 per
                                          connection, 60 s overall); without a client it is queued
  tof <mm|none|invalid> [left|right|both]  set the distance the sides report (none = out of range,
                                          0xFFFF; invalid = status 2, 0xFFFF)
  malformed <short|unknown|badlen|empty|text|hex HEX>
                                          send one spec-violating message (logged), connection stays up
  drop                                    close the socket now (dropCloseCode), refuse for downMs
  wake                                    button press in Critical: AP on, SOS window open (30 s idle,
                                          up to 60 s while an SOS is active); restarts the idle timer
  battery <0-100>                         set battery % (Low <15, Critical <5, with hysteresis);
                                          STATUS goes out at once only when a flag changes
  burst [left|right|both]                 Saver burst (reason 0): frames paced by FRAME_DONE or the
                                          ack timeout, ends after burstFrames or burstDurationMs
  silent [ms]                             half-open socket: stop reading and sending, no pongs, no
                                          close frame, new connections hang; resumes after ms if given
  resume                                  end the half-open state
  profile <name|stop>                     run a scenario ToF profile (distance over time per side)
  status                                  print mode, battery, stream and SOS state
  help                                    this list
  quit                                    stop the mock''';

/// State that belongs to the glasses, not to one connection (survives reconnects).
class GlassesState {
  int userMode;
  int battery = 80;

  /// Battery state with hysteresis: 0 normal, 1 low (<15, exit >=18), 2 critical (<5, exit
  /// >=8). The STATUS flags lowBattery/critical follow this (decision D9).
  int batteryLevel = 0;
  bool paused = false;
  int streamFps;
  int streamQuality;
  bool everConnected = false;

  /// CAPTURE_REQUESTs ignored for bad arguments (requestId 0, resolution > 2), decision #19.
  int badCaptureRequests = 0;

  /// TOF per side: mm (0xFFFF = no reading) and status (0 valid, 1 out of range, 2 invalid).
  int tofLeftMm;
  int tofRightMm;
  late int tofLeftStatus = tofLeftMm == 0xFFFF ? 1 : 0;
  late int tofRightStatus = tofRightMm == 0xFFFF ? 1 : 0;

  GlassesState(Scenario s)
    : tofLeftMm = s.initialTofMm,
      tofRightMm = s.initialTofMm,
      userMode = s.bootMode,
      streamFps = s.streamFpsMax,
      streamQuality = s.streamQuality;

  /// Decision D1: override=1 only when the Low cap really changes the effective mode (user
  /// Full -> effective Saver); user Home/Saver in Low: 0. Critical: always 2.
  int get overrideKind {
    if (batteryLevel == 2) return 2;
    if (batteryLevel == 1 && userMode == 2) return 1;
    return 0;
  }

  /// Spec §4: Critical => camera off, reported as Home (decision #5); LowBattery caps Full to
  /// Saver. The user mode is kept in both.
  int get effective {
    if (overrideKind == 2) return 0;
    if (overrideKind == 1 && userMode == 2) return 1;
    return userMode;
  }

  bool get streamActive => effective == 2 && !paused;

  /// Applies the spec §4 thresholds: Low enters <15 and exits >=18, Critical enters <5
  /// and exits >=8 (then Low until >=18). Returns true if the battery level (= the STATUS
  /// flags) changed. The mock is given the percent directly; the firmware derives it from the
  /// filtered cell voltage (decision D3), which is not modelled.
  bool setBattery(int pct) {
    battery = pct;
    final int next;
    if (pct < 5) {
      next = 2;
    } else if (batteryLevel == 2) {
      next = pct >= 8 ? (pct >= 18 ? 0 : 1) : 2;
    } else if (batteryLevel == 1) {
      next = pct >= 18 ? 0 : 1;
    } else {
      next = pct < 15 ? 1 : 0;
    }
    final changed = next != batteryLevel;
    batteryLevel = next;
    return changed;
  }
}

/// Mock of the glasses' WebSocket server.
///
/// Per spec: glasses speak first (HELLO), the phone answers HELLO_ACK. Only one client
/// at a time: a new connection replaces the old one (spec §1).
class MockServer {
  final Scenario scenario;
  final int port;
  final String path;

  /// Address to bind. Default: all interfaces (as on the bench). Tests pass
  /// [InternetAddress.loopbackIPv4] so nothing leaves the machine.
  final InternetAddress? bindAddress;
  final LogSink _log;
  final DateTime Function() _clock;
  final GlassesState state;
  final Stopwatch _uptime = Stopwatch()..start();

  HttpServer? _http;
  _Session? _current;

  /// SoftAP model: connections are refused while the AP is off (Critical drop) or during
  /// the `downMs` window after a scripted drop.
  bool _apOn = true;
  int _refuseUntilMs = 0;
  int _dropsDone = 0;

  /// Critical SOS window (decision #12): open after a press brought the AP back.
  bool _windowOpen = false;
  int _lastActivityMs = 0;
  Timer? _windowTimer;

  /// SOS belongs to the glasses, not to a connection (decision #6): it survives drops.
  /// Active from the moment the 5 s hold completes until ACKed, failed or capped (D4, D5).
  bool _sosActive = false;
  Timer? _sosCapTimer;

  /// D2: SOS_EVENT went out at least once. Only then does a dropped link leave the SOS pending;
  /// before that the 5 s grace applies.
  bool _sosEventSent = false;
  int _sosHoldMs = 0;
  Timer? _sosGraceTimer;

  /// D5: the window closes at the latest this long after the hold (set when an SOS starts).
  int? _windowHardLimitMs;

  /// D4: Critical started while an SOS was active: the AP stays on until the SOS ends.
  bool _criticalOffDeferred = false;

  /// Half-open socket ("real Wi-Fi loss"): see [goSilent].
  bool _halfOpen = false;
  Timer? _halfOpenTimer;
  final List<HttpRequest> _heldRequests = [];

  /// Messages the session wanted to send while half-open (dropped, never delivered).
  int mutedMessages = 0;

  /// HAPTIC messages received from the phone, in order.
  final List<HapticRecord> haptics = [];

  /// Saver bursts so far (console, script or ToF trigger).
  final List<BurstRecord> bursts = [];

  late final SaverTrigger saverTrigger = SaverTrigger(
    triggerMm: scenario.saverTriggerMm,
    rearmMm: scenario.saverRearmMm,
    cooldownMs: scenario.saverCooldownMs,
  );

  TofProfile? _profile;
  int _profileStartMs = 0;

  final StreamController<String> _events = StreamController<String>.broadcast();

  /// Coarse events for tests: handshake_ok, mismatch, ack_timeout, disconnected, idle_timeout,
  /// mode_set:N, mode_set_invalid:N, stream_control, capture:ID, frame_done:SEQ, sos_acked:N,
  /// sos_pending, sos_resumed, sos_gave_up, sos_ack_ignored, dropped, refused, silent,
  /// capture_ignored:ID, critical_drop, wake, critical_window_closed, malformed:KIND.
  Stream<String> get events => _events.stream;

  MockServer({
    required this.scenario,
    this.port = 8765,
    this.path = '/ws',
    this.bindAddress,
    LogSink? log,
    DateTime Function()? clock,
  }) : _log = log ?? print,
       _clock = clock ?? DateTime.now,
       state = GlassesState(scenario);

  int get boundPort => _http!.port;

  /// WebSocket upgrades accepted so far (refused attempts are not counted).
  int acceptedConnections = 0;

  /// Milliseconds since start (wraps like a u32).
  int get deviceMs => _uptime.elapsedMilliseconds & 0xffffffff;

  Future<void> start() async {
    final http = await HttpServer.bind(
      bindAddress ?? InternetAddress.anyIPv4,
      port,
    );
    _http = http;
    http.listen(_onRequest, onError: (Object e) => _line('ERR  server: $e'));
  }

  /// Real Wi-Fi loss, as the glasses side of a half-open socket: the TCP connection stays
  /// open but nothing is read or sent. No close frame, no reply to the phone's pings (so no
  /// pongs), no messages (TOF, STATUS, frames ...: dropped, counted in [mutedMessages]), and
  /// new connection attempts hang unanswered (the AP is unreachable). The glasses' own 12 s /
  /// 2-pong rule (spec Q9) is NOT applied while silent; the test decides how long it lasts.
  ///
  /// [duration] given: [resume] runs by itself after that long. Calling it again while
  /// silent only re-arms the timer.
  void goSilent({Duration? duration}) {
    _halfOpenTimer?.cancel();
    _halfOpenTimer = null;
    if (!_halfOpen) {
      _halfOpen = true;
      _line(
        'INFO half-open socket: silent (no reads, no sends, no close frame)',
      );
      _emit('half_open_start');
      _current?.enterHalfOpen();
    }
    if (duration != null) {
      _halfOpenTimer = Timer(duration, resume);
    }
  }

  bool get isHalfOpen => _halfOpen;

  /// Ends [goSilent]: the current session reads again (buffered phone messages are
  /// processed, pings are answered), sending resumes, and connection attempts that were held
  /// are served (those whose client already gave up are discarded).
  void resume() {
    _halfOpenTimer?.cancel();
    _halfOpenTimer = null;
    if (!_halfOpen) return;
    _halfOpen = false;
    _line('INFO half-open socket: back to normal');
    _emit('half_open_end');
    _current?.leaveHalfOpen();
    final held = List<HttpRequest>.of(_heldRequests);
    _heldRequests.clear();
    unawaited(_serveHeld(held));
  }

  /// One after the other, oldest first: a newer connection replaces an older one (spec §1),
  /// so the newest attempt must be served last.
  Future<void> _serveHeld(List<HttpRequest> held) async {
    for (final request in held) {
      try {
        await _onRequest(request);
      } catch (e) {
        _line('INFO held connection dropped (client gave up): $e');
      }
    }
  }

  /// Starts the scenario ToF profile [name] now; the sides follow it until [stopTofProfile].
  String startTofProfile(String name) {
    final profile = scenario.tofProfiles[name];
    if (profile == null) {
      final known = scenario.tofProfiles.keys.join(', ');
      return 'unknown profile "$name"; known: ${known.isEmpty ? '(none)' : known}';
    }
    _profile = profile;
    _profileStartMs = deviceMs;
    _emit('profile_start:$name');
    _line('INFO ToF profile "$name" started (${profile.durationMs} ms)');
    return 'profile $name started';
  }

  void stopTofProfile() {
    if (_profile == null) return;
    _emit('profile_stop:${_profile!.name}');
    _profile = null;
  }

  /// Puts the profile's current distances into the reported state (called before each TOF).
  void _applyProfile() {
    final profile = _profile;
    if (profile == null) return;
    final elapsed = deviceMs - _profileStartMs;
    final l = profile.mmAt(true, elapsed);
    final r = profile.mmAt(false, elapsed);
    if (l != null) {
      state.tofLeftMm = l;
      state.tofLeftStatus = 0;
    }
    if (r != null) {
      state.tofRightMm = r;
      state.tofRightStatus = 0;
    }
  }

  Future<void> stop() async {
    _halfOpenTimer?.cancel();
    _halfOpen = false;
    for (final request in _heldRequests) {
      unawaited(
        request.response.close().then<void>((_) {}, onError: (Object _) {}),
      );
    }
    _heldRequests.clear();
    _windowTimer?.cancel();
    _sosCapTimer?.cancel();
    _current?.dispose();
    _current = null;
    await _http?.close(force: true);
    _http = null;
    await _events.close();
  }

  /// Runs one console command (stdin or scenario script) and returns the reply text.
  String runCommand(String line) {
    final parts = line.trim().split(RegExp(r'\s+'));
    final name = parts.first;
    if (name.isEmpty) return '';

    final session = _current != null && _current!.ready ? _current : null;

    switch (name) {
      case 'help':
        return consoleHelp;
      case 'tof':
        return _setTof(parts.skip(1).toList());
      case 'wake':
        return _wake();
      case 'burst':
        if (session == null) {
          return 'no client connected (handshake not complete)';
        }
        return session.startBurst(parts.length > 1 ? parts[1] : 'both');
      case 'drop':
        if (session == null) {
          return 'no client connected (handshake not complete)';
        }
        _refuseUntilMs = deviceMs + scenario.downMs;
        _emit('dropped');
        _line(
          'INFO drop command: closing with ${scenario.dropCloseCode}, '
          'refusing connections for ${scenario.downMs} ms',
        );
        session.close(scenario.dropCloseCode, 'drop');
        return 'dropped';
      case 'malformed':
        if (session == null) {
          return 'no client connected (handshake not complete)';
        }
        if (parts.length < 2) {
          return 'usage: malformed <short|unknown|badlen|empty|text|hex HEX>';
        }
        return session.sendMalformed(
          parts[1],
          parts.length > 2 ? parts[2] : null,
        );
      case 'status':
        return 'mode user=${state.userMode} effective=${state.effective} override=${state.overrideKind} '
            'boot=${scenario.bootMode}, '
            'battery=${state.battery}% ${batteryMvForPct(state.battery)} mV, '
            'stream active=${state.streamActive} '
            'fps=${state.streamFps} q=${state.streamQuality}, '
            'client=${session != null ? 'connected' : 'none'}, SOS=$sosState, '
            'AP=${_apOn ? 'on' : 'off'}${_windowOpen ? ' (SOS window)' : ''}, '
            'tof L=${state.tofLeftMm} R=${state.tofRightMm}, '
            'bad captures=${state.badCaptureRequests}';
      case 'b':
        if (parts.length < 2) {
          return 'usage: b <single|double|triple> [left|right]';
        }
        if (parts[1] == 'long') {
          return 'a 5 s hold is not a BUTTON_EVENT gesture (spec); use "sos"';
        }
        final gesture = switch (parts[1]) {
          'single' || 'short' => 0,
          'double' => 1,
          'triple' => 2,
          _ => -1,
        };
        final button = parts.length > 2
            ? (parts[2] == 'right' ? 1 : (parts[2] == 'left' ? 0 : -1))
            : 0;
        if (gesture < 0 || button < 0) {
          return 'usage: b <single|double|triple> [left|right]';
        }
        if (state.overrideKind == 2) {
          // Critical: a press only wakes the AP / extends the SOS window (spec §5).
          final pressed = _press();
          if (pressed != null) return pressed;
        }
        if (session == null) {
          return 'no client connected (handshake not complete)';
        }
        return session.emitButton(button, gesture);
      case 'sos':
        return _startSos(session);
      case 'silent':
        final ms = parts.length > 1 ? int.tryParse(parts[1]) : null;
        if (parts.length > 1 && (ms == null || ms <= 0)) {
          return 'usage: silent [ms]';
        }
        goSilent(duration: ms == null ? null : Duration(milliseconds: ms));
        return ms == null ? 'silent until resume' : 'silent for $ms ms';
      case 'resume':
        final was = _halfOpen;
        resume();
        return was ? 'resumed' : 'not silent';
      case 'profile':
        if (parts.length < 2) return 'usage: profile <name|stop>';
        if (parts[1] == 'stop') {
          stopTofProfile();
          return 'profile stopped';
        }
        return startTofProfile(parts[1]);
      case 'battery':
        final pct = parts.length > 1 ? int.tryParse(parts[1]) : null;
        if (pct == null || pct < 0 || pct > 100) {
          return 'usage: battery <0-100>';
        }
        final before = state.overrideKind;
        final effectiveBefore = state.effective;
        final flagsChanged = state.setBattery(pct);
        session?.onBatteryChanged(
          flagsChanged: flagsChanged,
          modeChanged:
              state.overrideKind != before ||
              state.effective != effectiveBefore,
        );
        if (before != 2 && state.overrideKind == 2) _enterCritical(session);
        if (before == 2 && state.overrideKind != 2) _leaveCritical();
        return 'battery=$pct% override=${state.overrideKind}'
            '${flagsChanged ? '' : ' (no flag change: STATUS on the next periodic tick)'}'
            '${session == null ? ' (no client: applied to state only)' : ''}';
      default:
        return 'unknown command "$name"; type help';
    }
  }

  // --- Critical: AP off and the SOS window (decisions #11, #12, #13) ---

  void _enterCritical(_Session? session) {
    if (!scenario.criticalApOff) return;
    _emit('critical_drop');
    if (_sosActive) {
      // D4: an SOS is active: the AP stays on until it is ACKed, failed or capped (60 s from
      // the hold), then it goes off within the usual delay.
      _criticalOffDeferred = true;
      _line(
        'INFO Critical with an SOS active: SoftAP stays on until the SOS ends',
      );
      _emit('critical_ap_deferred');
      return;
    }
    if (session == null) {
      _apOff('Critical with no client: SoftAP off at once');
      return;
    }
    // STATUS + MODE_STATE(override=2) already went out (onBatteryChanged); AP off after a
    // fixed delay so they can leave the radio.
    session.scheduleCriticalDrop();
  }

  void _leaveCritical() {
    // D6: at >= 8 % the AP is on again at once, always.
    _windowTimer?.cancel();
    _windowTimer = null;
    _windowOpen = false;
    _windowHardLimitMs = null;
    _criticalOffDeferred = false;
    if (!_apOn) _line('INFO battery >= 8 %: leaving Critical, SoftAP on');
    _apOn = true;
  }

  /// SoftAP off: refuse new connections and drop the current client.
  void _apOff(String why) {
    _apOn = false;
    _windowOpen = false;
    _windowTimer?.cancel();
    _windowTimer = null;
    _line('INFO $why');
    final s = _current;
    if (s != null) s.close(scenario.dropCloseCode, 'critical');
  }

  /// A button press (any gesture, or the SOS hold) in Critical. Returns the console reply, or
  /// null when the press has no effect on the AP (AP on without a window: the 300 ms before
  /// AP off, or `criticalApOff: false`).
  String? _press() {
    if (state.overrideKind != 2) return null;
    if (!_apOn) {
      _apOn = true;
      _windowOpen = true;
      _lastActivityMs = deviceMs;
      _windowHardLimitMs = _sosActive
          ? _sosHoldMs + scenario.criticalWindowSosMaxMs
          : null;
      _armWindow();
      _emit('wake');
      _line('INFO button press: AP on, Critical SOS window open');
      return 'AP on: SOS window open';
    }
    if (_windowOpen) {
      _lastActivityMs = deviceMs;
      _armWindow();
      return 'SOS window open: idle timer restarted';
    }
    return null;
  }

  String _wake() {
    final pressed = _press();
    if (pressed != null) return pressed;
    return 'nothing to wake (AP is ${_apOn ? 'on' : 'off'}, override=${state.overrideKind})';
  }

  /// Any message from the phone counts as traffic for the window's idle timer.
  void _phoneActivity() {
    if (!_windowOpen) return;
    _lastActivityMs = deviceMs;
    _armWindow();
  }

  /// Window close time, one clock (decision D5). With no SOS: 30 s after the last
  /// press/traffic. While an SOS is active the idle timer is paused and the window closes at
  /// the latest 60 s after the hold completed; after the SOS ends the idle rule applies again
  /// but never past that limit.
  int get _windowDeadlineMs {
    final limit = _windowHardLimitMs;
    if (_sosActive) {
      return limit ?? _sosHoldMs + scenario.criticalWindowSosMaxMs;
    }
    final idle = _lastActivityMs + scenario.criticalWindowMs;
    return limit != null && limit < idle ? limit : idle;
  }

  void _armWindow() {
    _windowTimer?.cancel();
    if (!_windowOpen) return;
    final wait = _windowDeadlineMs - deviceMs;
    _windowTimer = Timer(Duration(milliseconds: wait < 0 ? 0 : wait), () {
      if (deviceMs < _windowDeadlineMs) {
        _armWindow();
        return;
      }
      _emit('critical_window_closed');
      _apOff('Critical SOS window closed (no press or traffic): SoftAP off');
    });
  }

  // --- SOS (decisions #6, #10) ---

  String get sosState {
    if (!_sosActive) return 'idle';
    final s = _current;
    return s != null && s.sosRunning
        ? 'active (attempt ${s.sosAttempt})'
        : 'pending';
  }

  /// The 5 s hold completed (`sos` console command).
  String _startSos(_Session? session) {
    if (_sosActive) return 'SOS already active';
    _sosActive = true;
    _sosEventSent = false;
    _sosHoldMs = deviceMs;
    _sosCapTimer = Timer(
      Duration(milliseconds: scenario.sosMaxTotalMs),
      () =>
          _sosGiveUp('no accepted SOS_ACK within ${scenario.sosMaxTotalMs} ms'),
    );
    final pressed =
        _press(); // in Critical the hold also wakes the AP / extends the window
    _windowHardLimitMs = _sosHoldMs + scenario.criticalWindowSosMaxMs;
    _armWindow();
    if (session != null) {
      session.runSos();
      return 'SOS started${pressed != null ? ' ($pressed)' : ''}';
    }
    // D2 (SRS UC-02 2a): no completed handshake. Wait up to sosConnectGraceMs for a phone; the
    // SOS is pending only once SOS_EVENT has been sent.
    _line(
      'INFO SOS hold complete, no phone connected: waiting up to '
      '${scenario.sosConnectGraceMs} ms for a handshake',
    );
    _emit('sos_waiting_for_phone');
    _sosGraceTimer = Timer(
      Duration(milliseconds: scenario.sosConnectGraceMs),
      () {
        if (_sosActive && !_sosEventSent) {
          _emit('sos_no_phone');
          _sosGiveUp(
            'no phone connected within ${scenario.sosConnectGraceMs} ms of the hold',
          );
        }
      },
    );
    return 'SOS hold complete: waiting up to ${scenario.sosConnectGraceMs} ms for a phone${pressed != null ? ' ($pressed)' : ''}';
  }

  void _sosFinished() {
    _sosActive = false;
    _sosEventSent = false;
    _sosCapTimer?.cancel();
    _sosCapTimer = null;
    _sosGraceTimer?.cancel();
    _sosGraceTimer = null;
    _current?.stopSos();
    _armWindow(); // idle rule again (never past the 60 s limit)
    if (_criticalOffDeferred) {
      // D4: the SOS that kept the AP on has ended: AP off within the usual delay.
      _criticalOffDeferred = false;
      Timer(Duration(milliseconds: scenario.criticalDropDelayMs), () {
        if (state.overrideKind != 2 || !_apOn || _windowOpen) return;
        _apOff(
          'Critical: the SOS ended, SoftAP off, closing with ${scenario.dropCloseCode} '
          '(${scenario.criticalDropDelayMs} ms later)',
        );
      });
    }
  }

  void _sosGiveUp(String why) {
    if (!_sosActive) return;
    _line(
      'INFO SOS: $why, giving up: failed haptic (local, nothing on the wire), back to normal',
    );
    _emit('sos_gave_up');
    _sosFinished();
  }

  String _setTof(List<String> args) {
    const usage = 'usage: tof <mm 0-65534|none|invalid> [left|right|both]';
    if (args.isEmpty) return usage;
    final side = args.length > 1 ? args[1] : 'both';
    if (!const {'left', 'right', 'both'}.contains(side)) return usage;

    int mm;
    int status;
    switch (args[0]) {
      case 'none':
        mm = 0xFFFF;
        status = 1;
      case 'invalid':
        mm = 0xFFFF;
        status = 2;
      default:
        final n = int.tryParse(args[0]);
        if (n == null || n < 0 || n > 0xFFFF) return usage;
        mm = n;
        status = n == 0xFFFF ? 1 : 0;
    }
    if (side != 'right') {
      state.tofLeftMm = mm;
      state.tofLeftStatus = status;
    }
    if (side != 'left') {
      state.tofRightMm = mm;
      state.tofRightStatus = status;
    }
    return 'tof $side = $mm mm (status $status)';
  }

  Future<void> _onRequest(HttpRequest request) async {
    if (request.uri.path != path ||
        !WebSocketTransformer.isUpgradeRequest(request)) {
      request.response
        ..statusCode = HttpStatus.notFound
        ..write('EyeCon mock ESP32: connect with WebSocket on $path');
      await request.response.close();
      return;
    }

    if (_halfOpen) {
      // The AP is unreachable: the request is neither answered nor refused.
      _line('INFO connection attempt held (half-open)');
      _emit('half_open_held');
      _heldRequests.add(request);
      return;
    }

    if (!_apOn || deviceMs < _refuseUntilMs) {
      _line(
        'INFO connection refused (${_apOn ? 'down after drop' : 'AP off'})',
      );
      _emit('refused');
      request.response.statusCode = HttpStatus.serviceUnavailable;
      await request.response.close();
      return;
    }

    final socket = await WebSocketTransformer.upgrade(request);
    acceptedConnections++;
    final previous = _current;
    final session = _Session(
      this,
      socket,
      request.connectionInfo?.remoteAddress.address,
    );
    _current = session;

    if (previous != null) {
      _line('INFO new client replaces the old one');
      previous.close(1000, 'replaced');
    }

    session.begin();
  }

  void _line(String text) => _log('${_clock().toIso8601String()} $text');

  void _out(Message m, Uint8List bytes) {
    if (m is Tof) return; // 10 Hz x 2 would drown the log
    _line(
      'OUT  ${MsgType.nameOf(m.type).padRight(15)} requestId=${requestIdOf(bytes) ?? '-'} len=${bytes.length}',
    );
  }

  void _in(Uint8List bytes) => _line(
    'IN   ${(bytes.isEmpty ? 'EMPTY' : MsgType.nameOf(bytes[0])).padRight(15)} requestId=${requestIdOf(bytes) ?? '-'} len=${bytes.length}',
  );

  void _emit(String e) {
    if (!_events.isClosed) _events.add(e);
  }
}

class _Session {
  final MockServer _server;
  final WebSocket _socket;
  final String? _peer;

  Timer? _helloTimer;
  Timer? _ackTimer;
  Timer? _statusTimer;
  Timer? _streamTimer;
  Timer? _sosTimer;
  Timer? _tofTimer;
  StreamSubscription<dynamic>? _sub;
  final List<Timer> _scriptTimers = [];

  bool _handshaken = false;
  bool _closed = false;

  int _frameSeq = 0;
  final Set<int> _awaitingFrameDone = {};

  // Saver burst (spec §5): <= 1 frame in flight, paced by FRAME_DONE or the ack timeout.
  bool _burstActive = false;
  int _burstSent = 0;
  int _burstSides = 3;
  int _burstEndMs = 0;
  int _burstLastSendMs = 0;
  int? _burstInFlight;
  Timer? _burstAckTimer;
  Timer? _burstNextTimer;

  bool get burstActive => _burstActive;
  BurstRecord? _burstRecord;

  bool _publishedActive = false;
  int _publishedFps = 0;
  int _publishedQuality = 0;

  int _sosAttempt = 0;

  _Session(this._server, this._socket, this._peer);

  Scenario get _s => _server.scenario;
  GlassesState get _g => _server.state;

  bool get ready => _handshaken && !_closed;

  bool get sosRunning => _sosTimer != null;
  int get sosAttempt => _sosAttempt;

  void begin() {
    _server._line('INFO client connected ${_peer ?? ''} scenario=${_s.name}');
    _sub = _socket.listen(
      _onData,
      onDone: _onDone,
      onError: (Object _) => _onDone(),
      cancelOnError: true,
    );
    _helloTimer = Timer(Duration(milliseconds: _s.helloDelayMs), _sendHello);
  }

  void _sendHello() {
    if (_closed) return;
    _send(
      Hello(
        protocolVersion: _s.helloProtocolVersion,
        minCompatible: _s.helloMinCompatible,
        caps: _s.caps,
        firmware: _s.firmware,
      ),
    );
    // Spec §3: no HELLO_ACK within 3 s -> glasses close the socket.
    _ackTimer = Timer(Duration(milliseconds: _s.ackTimeoutMs), () {
      _server._line('INFO no HELLO_ACK within ${_s.ackTimeoutMs} ms, closing');
      _server._emit('ack_timeout');
      close(null, null);
    });
  }

  /// Half-open (see [MockServer.goSilent]): reads are paused, so the phone's pings go
  /// unanswered, and nothing is sent. The previous ping interval is restored on resume.
  bool _muted = false;
  Duration? _savedPingInterval;

  void enterHalfOpen() {
    if (_closed || _muted) return;
    _muted = true;
    _savedPingInterval = _socket.pingInterval;
    _socket.pingInterval =
        null; // a glasses-side ping timeout would close WITH a close frame
    _sub?.pause();
  }

  void leaveHalfOpen() {
    if (!_muted) return;
    _muted = false;
    if (_closed) return;
    _socket.pingInterval = _savedPingInterval;
    _sub?.resume();
  }

  void _send(Message m) {
    if (_closed) return;
    if (_muted) {
      _server.mutedMessages++;
      return;
    }
    final bytes = encode(m);
    _server._out(m, bytes);
    _socket.add(bytes);
  }

  void _sendTof() {
    _server._applyProfile();
    _sendTofMessages();
    _evaluateSaverTrigger();
  }

  /// Spec §4 Saver trigger on the values just reported (only when the scenario enables it).
  void _evaluateSaverTrigger() {
    if (!_s.saverTrigger || _g.effective != 1 || _g.overrideKind == 2) return;
    final mask = _server.saverTrigger.evaluate(
      nowMs: _server.deviceMs,
      leftMm: _g.tofLeftMm,
      leftStatus: _g.tofLeftStatus,
      rightMm: _g.tofRightMm,
      rightStatus: _g.tofRightStatus,
      burstActive: _burstActive,
    );
    if (mask == 0) return;
    _server._emit('saver_trigger:$mask');
    _beginBurst(mask);
  }

  void _sendTofMessages() {
    if (_g.userMode == 0) return; // Home: no obstacle warning, no TOF (spec §4)
    _send(
      Tof(
        side: 0,
        status: _g.tofLeftStatus,
        mm: _g.tofLeftMm,
        deviceMs: _server.deviceMs,
      ),
    );
    _send(
      Tof(
        side: 1,
        status: _g.tofRightStatus,
        mm: _g.tofRightMm,
        deviceMs: _server.deviceMs,
      ),
    );
  }

  // --- Messages built from the glasses' state ---

  ModeState _modeState(int cause) => ModeState(
    userMode: _g.userMode,
    overrideKind: _g.overrideKind,
    effectiveMode: _g.effective,
    cause: cause,
  );

  Status _status() {
    // flags: bit1 lowBattery, bit2 critical, bit3 cameraReady, bit4/5 ToF ok (spec §2.1).
    // lowBattery / critical follow the battery level, not the override (decision D1: Low in
    // Home/Saver has override=0 but the flag is still set; D9: the app follows the flags).
    var flags = 0x30;
    if (_g.batteryLevel == 1) flags |= 0x02;
    if (_g.batteryLevel == 2) flags |= 0x04;
    if (_g.batteryLevel != 2) flags |= 0x08;
    return Status(
      batteryPct: _g.battery,
      flags: flags,
      rssiDbm: -50,
      batteryMv: batteryMvForPct(_g.battery), // LiPo table, decision #7
    );
  }

  StreamState _streamState() => StreamState(
    active: _g.streamActive ? 1 : 0,
    fpsMax: _g.streamFps,
    jpegQuality: _g.streamQuality,
  );

  // --- Incoming ---

  void _onData(Object? data) {
    if (data is! List<int>) {
      _server._line('IN   (text frame ignored: protocol is binary only)');
      return;
    }
    final bytes = data is Uint8List ? data : Uint8List.fromList(data);
    _server._in(bytes);
    if (_handshaken) _server._phoneActivity();

    final Message message;
    try {
      message = decode(bytes);
    } on ProtocolFormatException catch (e) {
      // Spec: a known type that is too short is reported; the connection stays open.
      _server._line('ERR  $e');
      return;
    }

    if (!_handshaken) {
      // Spec §3: before the handshake completes only HELLO_ACK is processed.
      if (message is HelloAck) {
        _onHelloAck(message);
      } else {
        _server._line(
          'INFO dropped ${MsgType.nameOf(message.type)} before handshake',
        );
      }
      return;
    }

    _onMessage(message);
  }

  void _onHelloAck(HelloAck ack) {
    _ackTimer?.cancel();
    _ackTimer = null;

    final compatible = isCompatible(
      peerVersion: ack.protocolVersion,
      peerMinCompatible: ack.minCompatible,
    );

    // Decided: incompatible versions close with 4001 even if status=0; nothing else is sent.
    if (ack.status != 0 || !compatible) {
      _server._line(
        'INFO handshake rejected (status=${ack.status}, compatible=$compatible), closing $mismatchCloseCode',
      );
      _server._emit('mismatch');
      close(mismatchCloseCode, mismatchCloseReason);
      return;
    }

    _handshaken = true;
    final firstSession = !_g.everConnected;
    _server._emit('handshake_ok');
    _server._line('INFO handshake complete');
    _server._phoneActivity();

    if (_s.silent) {
      // Nothing is sent from here on: no MODE_STATE, STATUS, STREAM_STATE or TOF.
      _g.everConnected = true;
      _server._line(
        'INFO silent scenario: sending nothing after the handshake'
        '${_s.stopPongs ? ' (and not reading, so no pongs)' : ''}',
      );
      _server._emit('silent');
      if (_s.stopPongs) _sub?.pause();
      return;
    }

    // Liveness (decision #9): transport ping every pingIntervalMs. dart:io closes with 1001 when
    // a ping gets no pong within one more interval; the pong is automatic on the phone, so a
    // phone that sends no app messages is never dropped.
    if (_s.pingIntervalMs > 0) {
      _socket.pingInterval = Duration(milliseconds: _s.pingIntervalMs);
    }

    // Spec §3: MODE_STATE (boot on first session, sync afterwards), then STATUS, STREAM_STATE.
    _send(_modeState(firstSession ? Cause.boot : Cause.sync));
    _g.everConnected = true;
    _send(_status());
    _publishStream(force: true);

    // Decision #6: a pending SOS (hold before/while connecting, or a drop mid-retransmit)
    // restarts at attempt 1 with a fresh budget.
    if (_server._sosActive) {
      _server._line(
        'INFO SOS pending: restarting at attempt 1 after HELLO_ACK',
      );
      _server._emit('sos_resumed');
      runSos();
    }

    if (_s.statusIntervalMs > 0) {
      _statusTimer = Timer.periodic(
        Duration(milliseconds: _s.statusIntervalMs),
        (_) => _send(_status()),
      );
    }

    if (_s.tofIntervalMs > 0) {
      _tofTimer = Timer.periodic(
        Duration(milliseconds: _s.tofIntervalMs),
        (_) => _sendTof(),
      );
    }

    final dropAfter = _s.dropAfterMs;
    if (dropAfter != null && _server._dropsDone < _s.dropCount) {
      _scriptTimers.add(
        Timer(Duration(milliseconds: dropAfter), () {
          _server._dropsDone++;
          _server._refuseUntilMs = _server.deviceMs + _s.downMs;
          _server._emit('dropped');
          _server._line(
            'INFO scripted drop #${_server._dropsDone}: closing with ${_s.dropCloseCode}, '
            'refusing connections for ${_s.downMs} ms',
          );
          close(_s.dropCloseCode, 'drop');
        }),
      );
    }

    for (final step in _s.script) {
      if (step.once && !firstSession) continue;
      _scriptTimers.add(
        Timer(Duration(milliseconds: step.atMs), () {
          final reply = _server.runCommand(step.command);
          _server._line('CMD  ${step.command} -> $reply');
        }),
      );
    }
  }

  void _onMessage(Message m) {
    // Critical SOS window (spec §4, decision #14): MODE_SET, CAPTURE_REQUEST, STREAM_CONTROL
    // and FRAME_DONE are ignored (no reply, no frame); SOS, TOF, STATUS, MODE_STATE and HAPTIC
    // are served, and the handshake works as normal.
    final critical = _g.overrideKind == 2;

    switch (m) {
      case ModeSet():
        if (critical) {
          _server._line('INFO MODE_SET ignored (Critical SOS window)');
        } else if (m.userMode > 2) {
          // Decision #1: mode unchanged, reply with the current state.
          _server._line(
            'INFO MODE_SET invalid mode ${m.userMode}: unchanged, replying MODE_STATE cause=sync',
          );
          _server._emit('mode_set_invalid:${m.userMode}');
          _send(_modeState(Cause.sync));
        } else {
          _g.userMode = m.userMode;
          _server._emit('mode_set:${m.userMode}');
          _send(_modeState(Cause.phone));
          _publishStream();
        }
      case StreamControl():
        if (critical) {
          _server._line('INFO STREAM_CONTROL ignored (Critical SOS window)');
        } else {
          _g.paused = m.paused != 0;
          _g.streamFps = m.fpsMax.clamp(1, 15);
          _g.streamQuality = m.jpegQuality.clamp(0, 63);
          if (_g.streamFps != m.fpsMax || _g.streamQuality != m.jpegQuality) {
            _server._line(
              'INFO STREAM_CONTROL values clamped to fps=${_g.streamFps} q=${_g.streamQuality}',
            );
          }
          _server._emit('stream_control');
          _publishStream(force: true);
        }
      case CaptureRequest():
        if (_s.ignoreCapture) {
          _server._line(
            'INFO CAPTURE_REQUEST ${m.requestId} ignored by scenario ${_s.name} (no FRAME)',
          );
          _server._emit('capture_ignored:${m.requestId}');
        } else if (critical) {
          _server._line('INFO CAPTURE_REQUEST ignored (Critical SOS window)');
        } else if (m.requestId == 0 || m.resolution > 2) {
          _g.badCaptureRequests++;
          _server._line(
            'INFO CAPTURE_REQUEST ignored: invalid requestId/resolution '
            '(${_g.badCaptureRequests} so far)',
          );
        } else {
          final seq = _sendFrame(reason: 2, requestId: m.requestId);
          if (_g.effective != 2) _awaitingFrameDone.add(seq);
          _server._emit('capture:${m.requestId}');
        }
      case FrameDone():
        if (critical) {
          _server._line('INFO FRAME_DONE ignored (Critical SOS window)');
        } else if (_g.effective == 2) {
          _server._line('INFO FRAME_DONE ignored in Full');
        } else if (_burstActive &&
            m.seq == _burstInFlight &&
            _s.dropFrameDone) {
          _server._line(
            'INFO FRAME_DONE ${m.seq} dropped by scenario ${_s.name} (burst waits for the timeout)',
          );
          _server._emit('burst_frame_done_dropped:${m.seq}');
        } else if (_awaitingFrameDone.remove(m.seq)) {
          _server._emit('frame_done:${m.seq}');
          if (_burstActive && m.seq == _burstInFlight) _burstAcked();
        } else {
          _server._line('INFO FRAME_DONE for unknown seq ${m.seq}');
        }
      case SosAck():
        _onSosAck(m.outcome);
      case Haptic():
        // Motors do not exist on the PC; the message is recorded for tests and logged.
        final record = HapticRecord(
          m.side,
          m.pattern,
          m.intensity,
          m.durationMs,
        );
        _server.haptics.add(record);
        _server._emit('haptic:${m.side}:${m.pattern}:${m.intensity}');
        break;
      case HelloAck():
        _server._line('INFO duplicate HELLO_ACK ignored');
      default:
        _server._line('INFO ${MsgType.nameOf(m.type)} not handled');
    }
  }

  // --- Saver burst ---

  /// Console `burst`: the ToF trigger fired for [sides] (left|right|both). Saver only.
  String startBurst(String sides) {
    final mask = switch (sides) {
      'left' => 2,
      'right' => 4,
      'both' => 6,
      _ => -1,
    };
    if (mask < 0) return 'usage: burst [left|right|both]';
    return _beginBurst(mask);
  }

  /// [mask]: sides that triggered (left 2, right 4), also the FRAME `flags` bits.
  String _beginBurst(int mask) {
    if (_g.overrideKind == 2) return 'burst refused: Critical';
    if (_g.effective != 1) {
      return 'burst refused: effective mode is ${_g.effective}, not Saver';
    }
    if (_burstActive) return 'burst already active';
    _burstActive = true;
    _burstSent = 0;
    _burstSides = mask;
    _burstEndMs = _server.deviceMs + _s.burstDurationMs;
    _burstRecord = BurstRecord(_server.deviceMs, mask);
    _server.bursts.add(_burstRecord!);
    _server._emit('burst_start');
    _server._line(
      'INFO Saver burst start: <= ${_s.burstFrames} frames in ${_s.burstDurationMs} ms',
    );
    _burstSend();
    return 'burst started';
  }

  void _burstSend() {
    _burstNextTimer = null;
    if (!_burstActive || _closed) return;
    if (_burstSent >= _s.burstFrames) return _endBurst('frame budget spent');
    if (_server.deviceMs >= _burstEndMs) return _endBurst('time spent');
    final first = _burstSent == 0;
    final seq = _sendFrame(
      reason: 0,
      flags: (first ? 1 : 0) | _burstSides,
      tofLeftMm: _g.tofLeftMm,
      tofRightMm: _g.tofRightMm,
    );
    _burstSent++;
    _burstRecord?.frames = _burstSent;
    _burstLastSendMs = _server.deviceMs;
    _burstInFlight = seq;
    _awaitingFrameDone.add(seq);
    _server._emit('burst_frame:$seq');
    _burstAckTimer?.cancel();
    _burstAckTimer = Timer(Duration(milliseconds: _s.burstAckTimeoutMs), () {
      if (!_burstActive || _burstInFlight != seq) return;
      _awaitingFrameDone.remove(seq);
      _burstInFlight = null;
      _server._line(
        'INFO burst frame $seq: no FRAME_DONE within ${_s.burstAckTimeoutMs} ms',
      );
      _server._emit('burst_ack_timeout:$seq');
      _burstScheduleNext(0);
    });
  }

  void _burstAcked() {
    _burstAckTimer?.cancel();
    _burstInFlight = null;
    _burstScheduleNext(_s.frameDoneDelayMs);
  }

  /// Next frame at max(last send + burstIntervalMs, now + [delayMs]).
  void _burstScheduleNext(int delayMs) {
    final sinceLast = _server.deviceMs - _burstLastSendMs;
    final wait = [
      delayMs,
      _s.burstIntervalMs - sinceLast,
      0,
    ].reduce((a, b) => a > b ? a : b);
    _burstNextTimer?.cancel();
    _burstNextTimer = Timer(Duration(milliseconds: wait), _burstSend);
  }

  void _endBurst(String why, {bool aborted = false}) {
    if (!_burstActive) return;
    _burstActive = false;
    _burstRecord
      ?..endMs = _server.deviceMs
      ..aborted = aborted;
    _burstRecord = null;
    _server.saverTrigger.burstEnded(_server.deviceMs, _burstSides);
    _burstAckTimer?.cancel();
    _burstNextTimer?.cancel();
    _burstAckTimer = null;
    _burstNextTimer = null;
    final inFlight = _burstInFlight;
    if (inFlight != null) _awaitingFrameDone.remove(inFlight);
    _burstInFlight = null;
    _server._line(
      'INFO Saver burst ${aborted ? 'aborted' : 'end'}: $why ($_burstSent frames)',
    );
    _server._emit(
      aborted ? 'burst_aborted:$_burstSent' : 'burst_end:$_burstSent',
    );
  }

  // --- Streaming ---

  int _sendFrame({
    required int reason,
    int requestId = 0,
    int flags = 0,
    int tofLeftMm = 0xFFFF,
    int tofRightMm = 0xFFFF,
  }) {
    final seq = ++_frameSeq;
    _send(
      Frame(
        seq: seq,
        deviceMs: _server.deviceMs,
        tofLeftMm: _g.userMode == 0 ? 0xFFFF : tofLeftMm,
        tofRightMm: _g.userMode == 0 ? 0xFFFF : tofRightMm,
        width: sampleJpegWidth,
        height: sampleJpegHeight,
        reason: reason,
        flags: flags,
        requestId: requestId,
        jpeg: sampleJpeg,
      ),
    );
    return seq;
  }

  /// Sends STREAM_STATE on Full entry/exit (and when forced, e.g. as reply to
  /// STREAM_CONTROL) and (re)starts or stops the frame timer.
  void _publishStream({bool force = false}) {
    if (_burstActive && (_g.effective != 1 || _g.overrideKind == 2)) {
      _endBurst('mode changed to ${_g.effective}', aborted: true);
    }
    final active = _g.streamActive;
    final changed =
        active != _publishedActive ||
        (active &&
            (_g.streamFps != _publishedFps ||
                _g.streamQuality != _publishedQuality));

    // Decision D7: in the Critical window only STATUS, MODE_STATE, TOF and SOS_EVENT go out.
    if ((force || changed) && _g.overrideKind != 2) _send(_streamState());

    if (changed || (active && _streamTimer == null)) {
      _streamTimer?.cancel();
      _streamTimer = null;
      if (active) {
        _streamTimer = Timer.periodic(
          Duration(microseconds: 1000000 ~/ _g.streamFps),
          (_) => _sendFrame(reason: 1),
        );
      }
    }

    _publishedActive = active;
    _publishedFps = _g.streamFps;
    _publishedQuality = _g.streamQuality;
  }

  // --- Console actions ---

  /// Sends one message that violates the spec and logs exactly what went out.
  /// The connection stays open on both sides.
  String sendMalformed(String kind, String? hexArg) {
    if (_muted) return 'half-open: nothing is sent';
    final Object payload;
    switch (kind) {
      case 'short': // TOF needs 9 bytes
        payload = Uint8List.fromList([MsgType.tof, 0, 0]);
      case 'badlen': // FRAME header needs 21 bytes
        payload = Uint8List.fromList([
          MsgType.frame,
          1,
          0,
          0,
          0,
          2,
          0,
          0,
          0,
          0xff,
          0xff,
        ]);
      case 'unknown':
        payload = Uint8List.fromList([0x7f, 1, 2, 3, 4]);
      case 'empty':
        payload = Uint8List(0);
      case 'text':
        payload = 'hello';
      case 'hex':
        if (hexArg == null ||
            hexArg.length.isOdd ||
            !RegExp(r'^[0-9a-fA-F]+$').hasMatch(hexArg)) {
          return 'usage: malformed hex <even-length hex string>';
        }
        payload = fromHex(hexArg);
      default:
        return 'unknown malformed kind "$kind"; use short|unknown|badlen|empty|text|hex HEX';
    }
    final shown = payload is Uint8List
        ? 'hex=${hex(payload)} len=${payload.length}'
        : 'text frame "$payload"';
    _server._line('MAL  $kind $shown');
    _server._emit('malformed:$kind');
    if (payload is Uint8List) {
      _socket.add(payload);
    } else {
      _socket.add(payload as String);
    }
    return 'sent malformed $kind';
  }

  /// Decision #11: STATUS + MODE_STATE(override=2) are already sent; SoftAP off after the
  /// fixed delay (300 ms).
  void scheduleCriticalDrop() {
    if (_closed) return;
    final delay = _s.criticalDropDelayMs;
    _scriptTimers.add(
      Timer(Duration(milliseconds: delay), () {
        if (_g.overrideKind != 2) return; // recovered within the delay
        _server._apOff(
          'Critical: SoftAP off, closing with ${_s.dropCloseCode} '
          '($delay ms after the notification)',
        );
      }),
    );
  }

  String emitButton(int button, int gesture) {
    if (_g.overrideKind == 2) {
      return 'Critical: a press only opens the SOS window and is not reported as a gesture (spec §5); use "sos"';
    }
    _send(
      ButtonEvent(button: button, gesture: gesture, deviceMs: _server.deviceMs),
    );
    if (gesture == 2) {
      // Decision #4: triple cycles the user mode Home>Saver>Full>Home, also in LowBattery
      // (effective stays capped to Saver, override=1). Ignored in Critical (above).
      _g.userMode = (_g.userMode + 1) % 3;
      _send(_modeState(Cause.button));
      _publishStream();
    }
    return 'sent BUTTON_EVENT';
  }

  /// Starts (or restarts after a reconnect) the retransmission: attempt 1, budget
  /// sosMaxAttempts. The SOS itself is owned by the server.
  void runSos() {
    _sosTimer?.cancel();
    _sosAttempt = 0;
    _sosTimer = Timer.periodic(
      Duration(milliseconds: _s.sosIntervalMs),
      (_) => _sosTick(),
    );
    _sosTick();
  }

  void stopSos() {
    _sosTimer?.cancel();
    _sosTimer = null;
  }

  void _sosTick() {
    if (_sosAttempt >= _s.sosMaxAttempts) {
      // Decision Q10 / D2: the budget is PER CONNECTION. Spent on a connection (stable, or the
      // new one after a resume): failed haptic, back to normal, nothing stays pending.
      stopSos();
      _server._emit('sos_budget_spent');
      _server._sosGiveUp(
        '$_sosAttempt attempts without SOS_ACK on this connection',
      );
      return;
    }
    _sosAttempt++;
    _server._sosEventSent = true;
    _send(SosEvent(attempt: _sosAttempt, deviceMs: _server.deviceMs));
  }

  void _onSosAck(int outcome) {
    if (_s.ignoreSosAck) {
      _server._line('INFO SOS_ACK ignored by scenario ${_s.name}');
      _server._emit('sos_ack_ignored');
      return;
    }
    if (!_server._sosActive) {
      _server._line('INFO SOS_ACK without an active SOS (ignored)');
      return;
    }
    const names = [
      'call placed',
      'awaiting user confirmation',
      'failed / no verified contact',
    ];
    _server._line(
      'INFO SOS acknowledged: ${outcome < 3 ? names[outcome] : 'outcome $outcome'} '
      '(glasses would play the matching haptic pattern)',
    );
    _server._emit('sos_acked:$outcome');
    _server._sosFinished();
  }

  /// Decision #16: STATUS at once only when the flags change; a plain percentage change waits
  /// for the periodic 5 s STATUS. MODE_STATE (cause=3) whenever the override or the effective
  /// mode changed (D1: Low in Home/Saver changes neither).
  void onBatteryChanged({
    required bool flagsChanged,
    required bool modeChanged,
  }) {
    if (flagsChanged) _send(_status());
    if (modeChanged) _send(_modeState(Cause.override));
    _publishStream();
  }

  // --- Lifecycle ---

  void _onDone() {
    if (_closed) return;
    // dart:io closed the socket itself (no close frame from the phone, still "open"): that is
    // the ping timeout, sent to the phone as close code 1001.
    if (_socket.readyState == WebSocket.open) {
      _server._line(
        'INFO no pong within ${_s.pingIntervalMs} ms after a ping: '
        'closed with ${_socket.closeCode ?? 1001} (idle)',
      );
      _server._emit('idle_timeout');
    } else {
      _server._line('INFO client disconnected');
    }
    _server._emit('disconnected');
    dispose();
  }

  /// `reason` is only valid together with a `code` (dart:io rule).
  void close(int? code, String? reason) {
    if (_closed) return;
    dispose();
    _sub?.resume(); // a silent session may have paused reading
    unawaited(
      _socket
          .close(code, code == null ? null : reason)
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  void dispose() {
    if (!_closed && _sosTimer != null) {
      _server._line(
        'INFO SOS stays pending across the disconnect (attempt $_sosAttempt sent)',
      );
    }
    _closed = true;
    // Spec: the in-flight state is cleared on reconnect; a burst does not survive a drop.
    if (_burstActive) _endBurst('connection lost', aborted: true);
    _helloTimer?.cancel();
    _ackTimer?.cancel();
    _statusTimer?.cancel();
    _streamTimer?.cancel();
    _sosTimer?.cancel();
    _sosTimer = null;
    _tofTimer?.cancel();
    for (final t in _scriptTimers) {
      t.cancel();
    }
    _scriptTimers.clear();
  }
}
