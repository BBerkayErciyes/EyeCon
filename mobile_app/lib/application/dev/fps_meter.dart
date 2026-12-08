import 'dart:collection';

/// Events per second over a sliding window, measured on the phone (not by the glasses).
///
/// fps = (events in window - 1) / time between the first and the last event in the window;
/// `null` until two events are inside the window, so a stalled stream shows "no data"
/// instead of a stale number.
class FpsMeter {
  final Duration window;
  final Queue<DateTime> _events = Queue<DateTime>();
  int _total = 0;

  FpsMeter({this.window = const Duration(seconds: 2)});

  /// Events recorded since creation or the last [reset].
  int get total => _total;

  void record(DateTime at) {
    _events.addLast(at);
    _total++;
    _trim(at);
  }

  double? fps(DateTime now) {
    _trim(now);

    if (_events.length < 2) return null;

    final span = _events.last.difference(_events.first);

    if (span <= Duration.zero) return null;

    return (_events.length - 1) /
        (span.inMicroseconds / Duration.microsecondsPerSecond);
  }

  void reset() {
    _events.clear();
    _total = 0;
  }

  void _trim(DateTime now) {
    final cutoff = now.subtract(window);

    while (_events.isNotEmpty && _events.first.isBefore(cutoff)) {
      _events.removeFirst();
    }
  }
}
