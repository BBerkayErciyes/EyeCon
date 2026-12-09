import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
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
import '../../domain/entities/operating_mode.dart';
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

  /// The allergen result of the ingredients reading (the same sentence that is
  /// spoken); shown on its own line. Null when there is none.
  final String? allergenNote;

  const TextReadingState({
    this.phase = TextReadingPhase.idle,
    this.text = '',
    this.message,
    this.kind,
    this.product,
    this.allergenNote,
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

  /// Çok uzun metinler tehlike uyarılarını uzun süre bekletmesin diye sesli
  /// okuma bu kadar karakterle sınırlıdır; tam metin ekranda kalır.
  static const int maxSpokenCharacters = 500;

  /// Product lookup deadline; after it "Ürün bilgisi alınamadı." is spoken.
  static Duration lookupTimeout = const Duration(seconds: 5);

  /// Suggested time of the ingredients scan (barcode 15 s + lookup 5 s + this
  /// = the 40 s [sessionCap]); the ingredients scan gets what is left of the cap.
  static Duration ingredientsBudget = const Duration(seconds: 20);

  /// Pause between two ingredients frames (about one frame a second together
  /// with the capture and the OCR).
  static Duration ingredientsSpacing = const Duration(milliseconds: 600);

  /// The whole guided session (barcode, lookup, ingredients) is cut at this.
  static Duration sessionCap = const Duration(seconds: 40);

  /// Test seam: a fake monotonic clock for the guided session.
  static Duration Function()? sessionClock;

  /// First sentence when the lookup gave NO usable answer (found without
  /// allergen data, network, timeout, lookup off). Never claims "not found".
  static const String ingredientsPromptUnavailable =
      'Ürün bilgisi alınamadı. Şimdi içindekiler kısmına bakacağız. '
      'Ürünün içindekiler yazısını kameraya gösterin.';

  /// Only for a TRUE notFound answer of Open Food Facts.
  static const String ingredientsPromptNotFound =
      'Ürün Open Food Facts\'te bulunamadı. Şimdi içindekiler kısmına '
      'bakacağız. Ürünün içindekiler yazısını kameraya gösterin.';

  static const String glassesLostSpeech =
      'Gözlük bağlantısı koptu, tarama durduruldu.';

  static const String lookupPendingSpeech = 'Barkod okundu, ürün aranıyor.';
  static const String lookupTimeoutSpeech = 'Ürün bilgisi alınamadı.';
  static const String lookupOffSpeech =
      'Ürün bilgisi sorgusu kapalı; alerjenleri etiketten kontrol edin.';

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

  /// The guided session in its scanning/lookup part (the final announcement is
  /// not part of it): a second double press cancels it.
  bool _sessionActive = false;

  /// Id of the run that owns the session; a cancelled run no longer matches.
  int _runId = -1;
  int _disconnectedRun = -1;

  @override
  TextReadingState build() {
    // Leaving for good (container closed): a running scan stops cleanly.
    ref.onDispose(() {
      _runId = -1;
      _activeScan?.cancel();
    });

    return const TextReadingState();
  }

  /// True while a guided session is scanning or looking the product up.
  bool get sessionActive => _sessionActive;

  /// Stops a running guided session (second double press, or the user left the
  /// screen). Silent: nothing new is spoken, announcements of the session that
  /// still wait are dropped, the hold is released and the state is reset.
  void cancelSession() {
    if (!_sessionActive) return;

    _sessionActive = false;
    _runId = -1;
    _activeScan?.cancel();
    _dropSessionSpeech();
    state = const TextReadingState();
  }

  void cancelScan() => cancelSession();

  void _dropSessionSpeech() => ref
      .read(announcementQueueProvider)
      .dropPending(
        (a) => !(a.key.startsWith('ocr:') || a.key.startsWith(_hintKeyPrefix)),
      );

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
    if (state.isBusy || _sessionActive) return;

    state = const TextReadingState(phase: TextReadingPhase.capturing);

    // Okuma boyunca engel anonsları bekletilir (Danger hariç); bekleyen eski
    // engel mesajları okumadan sonra bayat konuşulmasın diye atılır.
    final release = ref.read(announcementHoldProvider).acquire();
    final dropped = ref
        .read(announcementQueueProvider)
        .dropPending((a) => a.urgent || a.exclusive);

    _log('başladı tetik=${trigger.name} atılanBekleyen=$dropped');

    if (barcodePolicy.guided) {
      await _guidedSession(trigger, release);

      return;
    }

    try {
      // İstek kimliğiyle eşleşen kare beklenir; akıştaki kare yanlışlıkla okunmaz.
      final session = ++_session;
      final policy = barcodePolicy;
      final started = Stopwatch()..start();
      final CameraFrame frame;
      final BarcodeResult? hit;
      final int scanned;
      List<ScanFrameRecord> frameTable = const [];

      var captureWatch = Stopwatch()..start();
      var current = await captureFrame(
        ref.read(frameSourceProvider),
        CaptureResolution.svga,
        timeout: frameTimeout,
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

      final barcode = hit;

      if (barcode != null) {
        final spoken = _barcodeSpeech(barcode);

        state = TextReadingState(
          phase: TextReadingPhase.done,
          text: '${_barcodeLabel(barcode)}: ${barcode.value}',
          kind: RecognitionKind.barcode,
        );
        final lookup = ref.read(productLookupControllerProvider);
        final doLookup =
            lookup.isActive &&
            barcode.format != 'qrCode' &&
            _productBarcode.hasMatch(barcode.value);

        if (doLookup) {
          // Quick acknowledgement now; the lookup result follows as ONE announcement.
          _speakThenRelease(
            lookupPendingSpeech,
            release,
            followUp: () => _lookupAndShow(lookup, barcode),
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
        }
        _record(
          trigger,
          frame,
          barcode.value,
          kind: RecognitionKind.barcode,
          summary: spoken,
          payload: {'value': barcode.value, 'format': barcode.format},
        );
        return;
      }

      final raw = await ref.read(textReaderProvider).readText(frame.jpegBytes);
      final text = _clean(raw);

      _log(
        'kare=${frame.width}x${frame.height} ${frame.jpegBytes.length}B '
        'ham=${raw.length} temiz=${text.length}',
      );

      if (text.isEmpty) {
        state = const TextReadingState(
          phase: TextReadingPhase.done,
          message: 'Metin bulunamadı.',
        );
        _speakThenRelease('Metin bulunamadı.', release);
        return;
      }

      state = TextReadingState(
        phase: TextReadingPhase.done,
        text: text,
        kind: RecognitionKind.text,
      );
      // Barcode-less text never carries product data, so the offline ingredient
      // scan is the only allergen hint here (no double announcement with a
      // product lookup, which only exists on the barcode path). The text and the
      // profile are not logged.
      final note = allergenTextNote(
        text,
        ref.read(userSettingsControllerProvider).allergenProfile,
      );

      // A date read from the same text is added AFTER the reading (and after
      // the allergen note); it never cuts or replaces the reading.
      final expiry = _expiryNote(text);

      _speakThenRelease(
        _forSpeech(text),
        release,
        source: 'ocr',
        followUp: note == null ? null : () async => note,
        followUpSource: 'alerjen',
        extraNotes: [if (expiry != null) (text: expiry, source: 'skt')],
      );
      _record(trigger, frame, text);
    } catch (error) {
      final message = _messageFor(error);

      _log('HATA $error');
      state = TextReadingState(
        phase: TextReadingPhase.failed,
        message: message,
      );
      _speakThenRelease(message, release);
    }
  }

  static const String _hintKeyPrefix = 'scan:hint:';

  Duration Function() _clockFn() {
    final fake = sessionClock;

    if (fake != null) return fake;

    final watch = Stopwatch()..start();

    return () => watch.elapsed;
  }

  /// One guided session: barcode scan -> product lookup -> (when the lookup gave
  /// no allergen data) ingredients scan -> allergen result. ONE hold covers all
  /// of it; the scanning/lookup part is capped at [sessionCap]. Every spoken
  /// sentence is also in the state, so the screen shows it (no live region).
  Future<void> _guidedSession(
    RecognitionTrigger trigger,
    void Function() release,
  ) async {
    final id = ++_session;
    final policy = barcodePolicy;
    final clock = _clockFn();
    final startedAt = clock();
    Duration elapsed() => clock() - startedAt;
    final started = Stopwatch()..start();

    _runId = id;
    _sessionActive = true;

    final watcher = _watchGlasses(id);

    try {
      final outcome = await _guidedScan(id, policy, clock);

      if (_abortIfNeeded(id, release)) return;

      final last = outcome.lastFrame;

      if (last == null) throw TimeoutException('no frame');

      final hit = outcome.hit;

      _logSession(
        id,
        outcome.frames.length,
        hit != null,
        started.elapsedMilliseconds,
      );
      barcodeSessionObserver?.call(
        BarcodeSession(
          attempts: outcome.frames.length,
          found: hit != null,
          totalMs: started.elapsedMilliseconds,
          width: last.width,
          height: last.height,
          frames: outcome.frames,
        ),
      );

      if (hit == null) {
        // Q1 = A: say it, show it, END. The user double-presses to retry.
        // A hint still waiting must not be spoken after the end sentence.
        _endActive();
        ref
            .read(announcementQueueProvider)
            .dropPending((a) => !a.key.startsWith(_hintKeyPrefix));
        state = const TextReadingState(
          phase: TextReadingPhase.done,
          message: kScanNotFoundSpeech,
        );
        _speakThenRelease(kScanNotFoundSpeech, release, source: 'barkod');

        return;
      }

      // The result is about to be read: hints still waiting are dropped.
      ref
          .read(announcementQueueProvider)
          .dropPending((a) => !a.key.startsWith(_hintKeyPrefix));

      await _afterBarcode(id, trigger, hit, last, release, elapsed, clock);
    } catch (error) {
      if (_abortIfNeeded(id, release)) return;

      _endActive();

      final message = _messageFor(error);

      _log('HATA $error');
      state = TextReadingState(
        phase: TextReadingPhase.failed,
        message: message,
      );
      _speakThenRelease(message, release);
    } finally {
      unawaited(watcher?.cancel());
    }
  }

  void _endActive() => _sessionActive = false;

  /// Glasses power state other than `active` during a session (device
  /// environment only: the phone/mock simulation has no such link).
  StreamSubscription<ModeState>? _watchGlasses(int id) {
    if (ref.read(appEnvironmentProvider) != AppEnvironment.device) return null;

    return ref.read(modePortProvider).states.listen((mode) {
      if (mode.power == PowerState.active || _runId != id) return;

      _disconnectedRun = id;
      _activeScan?.cancel();
    });
  }

  /// True when this run has to stop (and has been closed): cancelled by the
  /// user (silent) or the glasses are gone (one sentence, no OCR of any frame).
  bool _abortIfNeeded(int id, void Function() release) {
    if (_disconnectedRun == id && _runId == id) {
      _endActive();
      _dropSessionSpeech();
      state = const TextReadingState(
        phase: TextReadingPhase.failed,
        message: glassesLostSpeech,
      );
      _speakThenRelease(glassesLostSpeech, release);

      return true;
    }

    if (_runId != id) {
      // cancelSession() already reset the state and the session flag.
      release();

      return true;
    }

    return false;
  }

  Future<void> _afterBarcode(
    int id,
    RecognitionTrigger trigger,
    BarcodeResult barcode,
    CameraFrame frame,
    void Function() release,
    Duration Function() elapsed,
    Duration Function() clock,
  ) async {
    final spoken = _barcodeSpeech(barcode);
    final shown = '${_barcodeLabel(barcode)}: ${barcode.value}';

    state = TextReadingState(
      phase: TextReadingPhase.done,
      text: shown,
      kind: RecognitionKind.barcode,
    );
    _record(
      trigger,
      frame,
      barcode.value,
      kind: RecognitionKind.barcode,
      summary: spoken,
      payload: {'value': barcode.value, 'format': barcode.format},
    );

    final isProduct =
        barcode.format != 'qrCode' && _productBarcode.hasMatch(barcode.value);

    if (!isProduct) {
      _endActive();
      _speakThenRelease(spoken, release, source: 'barkod');
      _logEvent(barcode, 'disabled');

      return;
    }

    final lookup = ref.read(productLookupControllerProvider);

    if (!lookup.isActive) {
      _logEvent(barcode, 'disabled');
      await _ingredientsPhase(
        id,
        trigger,
        release,
        elapsed,
        clock,
        prompt: ingredientsPromptUnavailable,
        barcodeText: shown,
      );

      return;
    }

    _say(lookupPendingSpeech, source: 'urun');

    final answer = await _resolveProduct(lookup, barcode);

    if (_abortIfNeeded(id, release)) return;

    final result = answer.result;
    final profile = ref.read(userSettingsControllerProvider).allergenProfile;

    if (result is ProductFound && result.hasAllergenInfo) {
      _endActive();
      state = TextReadingState(
        phase: TextReadingPhase.done,
        text: shown,
        kind: RecognitionKind.barcode,
        product: result,
      );
      _speakThenRelease(answer.speech ?? '', release, source: 'urun');

      return;
    }

    // Found, but the allergen field is empty: the OFF ingredient text (Turkish
    // first) goes through the same matcher. A hit ends the session; nothing
    // found there is NOT read as "none", the label is scanned next.
    if (result is ProductFound) {
      final offText = result.ingredientsText;

      if (offText != null && offText.trim().isNotEmpty) {
        final analysis = analyzeAllergenText(offText, profile);

        if (analysis.hasHits) {
          final note = allergenResultSpeech(analysis, profile);
          final shownNote = allergenResultScreenText(analysis, profile);
          final name = (result.name?.trim().isNotEmpty ?? false)
              ? '${result.name!.trim()}. '
              : '';

          _endActive();
          state = TextReadingState(
            phase: TextReadingPhase.done,
            text: shown,
            kind: RecognitionKind.barcode,
            product: result,
            allergenNote: shownNote,
          );
          _speakThenRelease('$name$note', release, source: 'urun');

          return;
        }
      }
    }

    await _ingredientsPhase(
      id,
      trigger,
      release,
      elapsed,
      clock,
      prompt: result is ProductNotFound
          ? ingredientsPromptNotFound
          : ingredientsPromptUnavailable,
      barcodeText: shown,
      product: result,
    );
  }

  /// Ingredients scan: guided like the barcode scan, about one frame a second,
  /// one frame in flight. Stops as soon as there is "enough text" (an
  /// ingredients heading or 40 letters), or at the budget.
  Future<void> _ingredientsPhase(
    int id,
    RecognitionTrigger trigger,
    void Function() release,
    Duration Function() elapsed,
    Duration Function() clock, {
    required String prompt,
    required String barcodeText,
    ProductInfoResult? product,
  }) async {
    final profile = ref.read(userSettingsControllerProvider).allergenProfile;
    final collector = _TextCollector();
    final left = sessionCap - elapsed();
    final budget = left < ingredientsBudget ? left : ingredientsBudget;

    state = TextReadingState(
      phase: TextReadingPhase.capturing,
      text: barcodeText,
      kind: RecognitionKind.barcode,
      message: prompt,
      product: product,
    );
    _say(prompt, source: 'bilgi');

    final queue = ref.read(announcementQueueProvider);
    final source = ref.read(frameSourceProvider);
    final reader = ref.read(textReaderProvider);
    final session = ScanSession(
      capture: (timeout) =>
          captureFrame(source, CaptureResolution.svga, timeout: timeout),
      // The session's "hit" is "enough text so far"; the text itself is kept
      // in the collector (lines of all frames, so a turned label adds up).
      scan: (jpeg) async {
        collector.add(await reader.readText(jpeg));

        return hasEnoughText(collector.text)
            ? const [BarcodeResult(value: 'ocr', format: 'ocr')]
            : const <BarcodeResult>[];
      },
      quality: ref.read(frameQualityProvider),
      onHint: (hint) => queue.enqueue(_hint(hint)),
      torch: source is TorchPort ? source as TorchPort : null,
      guidance: ScanGuidance(forText: true),
      wantsCloser: () =>
          collector.letters > 0 && !hasEnoughText(collector.text),
      budget: budget < Duration.zero ? Duration.zero : budget,
      spacing: ingredientsSpacing,
      frameTimeout: frameTimeout,
      log: _devLog,
      id: id,
      clock: clock,
    );

    _activeScan = session;

    final ScanOutcome outcome;

    try {
      outcome = await session.run();
    } finally {
      if (identical(_activeScan, session)) _activeScan = null;
    }

    if (_abortIfNeeded(id, release)) return;

    _endActive();
    ref
        .read(announcementQueueProvider)
        .dropPending((a) => !a.key.startsWith(_hintKeyPrefix));

    final frame = outcome.lastFrame;
    final text = collector.text;

    // Counts only: never the text.
    _devLog(
      '[INGREDIENTS] oturum=$id kare=${outcome.frames.length} '
      'harf=${collector.letters} yeterli=${hasEnoughText(text)}',
    );

    if (collector.letters == 0 || frame == null) {
      state = const TextReadingState(
        phase: TextReadingPhase.done,
        message: kIngredientsNotFoundSpeech,
      );
      _speakThenRelease(kIngredientsNotFoundSpeech, release, source: 'ocr');

      return;
    }

    final analysis = analyzeAllergenText(text, profile);
    final note = allergenResultSpeech(analysis, profile);

    state = TextReadingState(
      phase: TextReadingPhase.done,
      text: text,
      kind: RecognitionKind.text,
      allergenNote: allergenResultScreenText(analysis, profile),
    );
    _record(trigger, frame, text, summary: note);
    _speakThenRelease(note, release, source: 'alerjen');
  }

  Announcement _hint(ScanHint hint) => Announcement(
    key: '$_hintKeyPrefix${scanHintCode(hint)}',
    text: kScanHintTexts[hint]!,
    priority: AnnouncementPriority.normal,
    interruptible: true,
  );

  /// One announcement of the session (critical, exclusive: nothing cuts it).
  void _say(String text, {String? source}) {
    ref
        .read(announcementQueueProvider)
        .enqueue(
          Announcement(
            key: AnnouncementKeyFactory.shared.next('ocr'),
            text: text,
            priority: AnnouncementPriority.critical,
            exclusive: true,
            source: source,
          ),
        );
  }

  /// Runs the barcode part of the guided session (see [ScanSession]) and keeps
  /// it cancellable. Hints are only SPOKEN (through the queue, normal priority,
  /// interruptible): they never cut a result, and they are not put into any live
  /// region, so a screen reader does not read them a second time.
  Future<ScanOutcome> _guidedScan(
    int id,
    BarcodeScanPolicy policy,
    Duration Function() clock,
  ) async {
    final queue = ref.read(announcementQueueProvider);
    final source = ref.read(frameSourceProvider);
    final reader = ref.read(barcodeReaderProvider);
    final session = ScanSession(
      capture: (timeout) =>
          captureFrame(source, CaptureResolution.svga, timeout: timeout),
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
      onHint: (hint) => queue.enqueue(_hint(hint)),
      torch: source is TorchPort ? source as TorchPort : null,
      budget: policy.budget,
      spacing: policy.spacing,
      frameTimeout: frameTimeout,
      log: _devLog,
      id: id,
      clock: clock,
    );

    _activeScan = session;

    try {
      return await session.run();
    } finally {
      if (identical(_activeScan, session)) _activeScan = null;
    }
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

  String _barcodeLabel(BarcodeResult barcode) =>
      barcode.format == 'qrCode' ? 'QR kod' : 'Barkod';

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
    if (error is TimeoutException) return 'Kamera karesi alınamadı.';
    if (error is StateError) {
      // With the glasses there is no "assistant" to start: the link is gone.
      return ref.read(appEnvironmentProvider) == AppEnvironment.device
          ? glassesLostSpeech
          : 'Önce asistanı başlatın.';
    }

    return 'Metin okunamadı.';
  }

  String _clean(String raw) => raw.replaceAll(RegExp(r'\s+'), ' ').trim();

  String _forSpeech(String text) {
    if (text.length <= maxSpokenCharacters) return text;

    final cut = text.lastIndexOf(' ', maxSpokenCharacters);
    final end = cut > 0 ? cut : maxSpokenCharacters;

    return '${text.substring(0, end)}. Metnin devamı ekranda.';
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
    final answer = await _resolveProduct(lookup, barcode);

    if (answer.disabled) return null;

    final result = answer.result;

    // Only update the card if no newer reading replaced this one.
    if (result != null && identical(state, shown)) {
      state = TextReadingState(
        phase: TextReadingPhase.done,
        text: shown.text,
        kind: RecognitionKind.barcode,
        product: result,
      );
    }

    return answer.speech;
  }

  /// The lookup (5 s deadline) with its observer and event-log entries. Never
  /// throws. [result] is null when the lookup is off or gave no answer in time
  /// (then [speech] is the timeout sentence, or null when off).
  Future<({ProductInfoResult? result, String? speech, bool disabled})>
  _resolveProduct(ProductLookupController lookup, BarcodeResult barcode) async {
    try {
      final outcome = await lookup
          .resolve(barcode.value)
          .timeout(lookupTimeout);

      if (outcome == null) {
        _logEvent(barcode, 'disabled');

        return (result: null, speech: null, disabled: true);
      }

      final kind = _outcomeOf(outcome.result);

      productLookupObserver?.call(kind);
      _logEvent(barcode, kind.name);

      return (result: outcome.result, speech: outcome.speech, disabled: false);
    } on TimeoutException {
      productLookupObserver?.call(ProductLookupOutcome.timeout);
      _logEvent(barcode, ProductLookupOutcome.timeout.name);

      return (result: null, speech: lookupTimeoutSpeech, disabled: false);
    } catch (_) {
      productLookupObserver?.call(ProductLookupOutcome.otherFailure);
      _logEvent(barcode, ProductLookupOutcome.otherFailure.name);

      return (result: null, speech: lookupTimeoutSpeech, disabled: false);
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

          if (more != null) {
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

/// Text of the ingredients scan, kept over all frames: a line is added once
/// (folded, so the same line read twice with other OCR noise is not doubled),
/// line breaks stay so the sentences can be told apart.
class _TextCollector {
  final List<String> _lines = [];
  final Set<String> _seen = {};

  void add(String raw) {
    for (final line in raw.split(RegExp(r'[\r\n]+'))) {
      final trimmed = line.trim();

      if (trimmed.isNotEmpty && _seen.add(foldTurkish(trimmed))) {
        _lines.add(trimmed);
      }
    }
  }

  String get text => _lines.join('\n');

  int get letters => RegExp(r'\p{L}', unicode: true).allMatches(text).length;
}

final textReadingControllerProvider =
    NotifierProvider<TextReadingController, TextReadingState>(
      TextReadingController.new,
    );
