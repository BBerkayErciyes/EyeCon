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

/// One finished product lookup.
void Function(ProductLookupOutcome outcome)? productLookupObserver;

/// One lookup answered from the cache (no network).
void Function()? productCacheHitObserver;
