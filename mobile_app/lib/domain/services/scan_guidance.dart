import 'frame_quality.dart';
import '../localization/app_language.dart';

/// Spoken while a guided barcode scan has found nothing yet.
enum ScanHint { dark, blurry, glare, turn, backSide }

/// Turkish hint texts, written for the TTS (no digits or abbreviations).
Map<ScanHint, String> get kScanHintTexts => {
  ScanHint.dark: tr('Ortam karanlık.', 'It is dark.'),
  ScanHint.blurry: tr('Biraz uzaklaştırın.', 'Move a little farther away.'),
  ScanHint.glare: tr(
    'Işık yansıyor, ürünü hafifçe eğin.',
    'Light is reflecting, tilt the product slightly.',
  ),
  ScanHint.turn: tr('Ürünü yavaşça çevirin.', 'Turn the product slowly.'),
  ScanHint.backSide: tr(
    'Barkod genelde alt veya arka yüzdedir.',
    'The barcode is usually on the bottom or back.',
  ),
};

/// Spoken when the scan budget ran out; the OCR reading follows.
String get kScanNotFoundSpeech =>
    tr('Barkod bulunamadı.', 'Barcode not found.');

/// Short code of a hint for developer logs (never the text).
String scanHintCode(ScanHint hint) => switch (hint) {
  ScanHint.dark => 'karanlik',
  ScanHint.blurry => 'bulanik',
  ScanHint.glare => 'parlama',
  ScanHint.turn => 'cevir',
  ScanHint.backSide => 'arka_yuz',
};

/// Which hint to speak next during a guided scan (pure state machine: no clock,
/// no timer; the caller passes the time since the scan started).
///
/// Rules:
/// * the same hint is not repeated within [repeatGap];
/// * one hint at a time: no hint within [anyGap] of the previous one;
/// * a quality problem needs the last [qualityFrames] frames to show it
///   (a single bad frame says little); priority dark, blurry, glare;
/// * while a quality problem is showing, no general hint is given;
/// * general hints (lowest priority), each once: [turnAt] and [backSideAt].
///
/// The times are start values; the tone and timing are to be judged on the
/// phone (see docs/hardware_day_checklist.md).
class ScanGuidance {
  final Duration repeatGap;
  final Duration anyGap;
  final Duration turnAt;
  final Duration backSideAt;
  final int qualityFrames;

  final Map<ScanHint, Duration> _lastSaid = {};
  Duration? _lastAny;

  ScanGuidance({
    this.repeatGap = const Duration(seconds: 6),
    this.anyGap = const Duration(seconds: 4),
    this.turnAt = const Duration(seconds: 6),
    this.backSideAt = const Duration(seconds: 10),
    this.qualityFrames = 2,
  });

  /// The hint to speak now, or null. [recent] is the quality of the frames so
  /// far, oldest first; [elapsed] is the time since the scan started. A
  /// returned hint is remembered as said.
  ScanHint? next({
    required List<FrameQuality> recent,
    required Duration elapsed,
  }) {
    final any = _lastAny;

    if (any != null && elapsed - any < anyGap) return null;

    final problem = _qualityProblem(recent);

    if (problem != null) {
      return _canRepeat(problem, elapsed) ? _say(problem, elapsed) : null;
    }

    if (elapsed >= turnAt && !_lastSaid.containsKey(ScanHint.turn)) {
      return _say(ScanHint.turn, elapsed);
    }

    if (elapsed >= backSideAt && !_lastSaid.containsKey(ScanHint.backSide)) {
      return _say(ScanHint.backSide, elapsed);
    }

    return null;
  }

  ScanHint? _qualityProblem(List<FrameQuality> recent) {
    if (recent.length < qualityFrames) return null;

    final last = recent.sublist(recent.length - qualityFrames);

    if (last.every((q) => q.isDark)) return ScanHint.dark;
    if (last.every((q) => q.isBlurry)) return ScanHint.blurry;
    if (last.every((q) => q.hasGlare)) return ScanHint.glare;

    return null;
  }

  bool _canRepeat(ScanHint hint, Duration elapsed) {
    final said = _lastSaid[hint];

    return said == null || elapsed - said >= repeatGap;
  }

  ScanHint _say(ScanHint hint, Duration elapsed) {
    _lastSaid[hint] = elapsed;
    _lastAny = elapsed;

    return hint;
  }
}
