import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'codec.dart';
import 'sample_jpeg.dart';
import 'scenario.dart';

typedef LogSink = void Function(String line);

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
  b <single|double|triple> [left|right]   emit BUTTON_EVENT (triple also cycles the mode)
                                          'short' = single; a 5 s hold is not a gesture: use 'sos'
  sos                                     emit SOS_EVENT, retransmit until SOS_ACK (max 10)
  tof <mm|none|invalid> [left|right|both]  set the distance the sides report (none = out of range,
                                          0xFFFF; invalid = status 2, 0xFFFF)
  malformed <short|unknown|badlen|empty|text|hex HEX>
                                          send one spec-violating message (logged), connection stays up
  wake                                    button press while Critical with the AP off: reopen the AP
                                          (SOS window); only with a criticalDropDelayMs scenario
  battery <0-100>                         set battery % (Low <15, Critical <5, with hysteresis)
  status                                  print mode, battery, stream and SOS state
  help                                    this list
  quit                                    stop the mock''';

/// State that belongs to the glasses, not to one connection (survives reconnects).
class GlassesState {
  int userMode;
  int battery = 80;

  /// 0 none, 1 lowBattery, 2 critical.
  int overrideKind = 0;
  bool paused = false;
  int streamFps;
  int streamQuality;
  bool everConnected = false;

  /// TOF per side: mm (0xFFFF = no reading) and status (0 valid, 1 out of range, 2 invalid).
  int tofLeftMm;
  int tofRightMm;
  late int tofLeftStatus = tofLeftMm == 0xFFFF ? 1 : 0;
  late int tofRightStatus = tofRightMm == 0xFFFF ? 1 : 0;

  GlassesState(Scenario s)
      : tofLeftMm = s.initialTofMm,
        tofRightMm = s.initialTofMm,
        userMode = s.initialMode,
        streamFps = s.streamFpsMax,
        streamQuality = s.streamQuality;

  /// Spec §4: Critical => camera off (placeholder: reported as Home, the spec does not say);
  /// LowBattery caps Full to Saver.
  int get effective {
    if (overrideKind == 2) return 0;
    if (overrideKind == 1 && userMode == 2) return 1;
    return userMode;
  }

  bool get streamActive => effective == 2 && !paused;

  /// Applies the spec §4 thresholds: Low enters <15 and exits >=18, Critical enters <5
  /// and exits >=8 (then Low until >=18). Returns true if the override changed.
  bool setBattery(int pct) {
    battery = pct;
    final int next;
    if (pct < 5) {
      next = 2;
    } else if (overrideKind == 2) {
      next = pct >= 8 ? (pct >= 18 ? 0 : 1) : 2;
    } else if (overrideKind == 1) {
      next = pct >= 18 ? 0 : 1;
    } else {
      next = pct < 15 ? 1 : 0;
    }
    final changed = next != overrideKind;
    overrideKind = next;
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

  final StreamController<String> _events = StreamController<String>.broadcast();

  /// Coarse events for tests: handshake_ok, mismatch, ack_timeout, disconnected,
  /// mode_set:N, stream_control, capture:ID, frame_done:SEQ, sos_acked:N, sos_gave_up,
  /// sos_ack_ignored, dropped, refused, silent, capture_ignored:ID, critical_drop, wake,
  /// malformed:KIND.
  Stream<String> get events => _events.stream;

  MockServer({
    required this.scenario,
    this.port = 8765,
    this.path = '/ws',
    LogSink? log,
    DateTime Function()? clock,
  })  : _log = log ?? print,
        _clock = clock ?? DateTime.now,
        state = GlassesState(scenario);

  int get boundPort => _http!.port;

  /// Milliseconds since start (wraps like a u32).
  int get deviceMs => _uptime.elapsedMilliseconds & 0xffffffff;

  Future<void> start() async {
    final http = await HttpServer.bind(InternetAddress.anyIPv4, port);
    _http = http;
    http.listen(_onRequest, onError: (Object e) => _line('ERR  server: $e'));
  }

  Future<void> stop() async {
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
      case 'malformed':
        if (session == null) return 'no client connected (handshake not complete)';
        if (parts.length < 2) return 'usage: malformed <short|unknown|badlen|empty|text|hex HEX>';
        return session.sendMalformed(parts[1], parts.length > 2 ? parts[2] : null);
      case 'status':
        return 'mode user=${state.userMode} effective=${state.effective} override=${state.overrideKind}, '
            'battery=${state.battery}%, stream active=${state.streamActive} '
            'fps=${state.streamFps} q=${state.streamQuality}, '
            'client=${session != null ? 'connected' : 'none'}, SOS=${session?.sosState ?? '-'}, '
            'AP=${_apOn ? 'on' : 'off'}, tof L=${state.tofLeftMm} R=${state.tofRightMm}';
      case 'b':
        if (parts.length < 2) return 'usage: b <single|double|triple> [left|right]';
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
        if (state.overrideKind == 2 && !_apOn) return _wake();
        if (session == null) return 'no client connected (handshake not complete)';
        return session.emitButton(button, gesture);
      case 'sos':
        if (session == null) return 'no client connected (handshake not complete)';
        return session.startSos();
      case 'battery':
        final pct = parts.length > 1 ? int.tryParse(parts[1]) : null;
        if (pct == null || pct < 0 || pct > 100) return 'usage: battery <0-100>';
        final before = state.overrideKind;
        final changed = state.setBattery(pct);
        session?.onBatteryChanged(changed);
        if (scenario.criticalDropDelayMs != null) {
          if (before != 2 && state.overrideKind == 2) {
            _apOn = false; // spec: SoftAP off at once
            _emit('critical_drop');
            session?.scheduleCriticalDrop();
          } else if (before == 2 && state.overrideKind != 2) {
            _apOn = true; // assumption: leaving Critical brings the AP back
          }
        }
        return 'battery=$pct% override=${state.overrideKind}'
            '${session == null ? ' (no client: applied to state only)' : ''}';
      default:
        return 'unknown command "$name"; type help';
    }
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

  String _wake() {
    if (state.overrideKind != 2 || _apOn) {
      return 'nothing to wake (AP is ${_apOn ? 'on' : 'off'}, override=${state.overrideKind})';
    }
    _apOn = true;
    _emit('wake');
    _line('INFO button press: AP on, Critical SOS window open');
    return 'AP on: SOS window open';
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

    if (!_apOn || deviceMs < _refuseUntilMs) {
      _line('INFO connection refused (${_apOn ? 'down after drop' : 'AP off'})');
      _emit('refused');
      request.response.statusCode = HttpStatus.serviceUnavailable;
      await request.response.close();
      return;
    }

    final socket = await WebSocketTransformer.upgrade(request);
    final previous = _current;
    final session =
        _Session(this, socket, request.connectionInfo?.remoteAddress.address);
    _current = session;

    if (previous != null) {
      _line('INFO new client replaces the old one');
      previous.close(1000, 'replaced');
    }

    session.begin();
  }

  void _line(String text) => _log('${_clock().toIso8601String()} $text');

  void _out(Message m, Uint8List bytes) {
    if (m is Tof) return; // 20 Hz x 2 would drown the log
    _line(
        'OUT  ${MsgType.nameOf(m.type).padRight(15)} requestId=${requestIdOf(bytes) ?? '-'} len=${bytes.length}');
  }

  void _in(Uint8List bytes) => _line(
      'IN   ${(bytes.isEmpty ? 'EMPTY' : MsgType.nameOf(bytes[0])).padRight(15)} requestId=${requestIdOf(bytes) ?? '-'} len=${bytes.length}');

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

  bool _publishedActive = false;
  int _publishedFps = 0;
  int _publishedQuality = 0;

  int _sosAttempt = 0;

  _Session(this._server, this._socket, this._peer);

  Scenario get _s => _server.scenario;
  GlassesState get _g => _server.state;

  bool get ready => _handshaken && !_closed;

  String get sosState =>
      _sosTimer != null ? 'active (attempt $_sosAttempt)' : 'idle';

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
    _send(Hello(
      protocolVersion: _s.helloProtocolVersion,
      minCompatible: _s.helloMinCompatible,
      caps: _s.caps,
      firmware: _s.firmware,
    ));
    // Spec §3: no HELLO_ACK within 3 s -> glasses close the socket.
    _ackTimer = Timer(Duration(milliseconds: _s.ackTimeoutMs), () {
      _server._line('INFO no HELLO_ACK within ${_s.ackTimeoutMs} ms, closing');
      _server._emit('ack_timeout');
      close(null, null);
    });
  }

  void _send(Message m) {
    if (_closed) return;
    final bytes = encode(m);
    _server._out(m, bytes);
    _socket.add(bytes);
  }

  void _sendTof() {
    _send(Tof(
        side: 0,
        status: _g.tofLeftStatus,
        mm: _g.tofLeftMm,
        deviceMs: _server.deviceMs));
    _send(Tof(
        side: 1,
        status: _g.tofRightStatus,
        mm: _g.tofRightMm,
        deviceMs: _server.deviceMs));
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
    var flags = 0x30;
    if (_g.overrideKind == 1) flags |= 0x02;
    if (_g.overrideKind == 2) flags |= 0x04;
    if (_g.overrideKind != 2) flags |= 0x08;
    return Status(
      batteryPct: _g.battery,
      flags: flags,
      rssiDbm: -50,
      // Arbitrary linear mapping 3300..4200 mV; the spec only defines the field.
      batteryMv: 3300 + _g.battery * 9,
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
            'INFO dropped ${MsgType.nameOf(message.type)} before handshake');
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
          'INFO handshake rejected (status=${ack.status}, compatible=$compatible), closing $mismatchCloseCode');
      _server._emit('mismatch');
      close(mismatchCloseCode, mismatchCloseReason);
      return;
    }

    _handshaken = true;
    _server._emit('handshake_ok');
    _server._line('INFO handshake complete');

    if (_s.silent) {
      // Nothing is sent from here on: no MODE_STATE, STATUS, STREAM_STATE or TOF.
      _g.everConnected = true;
      _server._line('INFO silent scenario: sending nothing after the handshake'
          '${_s.stopPongs ? ' (and not reading, so no pongs)' : ''}');
      _server._emit('silent');
      if (_s.stopPongs) _sub?.pause();
      return;
    }

    // Spec §3: MODE_STATE (boot on first session, sync afterwards), then STATUS, STREAM_STATE.
    _send(_modeState(_g.everConnected ? Cause.sync : Cause.boot));
    _g.everConnected = true;
    _send(_status());
    _publishStream(force: true);

    if (_s.statusIntervalMs > 0) {
      _statusTimer = Timer.periodic(
        Duration(milliseconds: _s.statusIntervalMs),
        (_) => _send(_status()),
      );
    }

    if (_s.tofIntervalMs > 0) {
      _tofTimer = Timer.periodic(
          Duration(milliseconds: _s.tofIntervalMs), (_) => _sendTof());
    }

    final dropAfter = _s.dropAfterMs;
    if (dropAfter != null && _server._dropsDone < _s.dropCount) {
      _scriptTimers.add(Timer(Duration(milliseconds: dropAfter), () {
        _server._dropsDone++;
        _server._refuseUntilMs = _server.deviceMs + _s.downMs;
        _server._emit('dropped');
        _server._line(
            'INFO scripted drop #${_server._dropsDone}: closing with ${_s.dropCloseCode}, '
            'refusing connections for ${_s.downMs} ms');
        close(_s.dropCloseCode, 'drop');
      }));
    }

    for (final step in _s.script) {
      _scriptTimers.add(Timer(Duration(milliseconds: step.atMs), () {
        final reply = _server.runCommand(step.command);
        _server._line('CMD  ${step.command} -> $reply');
      }));
    }
  }

  void _onMessage(Message m) {
    // Critical SOS window (spec §4): MODE_SET and CAPTURE_REQUEST are ignored (no reply, no
    // frame); only SOS, STATUS, MODE_STATE and HAPTIC are served. STREAM_CONTROL is not served
    // either (no stream exists).
    final critical = _g.overrideKind == 2;

    switch (m) {
      case ModeSet():
        if (critical) {
          _server._line('INFO MODE_SET ignored (Critical SOS window)');
        } else if (m.userMode > 2) {
          _server._line('INFO MODE_SET ignored: invalid mode ${m.userMode}');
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
                'INFO STREAM_CONTROL values clamped to fps=${_g.streamFps} q=${_g.streamQuality}');
          }
          _server._emit('stream_control');
          _publishStream(force: true);
        }
      case CaptureRequest():
        if (_s.ignoreCapture) {
          _server._line(
              'INFO CAPTURE_REQUEST ${m.requestId} ignored by scenario ${_s.name} (no FRAME)');
          _server._emit('capture_ignored:${m.requestId}');
        } else if (critical) {
          _server._line('INFO CAPTURE_REQUEST ignored (Critical SOS window)');
        } else if (m.requestId == 0 || m.resolution > 2) {
          _server._line(
              'INFO CAPTURE_REQUEST ignored: invalid requestId/resolution');
        } else {
          final seq = _sendFrame(reason: 2, requestId: m.requestId);
          if (_g.effective != 2) _awaitingFrameDone.add(seq);
          _server._emit('capture:${m.requestId}');
        }
      case FrameDone():
        if (_g.effective == 2) {
          _server._line('INFO FRAME_DONE ignored in Full');
        } else if (_awaitingFrameDone.remove(m.seq)) {
          _server._emit('frame_done:${m.seq}');
        } else {
          _server._line('INFO FRAME_DONE for unknown seq ${m.seq}');
        }
      case SosAck():
        _onSosAck(m.outcome);
      case Haptic():
        // Motors do not exist on the PC; the message is only logged.
        break;
      case HelloAck():
        _server._line('INFO duplicate HELLO_ACK ignored');
      default:
        _server._line('INFO ${MsgType.nameOf(m.type)} not handled');
    }
  }

  // --- Streaming ---

  int _sendFrame({required int reason, int requestId = 0}) {
    final seq = ++_frameSeq;
    _send(Frame(
      seq: seq,
      deviceMs: _server.deviceMs,
      width: sampleJpegWidth,
      height: sampleJpegHeight,
      reason: reason,
      requestId: requestId,
      jpeg: sampleJpeg,
    ));
    return seq;
  }

  /// Sends STREAM_STATE on Full entry/exit (and when forced, e.g. as reply to
  /// STREAM_CONTROL) and (re)starts or stops the frame timer.
  void _publishStream({bool force = false}) {
    final active = _g.streamActive;
    final changed = active != _publishedActive ||
        (active &&
            (_g.streamFps != _publishedFps ||
                _g.streamQuality != _publishedQuality));

    if (force || changed) _send(_streamState());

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
    final Object payload;
    switch (kind) {
      case 'short': // TOF needs 9 bytes
        payload = Uint8List.fromList([MsgType.tof, 0, 0]);
      case 'badlen': // FRAME header needs 21 bytes
        payload = Uint8List.fromList(
            [MsgType.frame, 1, 0, 0, 0, 2, 0, 0, 0, 0xff, 0xff]);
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

  void scheduleCriticalDrop() {
    final delay = _s.criticalDropDelayMs;
    if (delay == null || _closed) return;
    _scriptTimers.add(Timer(Duration(milliseconds: delay), () {
      _server._line(
          'INFO Critical: SoftAP off, closing with ${_s.dropCloseCode} ($delay ms after the notification)');
      close(_s.dropCloseCode, 'critical');
    }));
  }

  String emitButton(int button, int gesture) {
    if (_g.overrideKind == 2) {
      return 'Critical: a press only opens the SOS window and is not reported as a gesture (spec §5); use "sos"';
    }
    _send(ButtonEvent(
        button: button, gesture: gesture, deviceMs: _server.deviceMs));
    if (gesture == 2) {
      // Spec: triple is also acted on by the firmware (mode cycle). Order Home>Saver>Full>Home
      // is an assumption: the spec does not give it.
      _g.userMode = (_g.userMode + 1) % 3;
      _send(_modeState(Cause.button));
      _publishStream();
    }
    return 'sent BUTTON_EVENT';
  }

  String startSos() {
    if (_sosTimer != null) return 'SOS already active';
    _sosAttempt = 0;
    _sosTimer = Timer.periodic(
      Duration(milliseconds: _s.sosIntervalMs),
      (_) => _sosTick(),
    );
    _sosTick();
    return 'SOS started';
  }

  void _sosTick() {
    if (_sosAttempt >= _s.sosMaxAttempts) {
      _server._line(
          'INFO SOS: no accepted SOS_ACK after $_sosAttempt attempts, giving up');
      _server._emit('sos_gave_up');
      _sosTimer?.cancel();
      _sosTimer = null;
      return;
    }
    _sosAttempt++;
    _send(SosEvent(attempt: _sosAttempt, deviceMs: _server.deviceMs));
  }

  void _onSosAck(int outcome) {
    if (_s.ignoreSosAck) {
      _server._line('INFO SOS_ACK ignored by scenario ${_s.name}');
      _server._emit('sos_ack_ignored');
      return;
    }
    if (_sosTimer == null) {
      _server._line('INFO SOS_ACK without an active SOS');
      return;
    }
    _sosTimer?.cancel();
    _sosTimer = null;
    const names = [
      'call placed',
      'awaiting user confirmation',
      'failed / no verified contact'
    ];
    _server._line(
        'INFO SOS acknowledged: ${outcome < 3 ? names[outcome] : 'outcome $outcome'} '
        '(glasses would play the matching haptic pattern)');
    _server._emit('sos_acked:$outcome');
  }

  void onBatteryChanged(bool overrideChanged) {
    // Spec: STATUS immediately when flags change; sent on every manual change for visibility.
    _send(_status());
    if (overrideChanged) {
      _send(_modeState(Cause.override));
      _publishStream();
    }
  }

  // --- Lifecycle ---

  void _onDone() {
    if (_closed) return;
    _server._line('INFO client disconnected');
    _server._emit('disconnected');
    dispose();
  }

  /// `reason` is only valid together with a `code` (dart:io rule).
  void close(int? code, String? reason) {
    if (_closed) return;
    dispose();
    _sub?.resume(); // a silent session may have paused reading
    unawaited(_socket
        .close(code, code == null ? null : reason)
        .then<void>((_) {}, onError: (Object _) {}));
  }

  void dispose() {
    _closed = true;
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
