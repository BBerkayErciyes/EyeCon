import 'dart:async';

import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/dev_feed.dart';
import '../../domain/entities/device_events.dart';
import '../../domain/entities/thermal_level.dart';
import '../../domain/ports/device_ports.dart';
import '../diagnostics/diagnostics.dart';
import 'button_log.dart';
import 'fps_meter.dart';
import 'tof_tracker.dart';

class DevSnapshot {
  final DateTime at;
  final String sourceLabel;
  final bool isMock;
  final ToFView tofA;
  final ToFView tofB;
  final double? frameFps;
  final double? detectFps;
  final int framesReceived;
  final CameraFrame? lastFrame;
  final DeviceStatus? status;
  final DeviceConnectionState? connection;
  final DevLinkInfo? link;
  final List<ButtonLogEntry> buttons;
  final Map<ButtonSide, int> buttonCountsBySide;
  final Map<ButtonKind, int> buttonCountsByKind;

  const DevSnapshot({
    required this.at,
    required this.sourceLabel,
    required this.isMock,
    required this.tofA,
    required this.tofB,
    required this.frameFps,
    required this.detectFps,
    required this.framesReceived,
    required this.lastFrame,
    required this.status,
    required this.connection,
    required this.link,
    required this.buttons,
    required this.buttonCountsBySide,
    required this.buttonCountsByKind,
  });

  int? get chipTempC => status?.chipTempC;
  ThermalLevel? get thermalLevel => status?.thermalLevel;
}

/// Subscribes to a [DevFeed] and keeps the small amount of state the screen needs. It owns no
/// sockets and sends nothing; the screen polls [snapshot] on a timer (throttled rebuilds).
/// Frames are held in memory only (never written anywhere).
class DevMonitor {
  final DevFeed feed;
  final DateTime Function() _clock;
  final DiagnosticsLog? _log;

  final ToFTracker _a = ToFTracker(kTofASide);
  final ToFTracker _b = ToFTracker(kTofBSide);
  final FpsMeter _frameFps = FpsMeter();
  final FpsMeter _detectFps = FpsMeter();
  final ButtonLog _buttons = ButtonLog();
  final StreamController<ButtonLogEntry> _buttonEntries =
      StreamController<ButtonLogEntry>.broadcast();
  final List<StreamSubscription<dynamic>> _subs = [];

  CameraFrame? _lastFrame;
  DeviceStatus? _status;

  DevMonitor({
    required this.feed,
    DateTime Function()? clock,
    DiagnosticsLog? log,
  }) : _clock = clock ?? DateTime.now,
       _log = log {
    _subs.addAll([
      feed.readings.listen((r) {
        _a.update(r);
        _b.update(r);
      }),
      feed.frames.listen((f) {
        _frameFps.record(_clock());
        _lastFrame = f;
      }),
      feed.detections.listen((_) => _detectFps.record(_clock())),
      feed.buttons.listen((e) {
        _buttons.addButton(e);
        _announce(_buttons.entries.first);
      }),
      feed.sosEvents.listen((e) {
        _buttons.addSos(e);
        _announce(_buttons.entries.first);
      }),
      feed.statuses.listen((s) => _status = s),
    ]);

    // A STATUS describes the connection it arrived on: telemetry and the CSV must
    // not repeat it after the link is lost.
    final connectionStates = feed.connectionStates;

    if (connectionStates != null) {
      _subs.add(
        connectionStates.listen((state) {
          if (state != DeviceConnectionState.connected) _status = null;
        }),
      );
    }
  }

  /// Emits every new button-log entry (the session recorder joins them into CSV rows).
  Stream<ButtonLogEntry> get buttonEntries => _buttonEntries.stream;

  void _announce(ButtonLogEntry entry) {
    _buttonEntries.add(entry);

    final side = entry.side == null ? '' : ' ${entry.side!.name}';

    _log?.add('dev', 'BUTTON ${entry.kind.name}$side');
  }

  DevSnapshot snapshot() {
    final now = _clock();

    return DevSnapshot(
      at: now,
      sourceLabel: feed.label,
      isMock: feed.isMock,
      tofA: _a.view(now),
      tofB: _b.view(now),
      frameFps: _frameFps.fps(now),
      detectFps: _detectFps.fps(now),
      framesReceived: _frameFps.total,
      lastFrame: _lastFrame,
      status: _status,
      connection: feed.connection(),
      link: feed.linkInfo(),
      buttons: _buttons.entries,
      buttonCountsBySide: {
        for (final s in ButtonSide.values) s: _buttons.countOfSide(s),
      },
      buttonCountsByKind: {
        for (final k in ButtonKind.values) k: _buttons.countOfKind(k),
      },
    );
  }

  Future<void> dispose() async {
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
    await _buttonEntries.close();
    _lastFrame = null;
  }
}
