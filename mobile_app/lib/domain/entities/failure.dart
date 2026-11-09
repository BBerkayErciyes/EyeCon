/// Which part of the phone side failed. Never carries details (no stack
/// trace, path, barcode, SSID or password): only this coarse label may be
/// announced or logged.
enum FailureComponent { detector, ocr, tts, database, camera, unexpected }

/// How serious a failure is for the user.
enum FailureKind {
  /// One request failed; the next one may work. Counted, not announced.
  recoverable,

  /// The component cannot be used until it recovers. Announced once and shown
  /// on the status card; other components keep working.
  componentUnavailable,

  /// Startup could not complete (database/model). Announced once; the app
  /// continues with defaults where it can.
  fatalStartup,
}
