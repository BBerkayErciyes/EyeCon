import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/device_providers.dart';
import '../../app/providers/metrics_providers.dart';
import '../../app/providers/mode_providers.dart';
import '../../app/providers/ocr_providers.dart';
import '../../app/providers/persistence_providers.dart';
import '../../app/providers/product_providers.dart';
import '../../app/providers/speech_providers.dart';
import '../../domain/entities/announcement.dart';
import '../capture/capture_frame.dart';
import '../diagnostics/scan_observers.dart';
import '../settings/user_settings_controller.dart';
import '../product/product_lookup_controller.dart';
import '../speech/announcement_keys.dart';
import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/entities/product_info.dart';
import '../../domain/ports/barcode_reader_port.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/ports/torch_port.dart';
import '../../domain/services/scan_guidance.dart';
import 'scan_session.dart';
import '../../domain/services/allergen_text_scan.dart';
import '../../domain/services/expiry_assessment.dart';
import '../../domain/services/expiry_date_parser.dart';
import '../../domain/services/ocr_reading.dart';
import '../../domain/services/ocr_vote.dart';
import '../../domain/localization/app_language.dart';

/// Barcode scan attempts of ONE reading: the first frame, then (only while no
/// barcode was found) up to [maxFrames] frames in total within [budget]. One
/// frame is in flight at a time; [spacing] lets the camera refocus between
/// frames. All numbers live here (tests shorten them).
///
/// [guided] switches to the voice-guided [ScanSession] (quality hints, torch,
/// [budget] seconds of scanning); then [maxFrames] is not used and [spacing] /
/// [budget] are the session's pause and time budget.
class BarcodeScanPolicy {
  final int maxFrames;
  final Duration spacing;
  final Duration budget;
  final bool guided;

  const BarcodeScanPolicy({
    this.maxFrames = 3,
    this.spacing = const Duration(milliseconds: 450),
    this.budget = const Duration(milliseconds: 1500),
    this.guided = false,
  });

  /// The app default: guided scanning for up to [kScanBudget].
  static const BarcodeScanPolicy guidedScan = BarcodeScanPolicy(
    maxFrames: 0,
    spacing: kScanSpacing,
    budget: kScanBudget,
    guided: true,
  );

  /// The old behaviour: a single frame, no retry.
  static const BarcodeScanPolicy single = BarcodeScanPolicy(
    maxFrames: 1,
    spacing: Duration.zero,
    budget: Duration.zero,
  );
}

enum TextReadingPhase { idle, capturing, recognizing, done, failed }

class TextReadingState {
  final TextReadingPhase phase;

  /// Son okunan tam metin (ekranda gösterilir); yoksa boş.
  final String text;

  /// Hata veya "metin yok" gibi kullanıcıya gösterilen kısa mesaj.
  final String? message;

  /// Sonucun türü: metin ya da barkod (çift basışta metin yoksa barkod denenir).
  final RecognitionKind? kind;

  /// Product lookup outcome for a scanned barcode (null: lookup off or pending).
  final ProductInfoResult? product;

  /// The product lookup is still running.
  final bool lookupPending;

  /// Sentences spoken after the text (allergen words, expiry date).
  final List<String> notes;

  /// What "Tekrar oku" says; null when there is nothing to repeat.
  final String? speech;

  /// How and when the reading was started.
  final RecognitionTrigger? trigger;
  final DateTime? at;

  const TextReadingState({
    this.phase = TextReadingPhase.idle,
    this.text = '',
    this.message,
    this.kind,
    this.product,
    this.lookupPending = false,
    this.notes = const [],
    this.speech,
    this.trigger,
    this.at,
  });

  bool get isBusy =>
      phase == TextReadingPhase.capturing ||
      phase == TextReadingPhase.recognizing;
}

/// "Metin Oku" / çift basış (SRS UC-04): o anki kamera karesini alır; önce barkod/QR
/// aranır, varsa yalnız o okunur (çevresindeki yazı okunmaz). Barkod yoksa AYNI
/// kare OCR'dan geçirilir ve metin sesli okutulur. Asistanın (kameranın) çalışıyor olması gerekir. Okuma boyunca engel
/// anonsları bekletilir (Danger hariç); orientation düzeltmesi kare üretilirken
/// yapılır, bu yüzden her iki okuyucu da dik kareyi görür.
class TextReadingController extends Notifier<TextReadingState> {
  /// Yakalama isteğinden sonra kare için beklenecek en uzun süre (testlerde kısaltılır).
  static Duration frameTimeout = kTextCaptureTimeout;

