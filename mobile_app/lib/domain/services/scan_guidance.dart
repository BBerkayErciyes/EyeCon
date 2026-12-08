import 'frame_quality.dart';
import '../localization/app_language.dart';

/// Spoken while a barcode scan has found nothing yet. The app gives no aiming
/// or positioning advice; darkness is the only thing it reports.
enum ScanHint { dark }

/// Turkish hint texts, written for the TTS (no digits or abbreviations).
Map<ScanHint, String> get kScanHintTexts => {
  ScanHint.dark: tr('Ortam karanlık.', 'It is dark.'),
};

/// Spoken when the scan budget ran out; the OCR reading follows.
String get kScanNotFoundSpeech =>
    tr('Barkod bulunamadı.', 'Barcode not found.');

/// Short code of a hint for developer logs (never the text).
String scanHintCode(ScanHint hint) => switch (hint) {
  ScanHint.dark => 'karanlik',
};

/// Which hint to speak next during a scan (pure: no clock, no timer; the caller
/// passes the time since the scan started). The last [qualityFrames] frames
/// must all be dark, and the hint is not repeated within [repeatGap].
class ScanGuidance {
  final Duration repeatGap;
  final int qualityFrames;

  Duration? _lastSaid;

  ScanGuidance({
    this.repeatGap = const Duration(seconds: 6),
    this.qualityFrames = 2,
  });

  /// The hint to speak now, or null. [recent] is the quality of the frames so
  /// far, oldest first. A returned hint is remembered as said.
  ScanHint? next({
    required List<FrameQuality> recent,
    required Duration elapsed,
  }) {
    if (recent.length < qualityFrames) return null;

    final dark = recent
        .sublist(recent.length - qualityFrames)
        .every((q) => q.isDark);
    final said = _lastSaid;

    if (!dark || (said != null && elapsed - said < repeatGap)) return null;

    _lastSaid = elapsed;

    return ScanHint.dark;
  }
}
