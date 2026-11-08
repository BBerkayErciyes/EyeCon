import 'dart:async';

import '../../data/device/device_protocol_v2.dart';
import '../../data/device/websocket_client_link.dart';
import '../../domain/entities/distance_reading.dart';
import '../../domain/ports/device_ports.dart';
import '../capture/capture_frame.dart';
import '../sos/sos_controller.dart';

/// One line of the developer event log.
class DiagnosticsEntry {
  final DateTime at;
  final String kind;
  final String text;

  const DiagnosticsEntry(this.at, this.kind, this.text);
}

/// Bounded ring buffer (default 300 entries). Timestamps come from the injected
/// clock; nothing here calls `DateTime.now()`.
///
/// Only protocol/state transitions are written. The frame and ToF streams (hot
/// path) are counted in [DiagnosticsCounters], never logged line by line.
class DiagnosticsLog {
  static const int defaultCapacity = 300;

  final DateTime Function() _clock;
  final int capacity;
  final List<DiagnosticsEntry> _entries = [];

  DiagnosticsLog({required DateTime Function() clock, int? capacity})
    : _clock = clock,
      capacity = capacity ?? defaultCapacity;

  List<DiagnosticsEntry> get entries => List.unmodifiable(_entries);

  void add(String kind, String text) {
    _entries.add(DiagnosticsEntry(_clock(), kind, redactDiagnostics(text)));

    if (_entries.length > capacity) {
      _entries.removeRange(0, _entries.length - capacity);
    }
  }

  void clear() => _entries.clear();

  /// Redacted plain text for the clipboard.
  String export() => [
    for (final e in _entries) '${_time(e.at)} [${e.kind}] ${e.text}',
  ].join('\n');

  static String _time(DateTime at) {
    String two(int v) => v.toString().padLeft(2, '0');

    return '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
  }
}

final RegExp _phonePattern = RegExp(r'\+?\d[\d\s()\-]{6,}\d');
final RegExp _secretPattern = RegExp(
  r'(parola|password|passphrase|psk|şifre)\s*[:=]\s*\S+',
  caseSensitive: false,
);

/// Removes phone-number-like and password-like patterns. Applied on every write
/// and again on export.
String redactDiagnostics(String text) => text
    .replaceAllMapped(_secretPattern, (m) => '${m[1]}=[gizli]')
    .replaceAll(_phonePattern, '[numara]');

/// Counters for the hot paths (frames, ToF). Plain ints; no allocation per event.
class DiagnosticsCounters {
  int framesReceived = 0;
  int tofReceived = 0;
  int statusReceived = 0;
  int captureOk = 0;
  int captureTimeouts = 0;
  int? lastCaptureMs;
  int? lastTofLeftMm;
  int? lastTofRightMm;
}

/// Read-only copy shown on the developer screen.
class DiagnosticsSnapshot {
  final String connection;
  final String? hostPort;
  final String? ssid;
  final String? protocolVersion;
  final String? firmware;
  final String? lastModeState;
  final String? sos;
  final int framesReceived;
  final int frameDoneSent;
  final int tofReceived;
  final int statusReceived;
  final int unknownMessages;
  final int captureOk;
  final int captureTimeouts;
  final int? lastCaptureMs;
  final int? lastTofLeftMm;
  final int? lastTofRightMm;
  final int? batteryPercent;
  final String? signal;
  final String? mode;
  final String? modelProfile;
  final int? lastInferenceMs;

  const DiagnosticsSnapshot({
    this.connection = 'bilinmiyor',
    this.hostPort,
    this.ssid,
    this.protocolVersion,
    this.firmware,
    this.lastModeState,
    this.sos,
    this.framesReceived = 0,
    this.frameDoneSent = 0,
    this.tofReceived = 0,
    this.statusReceived = 0,
    this.unknownMessages = 0,
    this.captureOk = 0,
    this.captureTimeouts = 0,
    this.lastCaptureMs,
    this.lastTofLeftMm,
    this.lastTofRightMm,
    this.batteryPercent,
    this.signal,
    this.mode,
    this.modelProfile,
    this.lastInferenceMs,
  });