  /// Wait for one large text frame; when the first does not come, the sharpest
  /// scan frames are read.
  static Duration textFrameTimeout = const Duration(seconds: 5);

  /// Frames read for one text; their words are compared ([voteReadings]).
  static const int maxTextFrames = 3;

  /// No further large frame is requested after this long.
  static Duration textFramesBudget = const Duration(seconds: 6);

  /// Çok uzun metinler tehlike uyarılarını uzun süre bekletmesin diye sesli
  /// okuma bu kadar karakterle sınırlıdır; tam metin ekranda kalır.
  static const int maxSpokenCharacters = 500;

  /// Product lookup deadline; after it "Ürün bilgisi alınamadı." is spoken.
  static Duration lookupTimeout = const Duration(seconds: 5);

  static String get lookupPendingSpeech => tr(
    'Barkod okundu, ürün aranıyor.',
    'Barcode read, looking up the product.',
  );
  static String get lookupTimeoutSpeech =>
      tr('Ürün bilgisi alınamadı.', 'Could not get product information.');
  static String get lookupOffSpeech => tr(
    'Ürün bilgisi sorgusu kapalı; alerjenleri etiketten kontrol edin.',
    'Product lookup is off; check the label for allergens.',
  );

  static final RegExp _productBarcode = RegExp(r'^\d{6,14}$');

  /// Barcode retry policy (see [BarcodeScanPolicy]).
  static BarcodeScanPolicy barcodePolicy = BarcodeScanPolicy.guidedScan;

  /// Reading sessions since app start (log correlation only).
  static int _session = 0;

  /// Okuma bitmeden tutma sonsuza dek açık kalmasın diye üst sınır.
  static Duration maxReadingTime = const Duration(seconds: 120);

  /// A labeled expiry date this many days away or fewer is called "close".
  static int expiryWithinDays = kExpiryWithinDays;

  ScanSession? _activeScan;

  /// Changes with every reading and every stop: an older reading that is still
  /// working sees it and stays silent.
  int _run = 0;

  @override
  TextReadingState build() {
    // Leaving for good (container closed): a running scan stops cleanly.
    ref.onDispose(() => _activeScan?.cancel());

    return const TextReadingState();
  }

  /// Stops a running guided scan (the user left the screen or gave up). The
  /// reading ends quietly: nothing is spoken and the hold is released.
  void cancelScan() => _activeScan?.cancel();

  static bool _isReading(Announcement a) =>
      a.key.startsWith('ocr:') || a.key.startsWith('scan');

  /// "Okumayı durdur": ends a running scan and silences the reading. A result
  /// already shown stays on screen; warnings from the glasses go on.
  void stopReading() {
    _run++;
    _activeScan?.cancel();
    ref.read(announcementQueueProvider).stopWhere(_isReading);
  }

  /// "Tekrar oku". Counts as a reading, so "Okumayı durdur" ends it too.
  void repeat(String speech) {
    ref
        .read(announcementQueueProvider)
        .enqueue(
          Announcement(
            key: AnnouncementKeyFactory.shared.next('ocr'),
            text: tr('Tekrar: $speech', 'Repeat: $speech'),
            priority: AnnouncementPriority.high,
            exclusive: true,
            source: 'tekrar',
            always: true,
          ),
        );
  }

  void _log(String message) {
    try {
      ref.read(metricsLogProvider)('[OCR] $message');
    } catch (_) {
      // Okuma biterken kapsayıcı kapanmış olabilir; günlük zorunlu değildir.
    }
  }

