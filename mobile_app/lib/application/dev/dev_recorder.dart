import 'button_log.dart';
import 'dev_monitor.dart';
import 'session_csv.dart';
import '../../domain/entities/distance_reading.dart';

/// Session recording: one CSV row per [sample] while [recording]. Button events that arrive
/// between two samples are joined into the next row ("single_right+double_left").
class DevRecorder {
  SessionCsv? _csv;
  DateTime? _startedAt;
  final List<String> _pendingButtons = [];

  bool get recording => _csv != null && _startedAt != null;
  int get rows => _csv?.rows ?? 0;
  bool get full => _csv?.full ?? false;

  /// CSV text of the current (or last stopped) session; empty header-only before any start.
  String get text => (_csv ?? _lastStopped)?.text ?? '';
  SessionCsv? _lastStopped;

  void start(DateTime now) {
    _csv = SessionCsv();
    _startedAt = now;
    _pendingButtons.clear();
  }

  void stop() {
    _lastStopped = _csv;
    _csv = null;
    _startedAt = null;
  }

  void noteButton(ButtonLogEntry entry) {
    if (!recording) return;

    final side = entry.side == null ? '' : '_${entry.side!.name}';

    _pendingButtons.add('${entry.kind.name}$side');
  }

  void sample(DevSnapshot s) {
    final csv = _csv;
    final started = _startedAt;

    if (csv == null || started == null) return;

    String? status(RangeStatus? v) => v?.name;

    final added = csv.addRow(
      elapsedSeconds: s.at.difference(started).inMilliseconds / 1000.0,
      tofAMeters: s.tofA.valid ? s.tofA.meters : null,
      tofAStatus: s.tofA.stale ? 'stale' : status(s.tofA.status),
      tofBMeters: s.tofB.valid ? s.tofB.meters : null,
      tofBStatus: s.tofB.stale ? 'stale' : status(s.tofB.status),
      frameFps: s.frameFps,
      detectFps: s.detectFps,
      chipTempC: s.chipTempC,
      thermalLevel: s.thermalLevel?.name,
      button: _pendingButtons.isEmpty ? null : _pendingButtons.join('+'),
    );

    if (added) _pendingButtons.clear();
  }
}
