import 'dart:async';

import '../../data/device/device_protocol_v2.dart';
import '../../data/device/websocket_client_link.dart';
import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/distance_reading.dart';
import '../../domain/ports/device_ports.dart';
import '../capture/capture_frame.dart';
import '../sos/sos_controller.dart';
import 'rolling_stats.dart';
import 'scan_observers.dart';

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
/// Developer table row of one scan frame.
String scanFrameLine(ScanFrameRecord f) {
  String num(double? v, int digits) =>
      v == null ? '-' : v.toStringAsFixed(digits);

  return 'kare ${f.index}: bulanıklık ${num(f.blur, 0)}, '
      'parlaklık ${num(f.brightness, 0)}, parlama ${num(f.glare, 2)}, '
      'sınıf ${f.kind}, yakalama ${f.captureMs} ms, tarama ${f.scanMs} ms, '
      'analiz ${f.analysisMs} ms, sonuç ${f.result}';
}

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
  final CaptureStats captureStats;
  final RollingStats inferenceStats;
  final RollingStats burstStats;
  final RollingStats barcodeScanStats;
  final int barcodeScansFound;
  final Map<ProductLookupOutcome, int> productOutcomes;
  final int productCacheHits;
  final BarcodeSession? lastBarcodeSession;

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
    this.captureStats = const CaptureStats(),
    this.inferenceStats = const RollingStats.empty(),
    this.burstStats = const RollingStats.empty(),
    this.barcodeScanStats = const RollingStats.empty(),
    this.barcodeScansFound = 0,
    this.productOutcomes = const {},
    this.productCacheHits = 0,
    this.lastBarcodeSession,
  });

  /// Frames given to the barcode scanner since the last reset (the stats window
  /// only keeps the latest samples). No barcode data.
  int get barcodeFramesScanned => barcodeScanStats.totalAdded;

  String get lastCaptureSizeText {
    final s = lastBarcodeSession;

    return s == null ? 'veri yok' : '${s.width}x${s.height}';
  }

  String get lastSessionText {
    final s = lastBarcodeSession;

    return s == null
        ? 'veri yok'
        : '${s.attempts} deneme, ${s.found ? 'bulundu' : 'bulunamadı'}, '
              '${s.totalMs} ms';
  }

  /// The last guided scan, one line per frame: numbers, timings and the result
  /// class only (no image, no barcode value). Empty without a guided session.
  List<String> get lastScanFrameLines => [
    for (final f in lastBarcodeSession?.frames ?? const <ScanFrameRecord>[])
      scanFrameLine(f),
  ];

  int productOutcome(ProductLookupOutcome o) => productOutcomes[o] ?? 0;

  /// One line, counts only (no barcode numbers).
  String get productCountersText =>
      'bulundu ${productOutcome(ProductLookupOutcome.found)}, '
      'bulunamadı ${productOutcome(ProductLookupOutcome.notFound)}, '
      'ağ yok ${productOutcome(ProductLookupOutcome.networkUnavailable)}, '
      'zaman aşımı ${productOutcome(ProductLookupOutcome.timeout)}, '
      'diğer hata ${productOutcome(ProductLookupOutcome.otherFailure)}, '
      'önbellek isabeti $productCacheHits';

  /// FRAME_DONE sent per received frame (null before the first frame). Burst
  /// boundaries are not observable: frames do not carry the burst flags.
  double? get frameDoneRatio =>
      framesReceived == 0 ? null : frameDoneSent / framesReceived;

  String get frameDoneRatioText =>
      frameDoneRatio == null ? 'veri yok' : frameDoneRatio!.toStringAsFixed(2);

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
      'Yakalama istatistiği: ${captureStats.total} yakalama, '
          'zaman aşımı oranı ${captureStats.rateText()}, '
          '>2 sn ${captureStats.overSrsTarget}, '
          '>=4 sn ${captureStats.overAppTimeout}',
      'Yakalama süresi (ms): ${captureStats.durations.summary()}',
      'FRAME_DONE/kare: $frameDoneRatioText',
      'Çıkarım süresi (ms): ${inferenceStats.summary()}',
      'Burst başına kare: ${burstStats.summary()}',
      'Barkod tarama (ms): ${barcodeScanStats.summary()}, bulunan $barcodeScansFound',
      'Taranan kare: $barcodeFramesScanned, barkod bulunan kare: $barcodeScansFound',
      'Son yakalama çözünürlüğü: $lastCaptureSizeText',
      'Son oturum: $lastSessionText',
      ...lastScanFrameLines,
      'Ürün sorgusu: $productCountersText',
    ].join('\n'),
  );
}