  Future<void> readText({
    RecognitionTrigger trigger = RecognitionTrigger.ui,
  }) async {
    if (state.isBusy) return;

    final run = ++_run;
    bool stopped() => run != _run;

    state = const TextReadingState(phase: TextReadingPhase.capturing);

    // Okuma boyunca engel anonsları bekletilir (Danger hariç); bekleyen eski
    // engel mesajları okumadan sonra bayat konuşulmasın diye atılır.
    final release = ref.read(announcementHoldProvider).acquire();
    final dropped = ref
        .read(announcementQueueProvider)
        .dropPending((a) => a.urgent || a.exclusive);

    _log('başladı tetik=${trigger.name} atılanBekleyen=$dropped');

    try {
      // İstek kimliğiyle eşleşen kare beklenir; akıştaki kare yanlışlıkla okunmaz.
      final session = ++_session;
      final policy = barcodePolicy;
      final started = Stopwatch()..start();
      final CameraFrame frame;
      final BarcodeResult? hit;
      final int scanned;
      List<ScanFrameRecord> frameTable = const [];
      // Set when the text was already read from several frames.
      OcrReading? voted;

      if (policy.guided) {
        final outcome = await _guidedScan(session, policy);

        if (outcome.cancelled) {
          _devLog('[BARCODE] oturum=$session sonuc=iptal');
          state = const TextReadingState();
          release();

          return;
        }

        final last = outcome.lastFrame;

        if (last == null) throw TimeoutException('no frame');

        hit = outcome.hit;
        scanned = outcome.frames.length;
        frameTable = outcome.frames;
        state = const TextReadingState(phase: TextReadingPhase.recognizing);

        if (hit != null) {
          // The result is about to be read: hints still waiting are dropped.
          ref
              .read(announcementQueueProvider)
              .dropPending((a) => !a.key.startsWith(_hintKeyPrefix));
          frame = last;
        } else {
          _enqueueNotFound();

          final result = await _readFrames(
            session,
            fallback: outcome.sharpest.isEmpty ? [last] : outcome.sharpest,
            stopped: stopped,
          );

          frame = result.frame;
          voted = result.reading;
        }
      } else {
        var captureWatch = Stopwatch()..start();
        var current = await captureFrame(
          ref.read(frameSourceProvider),
          CaptureResolution.svga,
          timeout: frameTimeout,
          mode: CaptureMode.text,
        );
        var captureMs = captureWatch.elapsedMilliseconds;

        state = const TextReadingState(phase: TextReadingPhase.recognizing);

        // Barcode first: when the frame has a barcode/QR, only that is spoken and
        // the OCR text around it (labels, small print) is not read. No barcode on
        // the first frame: a few more frames (one in flight at a time, within the
        // policy's time budget); then the usual OCR runs on the last frame.
        var scannedCount = 1;
        var scan = await _tryBarcode(current);

        _logAttempt(session, scannedCount, policy, current, captureMs, scan);

        while (scan.hit == null && scannedCount < policy.maxFrames) {
          final left = policy.budget - started.elapsed - policy.spacing;

          if (left <= Duration.zero) break;

          await Future<void>.delayed(policy.spacing);

          try {
            captureWatch = Stopwatch()..start();
            current = await captureFrame(
              ref.read(frameSourceProvider),
              CaptureResolution.svga,
              timeout: left < frameTimeout ? left : frameTimeout,
              mode: CaptureMode.text,
            );
            captureMs = captureWatch.elapsedMilliseconds;
          } on TimeoutException {
            break;
          }

          scannedCount++;
          scan = await _tryBarcode(current);
          _logAttempt(session, scannedCount, policy, current, captureMs, scan);
        }

        frame = current;
        hit = scan.hit;
        scanned = scannedCount;
      }

      _logSession(session, scanned, hit != null, started.elapsedMilliseconds);
      barcodeSessionObserver?.call(
        BarcodeSession(
          attempts: scanned,
          found: hit != null,
          totalMs: started.elapsedMilliseconds,
          width: frame.width,
          height: frame.height,
          frames: frameTable,
        ),
      );

      if (stopped()) {
        state = const TextReadingState();
        release();

        return;
      }

      final barcode = hit;
      final at = DateTime.now();

      if (barcode != null) {
        final spoken = _barcodeSpeech(barcode);
        final lookup = ref.read(productLookupControllerProvider);
        final doLookup =
            lookup.isActive &&
            barcode.format != 'qrCode' &&
            _productBarcode.hasMatch(barcode.value);

        state = TextReadingState(
          phase: TextReadingPhase.done,
          text: '${_barcodeLabel(barcode)}: ${barcode.value}',
          kind: RecognitionKind.barcode,
          lookupPending: doLookup,
          speech: spoken,
          trigger: trigger,
          at: at,
        );

        void record(String summary) => _record(
          trigger,
          frame,
          barcode.value,
          kind: RecognitionKind.barcode,
          summary: summary,
          payload: {'value': barcode.value, 'format': barcode.format},
        );

        if (doLookup) {
          // Quick acknowledgement now; the lookup result follows as ONE announcement.
          _speakThenRelease(
            lookupPendingSpeech,
            release,
            followUp: () async {
              final speech = await _lookupAndShow(lookup, barcode);

              // With a product, that is the result to repeat, not the number.
              record(speech ?? spoken);

              return speech;
            },
            followUpSource: 'urun',
          );
        } else {
          // A user who chose allergens must not be left thinking the product was
          // checked: say the lookup is off (product barcodes only; QR and other
          // values are not products).
          final profile = ref
              .read(userSettingsControllerProvider)
              .allergenProfile;
          final offNote =
              !lookup.isActive &&
                  profile.isNotEmpty &&
                  barcode.format != 'qrCode' &&
                  _productBarcode.hasMatch(barcode.value)
              ? ' $lookupOffSpeech'
              : '';

          _speakThenRelease('$spoken$offNote', release, source: 'barkod');
          _logEvent(barcode, 'disabled');
          record(spoken);
        }
        return;
      }

      final reading =
          voted ?? await ref.read(textReaderProvider).readText(frame.jpegBytes);
      final text = _clean(reading.text);
      // Also looks at the lines that are not read aloud: an allergen word in an
      // unsure line must not be lost.
      final note = allergenTextNote(
        _clean(reading.safetyText),
        ref.read(userSettingsControllerProvider).allergenProfile,
      );

      _log(
        'kare=${frame.width}x${frame.height} ${frame.jpegBytes.length}B '
        'ham=${reading.allText.length} temiz=${text.length}',
      );

      if (stopped()) {
        state = const TextReadingState();
        release();

        return;
      }

      if (text.isEmpty) {
        final message = reading.hasUnclear
            ? unclearTextSpeech
            : tr('Metin bulunamadı.', 'No text found.');

        state = TextReadingState(
          phase: TextReadingPhase.done,
          message: message,
          notes: [?note],
        );
        _speakThenRelease(
          message,
          release,
          followUp: note == null ? null : () async => note,
          followUpSource: 'alerjen',
        );
        return;
      }

      // Barcode-less text never carries product data, so the offline ingredient
      // scan is the only allergen hint here (no double announcement with a
      // product lookup, which only exists on the barcode path). The text and the
      // profile are not logged.
      // A date read from the same text is added AFTER the reading (and after
      // the allergen note); it never cuts or replaces the reading.
      final expiry = _expiryNote(text);

      state = TextReadingState(
        phase: TextReadingPhase.done,
        text: text,
        kind: RecognitionKind.text,
        notes: [?note, ?expiry],
        speech: [_forSpeech(text), ?note, ?expiry].join(' '),
        trigger: trigger,
        at: at,
      );

      _speakThenRelease(
        tr('Metin: ${_forSpeech(text)}', 'Text: ${_forSpeech(text)}'),
        release,
        source: 'ocr',
        followUp: note == null ? null : () async => note,
        followUpSource: 'alerjen',
        extraNotes: [
          if (expiry != null) (text: expiry, source: 'skt'),
          if (reading.hasUnclear) (text: partlyUnclearSpeech, source: 'ocr'),
        ],
      );
      _record(trigger, frame, text);
    } catch (error) {
      if (stopped()) {
        state = const TextReadingState();
        release();

        return;
      }

      final message = _messageFor(error);

      _log('HATA $error');
      state = TextReadingState(
        phase: TextReadingPhase.failed,
        message: message,
      );
      _speakThenRelease(message, release);
    }
  }

