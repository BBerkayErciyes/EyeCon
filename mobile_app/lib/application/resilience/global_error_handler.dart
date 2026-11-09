import 'package:flutter/foundation.dart';

import '../../domain/entities/failure.dart';
import 'failure_reporter.dart';

/// Single entry point for uncaught errors. Reports a generic, detail-free
/// failure through [FailureReporter] (which rate-limits the announcement) and
/// swallows the error so the app keeps running. The error object itself is
/// never read into any user-visible or logged text.
class GlobalErrorHandler {
  final FailureReporter _reporter;
  final DateTime Function() _clock;

  /// Errors seen / handled (all counted; announcements are rate-limited).
  int handled = 0;

  /// Hard cap so a crash loop cannot spin the reporter: after this many errors
  /// in [burstWindow] further errors are only counted.
  final int burstLimit;
  final Duration burstWindow;
  DateTime? _burstStart;
  int _burstCount = 0;

  GlobalErrorHandler(
    this._reporter, {
    DateTime Function()? clock,
    this.burstLimit = 5,
    this.burstWindow = const Duration(seconds: 10),
  }) : _clock = clock ?? DateTime.now;

  /// Always returns true ("handled").
  bool handle(Object error, StackTrace? stack) {
    handled++;

    final now = _clock();
    final start = _burstStart;

    if (start == null || now.difference(start) > burstWindow) {
      _burstStart = now;
      _burstCount = 0;
    }

    _burstCount++;

    if (_burstCount <= burstLimit) {
      try {
        _reporter.report(
          FailureComponent.unexpected,
          FailureKind.componentUnavailable,
        );
      } catch (_) {
        // Reporting must never throw out of the handler.
      }
    }

    return true;
  }

  /// Hooks Flutter framework and platform-dispatcher errors.
  void install() {
    FlutterError.onError = (details) =>
        handle(details.exception, details.stack);
    PlatformDispatcher.instance.onError = handle;
  }
}
