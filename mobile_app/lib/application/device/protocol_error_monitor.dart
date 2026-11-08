import 'dart:async';

import '../../domain/entities/persistence.dart';
import '../logging/event_logger.dart';

/// Listens to the link's `protocolErrors` (a known message type that is too short
/// or has bad bytes; the connection stays open, spec §3) and writes them to the
/// event log. Nothing is spoken: a version mismatch (close 4001) is a connection
/// state and is already announced by `AssistantController` ("Gözlük yazılımı bu
/// uygulamayla uyumlu değil ...").
///
/// PROPOSAL (spec silent on rates): the first error is logged at once, later ones
/// at most once per [logInterval] with the number suppressed in between, so a
/// misbehaving firmware cannot flood the event log.
class ProtocolErrorMonitor {
  final Stream<FormatException> _errors;
  final EventLogger _logger;
  final DateTime Function() _clock;
  final Duration logInterval;

  StreamSubscription<FormatException>? _subscription;
  DateTime? _lastLoggedAt;

  /// All protocol errors since [start].
  int total = 0;

  /// Errors not written to the log since the last written one.
  int suppressed = 0;

  ProtocolErrorMonitor({
    required Stream<FormatException> errors,
    required EventLogger logger,
    DateTime Function()? clock,
    this.logInterval = const Duration(seconds: 60),
  }) : _errors = errors,
       _logger = logger,
       _clock = clock ?? DateTime.now;

  void start() {
    if (_subscription != null) return;

    total = 0;
    suppressed = 0;
    _lastLoggedAt = null;
    _subscription = _errors.listen(_onError);
  }

  Future<void> stop() async {
    final subscription = _subscription;

    _subscription = null;
    unawaited(subscription?.cancel());
  }

  void _onError(FormatException error) {
    total++;

    final now = _clock();
    final last = _lastLoggedAt;

    if (last != null && now.difference(last) < logInterval) {
      suppressed++;
      return;
    }

    _logger.log(
      EventType.error,
      severity: EventSeverity.warning,
      payload: {
        'source': 'protocol',
        'message': error.message,
        'total': total,
        'suppressed': suppressed,
      },
    );
    _lastLoggedAt = now;
    suppressed = 0;
  }
}