  /// Text was seen, but no line was sure enough to read aloud.
  static String get unclearTextSpeech => tr(
    'Yazı net okunamadı. Ürünü kameraya yaklaştırıp tekrar deneyin.',
    'The text is not clear. Move the product closer to the camera and try again.',
  );

  /// After a reading that left out unsure lines: silence would sound like the
  /// whole label was read.
  static String get partlyUnclearSpeech =>
      tr('Bazı satırlar net okunamadı.', 'Some lines were not clear.');

  static const String _hintKeyPrefix = 'scan:hint:';

  /// Spoken as soon as a guided scan starts, so the user knows the press worked
  /// and what to do. A found barcode cuts it, so it never delays a result.
  static String get scanStartSpeech => tr(
    'Barkod taranıyor, sabit tutun.',
    'Scanning for a barcode, hold still.',
  );

  /// Runs the guided scan (see [ScanSession]) and keeps it cancellable. Hints
  /// are only SPOKEN (through the queue, normal priority, interruptible): they
  /// never cut a result, and they are not put into any live region, so a screen
  /// reader does not read them a second time.
  Future<ScanOutcome> _guidedScan(int id, BarcodeScanPolicy policy) async {
    final queue = ref.read(announcementQueueProvider);
    final source = ref.read(frameSourceProvider);
    final reader = ref.read(barcodeReaderProvider);
    final session = ScanSession(
      capture: (timeout) => captureFrame(
        source,
        CaptureResolution.svga,
        timeout: timeout,
        mode: CaptureMode.barcode,
      ),
      scan: (jpeg) async {
        final watch = Stopwatch()..start();

        try {
          final found = await reader.read(jpeg);

          barcodeScanObserver?.call(watch.elapsed, found.isNotEmpty);

          return found;
        } catch (_) {
          barcodeScanObserver?.call(watch.elapsed, false);
          rethrow;
        }
      },
      quality: ref.read(frameQualityProvider),
      onHint: (hint) => queue.enqueue(
        Announcement(
          key: '$_hintKeyPrefix${scanHintCode(hint)}',
          text: kScanHintTexts[hint]!,
          priority: AnnouncementPriority.normal,
          interruptible: true,
        ),
      ),
      torch: source is TorchPort ? source as TorchPort : null,
      budget: policy.budget,
      spacing: policy.spacing,
      frameTimeout: frameTimeout,
      log: _devLog,
      id: id,
    );

    _activeScan = session;
    queue.enqueue(
      Announcement(
        key: AnnouncementKeyFactory.shared.next('${_hintKeyPrefix}basla'),
        text: scanStartSpeech,
        priority: AnnouncementPriority.normal,
        interruptible: true,
      ),
    );

    try {
      return await session.run();
    } finally {
      if (identical(_activeScan, session)) _activeScan = null;
    }
  }

