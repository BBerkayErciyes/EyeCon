// Read-only observation hooks for the developer screen (like `captureObserver`).
// They never influence behaviour; null means nothing is observed. No barcode
// number is ever passed through them.

/// Outcome class of one product lookup.
enum ProductLookupOutcome {
  found,
  notFound,
  networkUnavailable,
  timeout,
  otherFailure,
}

/// One barcode scan (read from a frame): how long it took and whether a barcode
/// was found.
void Function(Duration elapsed, bool found)? barcodeScanObserver;

/// One frame of a guided scan session: numeric quality values, timings and the
/// result class only. Never the image, the barcode value or any text.
class ScanFrameRecord {
  final int index;

  /// Null when the frame could not be measured.
  final double? blur;
  final double? brightness;
  final double? glare;

  /// `ok`, `blurry`, `dark`, `glare`, or `-` when not measured.
  final String kind;
  final int captureMs;
  final int scanMs;
  final int analysisMs;

  /// `yok`, `bulundu` or `hata`.
  final String result;

  const ScanFrameRecord({
    required this.index,
    this.blur,
    this.brightness,
    this.glare,
    this.kind = '-',
    this.captureMs = 0,
    this.scanMs = 0,
    this.analysisMs = 0,
    this.result = 'yok',
  });
}

/// One barcode/text reading session (all attempts of one button press).
class BarcodeSession {
  final int attempts;
  final bool found;
  final int totalMs;

  /// Size of the last captured frame.
  final int width;
  final int height;

  /// Per-frame table of a guided session; empty for the plain retry policy.
  final List<ScanFrameRecord> frames;

  const BarcodeSession({
    required this.attempts,
    required this.found,
    required this.totalMs,
    required this.width,
    required this.height,
    this.frames = const [],
  });
}

void Function(BarcodeSession session)? barcodeSessionObserver;

/// One finished product lookup.
void Function(ProductLookupOutcome outcome)? productLookupObserver;

/// One lookup answered from the cache (no network).
void Function()? productCacheHitObserver;