/// Read-only observer: subscribes to the existing broadcast streams and counts or
/// logs. It never sends, never changes a stream and never touches a controller.
class DiagnosticsCollector {
  final DiagnosticsLog log;
  final DiagnosticsCounters counters = DiagnosticsCounters();
  CaptureStats captureStats = const CaptureStats();
  RollingStats burstStats = const RollingStats.empty();
  RollingStats barcodeScanStats = const RollingStats.empty();
  int barcodeScansFound = 0;

  /// Product lookup outcome counters (no barcode numbers).
  final Map<ProductLookupOutcome, int> productOutcomes = {};
  int productCacheHits = 0;
  BarcodeSession? lastBarcodeSession;

  /// Frames of the burst in progress (0 = none). Observation only.
  int openBurstFrames = 0;
  RollingStats inferenceStats = const RollingStats.empty();

  /// Link counters at the last reset; the link itself is never touched.
  int frameDoneBase = 0;
  int unknownBase = 0;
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
        ..add(
          l.frames.listen((f) {
            counters.framesReceived++;
            _countBurst(f);
          }),
        )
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

    barcodeScanObserver = (elapsed, found) {
      barcodeScanStats = barcodeScanStats.add(elapsed.inMilliseconds);
      if (found) barcodeScansFound++;
    };
    productLookupObserver = (outcome) =>
        productOutcomes.update(outcome, (n) => n + 1, ifAbsent: () => 1);
    productCacheHitObserver = () => productCacheHits++;
    barcodeSessionObserver = (session) => lastBarcodeSession = session;

    captureObserver = (elapsed, timedOut) {
      captureStats = captureStats.record(elapsed, timedOut: timedOut);

      if (timedOut) {
        counters.captureTimeouts++;
        log.add('yakalama', 'zaman aşımı (${elapsed.inMilliseconds} ms)');
      } else {
        counters.captureOk++;
        counters.lastCaptureMs = elapsed.inMilliseconds;
      }
    };
  }

  /// Bit0 of a Saver frame starts a new burst; the following Saver frames add to
  /// it. Frames of other reasons (stream, on-demand) are ignored.
  void _countBurst(CameraFrame frame) {
    if (!frame.saverBurst) return;

    if (frame.firstOfBurst) {
      if (openBurstFrames > 0) burstStats = burstStats.add(openBurstFrames);
      openBurstFrames = 1;
    } else if (openBurstFrames > 0) {
      openBurstFrames++;
    }
  }

  /// Closed bursts plus the one in progress.
  RollingStats get burstStatsWithOpen =>
      openBurstFrames > 0 ? burstStats.add(openBurstFrames) : burstStats;

  /// Feeds the inference statistics from an already measured stage timing.
  void recordInference(int ms) => inferenceStats = inferenceStats.add(ms);

  /// Clears counters and statistics (not the event log, not the link).
  void resetStats() {
    final c = counters;

    c.framesReceived = 0;
    c.tofReceived = 0;
    c.statusReceived = 0;
    c.captureOk = 0;
    c.captureTimeouts = 0;
    c.lastCaptureMs = null;
    c.lastTofLeftMm = null;
    c.lastTofRightMm = null;
    captureStats = const CaptureStats();
    inferenceStats = const RollingStats.empty();
    burstStats = const RollingStats.empty();
    barcodeScanStats = const RollingStats.empty();
    barcodeScansFound = 0;
    productOutcomes.clear();
    productCacheHits = 0;
    lastBarcodeSession = null;
    openBurstFrames = 0;
    frameDoneBase = link?.frameDoneSent ?? 0;
    unknownBase = link?.unknownMessages ?? 0;
    log.add('eylem', 'sayaçlar sıfırlandı');
  }

  Future<void> dispose() async {
    captureObserver = null;
    barcodeScanObserver = null;
    barcodeSessionObserver = null;
    productLookupObserver = null;
    productCacheHitObserver = null;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
  }
}