  /// Reads up to [maxTextFrames] frames and lets their words vote. Large frames
  /// first; when not even one comes, the [fallback] scan frames. Two readings
  /// that agree are enough. Each frame is read while the next one is captured.
  Future<({CameraFrame frame, OcrReading? reading})> _readFrames(
    int session, {
    required List<CameraFrame> fallback,
    required bool Function() stopped,
  }) async {
    final reader = ref.read(textReaderProvider);
    final watch = Stopwatch()..start();
    final pending = <Future<OcrReading?>>[];
    CameraFrame? first;
    Object? failure;
    var large = true;

    Future<OcrReading?> read(CameraFrame frame) async {
      try {
        return await reader.readText(frame.jpegBytes);
      } catch (error) {
        failure ??= error;

        return null;
      }
    }

    while (pending.length < maxTextFrames && !stopped()) {
      CameraFrame? next;

      if (large && (first == null || watch.elapsed < textFramesBudget)) {
        next = await _captureTextFrame(session);
      }

      if (next == null) {
        // Large and small frames are not mixed.
        if (large && first != null) break;

        large = false;

        if (pending.length >= fallback.length) break;

        next = fallback[pending.length];
      }

      if (stopped()) break;

      first ??= next;
      pending.add(read(next));

      if (pending.length == 2) {
        final a = await pending[0];
        final b = await pending[1];

        if (a != null && b != null && sameWords(a, b)) break;
      }
    }

    final readings = (await Future.wait(pending)).nonNulls.toList();
    final error = failure;

    if (readings.isEmpty && error != null) throw error;

    final reading = readings.isEmpty ? null : voteReadings(readings);

    _devLog(
      '[OCR] oturum=$session okunan_kare=${readings.length} '
      'buyuk=${large ? 'evet' : 'hayir'} '
      'anlasmazlik=${reading?.disputed ?? false} '
      'toplam_ms=${watch.elapsedMilliseconds}',
    );

    return (frame: first ?? fallback.first, reading: reading);
  }