  /// Redacted text: the SSID is masked, no password/number/frame data exists here.
  String export() => redactDiagnostics(
    [
      'Bağlantı: $connection ${hostPort ?? ''}'.trim(),
      'Gözlük ağı: ${ssid == null ? '-' : '[ssid]'}',
      'Protokol: ${protocolVersion ?? '-'} yazılım ${firmware ?? '-'}',
      'Son MODE_STATE: ${lastModeState ?? '-'}',
      'Pil: ${batteryPercent ?? '-'} sinyal: ${signal ?? '-'}',
      'Mod: ${mode ?? '-'} model: ${modelProfile ?? '-'}',
      'SOS: ${sos ?? '-'}',
      'Kare: $framesReceived FRAME_DONE: $frameDoneSent ToF: $tofReceived '
          'STATUS: $statusReceived bilinmeyen: $unknownMessages',
      'Yakalama: tamam $captureOk zaman aşımı $captureTimeouts '
          'son ${lastCaptureMs ?? '-'} ms',
      'Son ToF: sol ${lastTofLeftMm ?? '-'} sağ ${lastTofRightMm ?? '-'} mm',
      'Son çıkarım: ${lastInferenceMs ?? 'veri yok'} ms',
    ].join('\n'),
  );
}

/// Read-only observer: subscribes to the existing broadcast streams and counts or
/// logs. It never sends, never changes a stream and never touches a controller.
class DiagnosticsCollector {
  final DiagnosticsLog log;
  final DiagnosticsCounters counters = DiagnosticsCounters();
  final WebSocketClientLink? link;
  final List<StreamSubscription<Object?>> _subs = [];

  V2ModeState? lastModeState;
  SosStatus? lastSos;
  DeviceConnectionState? lastConnection;

  DiagnosticsCollector({
    required this.log,
    this.link,
    Stream<SosStatus>? sosStatuses,
  }) {
    final l = link;

    if (l != null) {
      lastConnection = l.connectionState;
      _subs
        ..add(
          l.connectionStates.listen((s) {
            lastConnection = s;
            final hello = l.hello;

            log.add(
              'bağlantı',
              s == DeviceConnectionState.connected && hello != null
                  ? 'connected (HELLO v${hello.protocolVersion}, '
                        'min ${hello.minCompatible}, ${hello.firmware})'
                  : s.name,
            );
          }),
        )
        ..add(
          l.modeStates.listen((m) {
            lastModeState = m;
            log.add(
              'MODE_STATE',
              'kullanıcı=${m.userMode.name} etkin=${m.effective.name} '
                  'geçersiz kılma=${m.overrideKind.name} neden=${m.cause.name}',
            );
          }),
        )
        ..add(
          l.statuses.listen((s) {
            counters.statusReceived++;
          }),
        )
        ..add(
          l.readings.listen((r) {
            counters.tofReceived++;

            if (r.status == RangeStatus.valid) {
              if (r.side == TofSide.left) {
                counters.lastTofLeftMm = r.distanceMm;
              } else {
                counters.lastTofRightMm = r.distanceMm;
              }
            }
          }),
        )
        ..add(l.frames.listen((_) => counters.framesReceived++))
        ..add(
          l.protocolErrors.listen(
            (e) => log.add('protokol', 'çözülemeyen mesaj'),
          ),
        );
    }

    if (sosStatuses != null) {
      _subs.add(
        sosStatuses.listen((s) {
          lastSos = s;
          log.add('SOS', 'bölüm ${s.episode}: ${s.phase.name}');
        }),
      );
    }

    captureObserver = (elapsed, timedOut) {
      if (timedOut) {
        counters.captureTimeouts++;
        log.add('yakalama', 'zaman aşımı (${elapsed.inMilliseconds} ms)');
      } else {
        counters.captureOk++;
        counters.lastCaptureMs = elapsed.inMilliseconds;
      }
    };
  }

  Future<void> dispose() async {
    captureObserver = null;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
  }
}
