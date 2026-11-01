import 'dart:async';

import '../../domain/entities/persistence.dart';
import '../../domain/ports/repositories.dart';

/// Olay günlüğüne ateşle-unut yazar. Depo hatası uygulamanın akışını (ör. SOS)
/// asla engellemez.
class EventLogger {
  final EventLogRepository _repository;
  final DateTime Function() _clock;

  EventLogger(this._repository, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  void log(
    EventType type, {
    EventSeverity severity = EventSeverity.info,
    Map<String, Object?> payload = const {},
  }) {
    unawaited(
      _repository
          .add(
            EventLogEntry(
              at: _clock(),
              type: type,
              severity: severity,
              payload: payload,
            ),
          )
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }
}