  /// One large frame for the OCR: small print needs the pixels (the barcode scan
  /// stays SVGA). Null when none came (older glasses firmware ignores the
  /// request, weak Wi-Fi, camera off).
  Future<CameraFrame?> _captureTextFrame(int session) async {
    final watch = Stopwatch()..start();

    try {
      final frame = await captureFrame(
        ref.read(frameSourceProvider),
        CaptureResolution.uxga,
        timeout: textFrameTimeout,
        mode: CaptureMode.text,
      );

      _devLog(
        '[OCR] oturum=$session buyuk_kare=${frame.width}x${frame.height} '
        '${frame.jpegBytes.length}B ms=${watch.elapsedMilliseconds}',
      );

      return frame;
    } catch (error) {
      _devLog(
        '[OCR] oturum=$session buyuk_kare=yok neden=${error.runtimeType} '
        'ms=${watch.elapsedMilliseconds}',
      );

      return null;
    }
  }

  /// "Barkod bulunamadı." before the OCR reading takes over. Critical so the
  /// OCR result (also critical) waits for it instead of cutting it.
  void _enqueueNotFound() {
    ref
        .read(announcementQueueProvider)
        .enqueue(
          Announcement(
            key: AnnouncementKeyFactory.shared.next('scan-notfound'),
            text: kScanNotFoundSpeech,
            priority: AnnouncementPriority.critical,
          ),
        );
  }

  /// Karede barkod arar; hata "bulunamadı" sayılır (OCR'a düşülür).
  Future<({BarcodeResult? hit, int ms, bool error})> _tryBarcode(
    CameraFrame frame,
  ) async {
    final watch = Stopwatch()..start();

    try {
      final found = await ref.read(barcodeReaderProvider).read(frame.jpegBytes);

      _log('barkod adayı=${found.length}');
      barcodeScanObserver?.call(watch.elapsed, found.isNotEmpty);

      return (
        hit: found.isEmpty ? null : found.first,
        ms: watch.elapsedMilliseconds,
        error: false,
      );
    } catch (error) {
      _log('barkod HATA $error');
      barcodeScanObserver?.call(watch.elapsed, false);

      return (hit: null, ms: watch.elapsedMilliseconds, error: true);
    }
  }

  /// Developer log, one line per attempt. Never the barcode value, a URL or a
  /// file path; not written to the EventLog.
  void _logAttempt(
    int session,
    int attempt,
    BarcodeScanPolicy policy,
    CameraFrame frame,
    int captureMs,
    ({BarcodeResult? hit, int ms, bool error}) scan,
  ) {
    final result = scan.error
        ? 'hata'
        : scan.hit != null
        ? 'bulundu'
        : 'yok';

    _devLog(
      '[BARCODE] oturum=$session deneme=$attempt/${policy.maxFrames} '
      'kare=${frame.width}x${frame.height} yakalama_ms=$captureMs '
      'tarama_ms=${scan.ms} sonuc=$result',
    );
  }

  void _logSession(int session, int attempts, bool found, int totalMs) =>
      _devLog(
        '[BARCODE] oturum=$session sonuc=${found ? 'bulundu' : 'yok'} '
        'deneme_sayisi=$attempts toplam_ms=$totalMs',
      );

  void _devLog(String line) {
    try {
      ref.read(metricsLogProvider)(line);
    } catch (_) {
      // Okuma biterken kapsayıcı kapanmış olabilir; günlük zorunlu değildir.
    }
  }

  String _barcodeLabel(BarcodeResult barcode) => barcode.format == 'qrCode'
      ? tr('QR kod', 'QR code')
      : tr('Barkod', 'Barcode');

  /// Rakamlar tek tek okunur ("8 6 9 0 ..."); metin/URL olduğu gibi.
  String _barcodeSpeech(BarcodeResult barcode) {
    final value = barcode.value;
    final isDigits = RegExp(r'^\d+$').hasMatch(value);

    return '${_barcodeLabel(barcode)}: ${isDigits ? value.split('').join(' ') : value}';
  }

  /// EventLog entry for a read barcode. The barcode itself is NEVER written here
  /// (not whole, not truncated, not hashed): only kind, format, length and the
  /// product lookup outcome class (`disabled`, `found`, `notFound`,
  /// `networkUnavailable`, `timeout`, `otherFailure`). The number stays only in
  /// the RecognitionRecord ("Son sonuç / Tekrar oku").
  void _logEvent(BarcodeResult barcode, String lookup) {
    try {
      ref
          .read(eventLoggerProvider)
          .log(
            EventType.barcode,
            payload: {
              'kind': 'barcode',
              'format': barcode.format,
              'length': barcode.value.length,
              'lookup': lookup,
            },
          );
    } catch (_) {
      // Günlük yazılamazsa okuma etkilenmemeli.
    }
  }

  /// Okunan metni/barkodu `RecognitionResult` olarak kaydeder; hata okumayı bozmaz.
  void _record(
    RecognitionTrigger trigger,
    CameraFrame frame,
    String text, {
    RecognitionKind kind = RecognitionKind.text,
    String? summary,
    Map<String, Object?>? payload,
  }) {
    unawaited(
      ref
          .read(recognitionFeedProvider)
          .add(
            RecognitionRecord(
              at: DateTime.now(),
              kind: kind,
              trigger: trigger,
              mode: ref.read(modePortProvider).state.effective,
              summary: summary ?? _forSpeech(text),
              payload: payload ?? {'text': text},
              tofLeftMm: frame.tofLeftMm,
              tofRightMm: frame.tofRightMm,
            ),
          )
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  String _messageFor(Object error) {
    if (error is TimeoutException) {
      return tr(
        'Görüntü alınamadı. Tekrar deneyin.',
        'Could not get an image. Try again.',
      );
    }
    if (error is StateError) {
      return tr("Önce Başlat'a basın.", 'Press Start first.');
    }

    return tr('Metin okunamadı.', 'Could not read the text.');
  }

  String _clean(String raw) => raw.replaceAll(RegExp(r'\s+'), ' ').trim();

  String _forSpeech(String text) {
    if (text.length <= maxSpokenCharacters) return text;

    final cut = text.lastIndexOf(' ', maxSpokenCharacters);
    final end = cut > 0 ? cut : maxSpokenCharacters;

    return tr(
      '${text.substring(0, end)}. Metnin devamı ekranda.',
      '${text.substring(0, end)}. The rest of the text is on screen.',
    );
  }

  /// Metni `exclusive` olarak kuyruğa alır ve konuşma bitince engel anonslarını
  /// serbest bırakır. Konuşmanın başlayıp başlamadığı ve kesilip kesilmediği
  /// `[OCR]` satırlarına yazılır.
  /// Runs the lookup (5 s deadline), shows the result on the card and returns the
  /// text to speak. Never throws.
  Future<String?> _lookupAndShow(
    ProductLookupController lookup,
    BarcodeResult barcode,
  ) async {
    final shown = state;

    // Only update the card if no newer reading replaced this one.
    void show(ProductInfoResult? product, String? speech) {
      if (!identical(state, shown)) return;

      state = TextReadingState(
        phase: TextReadingPhase.done,
        text: shown.text,
        kind: RecognitionKind.barcode,
        product: product,
        speech: speech ?? shown.speech,
        trigger: shown.trigger,
        at: shown.at,
      );
    }

    try {
      final outcome = await lookup
          .resolve(barcode.value)
          .timeout(lookupTimeout);

      if (outcome == null) {
        _logEvent(barcode, 'disabled');
        show(null, null);

        return null;
      }

      final kind = _outcomeOf(outcome.result);

      productLookupObserver?.call(kind);
      _logEvent(barcode, kind.name);

      show(outcome.result, outcome.speech);

      return outcome.speech;
    } on TimeoutException {
      productLookupObserver?.call(ProductLookupOutcome.timeout);
      _logEvent(barcode, ProductLookupOutcome.timeout.name);
      show(
        const ProductLookupFailure(ProductLookupFailureReason.timeout),
        lookupTimeoutSpeech,
      );

      return lookupTimeoutSpeech;
    } catch (_) {
      productLookupObserver?.call(ProductLookupOutcome.otherFailure);
      _logEvent(barcode, ProductLookupOutcome.otherFailure.name);
      show(
        const ProductLookupFailure(ProductLookupFailureReason.badResponse),
        lookupTimeoutSpeech,
      );

      return lookupTimeoutSpeech;
    }
  }

  static ProductLookupOutcome _outcomeOf(ProductInfoResult result) =>
      switch (result) {
        ProductFound() => ProductLookupOutcome.found,
        ProductNotFound() => ProductLookupOutcome.notFound,
        ProductNetworkUnavailable() => ProductLookupOutcome.networkUnavailable,
        ProductLookupFailure(:final reason) =>
          reason == ProductLookupFailureReason.timeout
              ? ProductLookupOutcome.timeout
              : ProductLookupOutcome.otherFailure,
      };

  /// The expiry-date sentence for [text], or null when no date was read (then
  /// nothing is added). Never throws: a parser problem must not break reading.
  /// The `[EXPIRY]` line carries only the result classes and milliseconds; the
  /// text, the date and the matched fragment are never logged or stored.
  String? _expiryNote(String text) {
    try {
      final watch = Stopwatch()..start();
      final parsed = const ExpiryDateParser().parse(text);
      final assessment = assessExpiry(
        parsed.candidate,
        ref.read(expiryClockProvider)(),
        withinDays: expiryWithinDays,
      );
      final speech = expirySpeech(parsed, assessment);

      _devLog(
        '[EXPIRY] sonuç=${expiryOutcomeLogName(parsed.outcome)} '
        'sınıf=${parsed.outcome == ExpiryParseOutcome.none ? 'none' : expiryClassLogName(assessment.expiryClass)} '
        'süre=${watch.elapsedMilliseconds}',
      );

      return speech;
    } catch (_) {
      _devLog('[EXPIRY] sonuç=none sınıf=none süre=0');

      return null;
    }
  }

  void _speakThenRelease(
    String text,
    void Function() release, {
    Future<String?> Function()? followUp,
    String? source,
    String? followUpSource,
    List<({String text, String source})> extraNotes = const [],
  }) {
    final queue = ref.read(announcementQueueProvider);
    final key = AnnouncementKeyFactory.shared.next('ocr');
    var spoken = false;
    var interrupted = false;
    final run = _run;

    final started = queue.started.listen((event) {
      if (event.announcement.key != key) return;

      spoken = true;
      _log('konuşma başladı (${text.length} karakter)');
    });
    final cut = queue.interrupted.listen((announcement) {
      if (announcement.key != key) return;

      interrupted = true;
      _log('konuşma KESİLDİ (Danger)');
    });

    queue.enqueue(
      Announcement(
        // Her okuma benzersiz anahtar kullanır; cooldown tekrar okumayı engellemesin.
        key: key,
        text: text,
        priority: AnnouncementPriority.critical,
        exclusive: true,
        source: source,
      ),
    );
    _log('kuyruğa alındı (${text.length} karakter)');

    unawaited(() async {
      try {
        if (followUp != null) {
          final more = await followUp();

          if (more != null && run == _run) {
            queue.enqueue(
              Announcement(
                key: AnnouncementKeyFactory.shared.next('ocr'),
                text: more,
                priority: AnnouncementPriority.critical,
                exclusive: true,
                source: followUpSource,
              ),
            );
          }
        }

        for (final extra in extraNotes) {
          if (run != _run) break;

          queue.enqueue(
            Announcement(
              key: AnnouncementKeyFactory.shared.next('ocr'),
              text: extra.text,
              priority: AnnouncementPriority.critical,
              exclusive: true,
              source: extra.source,
            ),
          );
        }

        await queue.whenIdle.timeout(maxReadingTime, onTimeout: () {});
      } finally {
        unawaited(started.cancel());
        unawaited(cut.cancel());
        _log(
          'bitti konuşuldu=$spoken kesildi=$interrupted; engel anonsları serbest',
        );
        release();
      }
    }());
  }
}

final textReadingControllerProvider =
    NotifierProvider<TextReadingController, TextReadingState>(
      TextReadingController.new,
    );
