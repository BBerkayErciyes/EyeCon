import 'dart:async';

import '../../domain/entities/persistence.dart';
import '../../domain/ports/repositories.dart';

/// Olay günlüğüne ateşle-unut yazar. Depo hatası uygulamanın akışını (ör. SOS)
/// asla engellemez.
class EventLogger {
  final EventLogRepository _repository;
  final DateTime Function() _clock;
  final StreamController<EventLogEntry> _logged =
      StreamController<EventLogEntry>.broadcast();

  EventLogger(this._repository, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  /// Başarıyla yazılan satırlar (ana ekran "Son etkinlikler" için).
  Stream<EventLogEntry> get logged => _logged.stream;

  Future<void> dispose() => _logged.close();

  void log(
    EventType type, {
    EventSeverity severity = EventSeverity.info,
    Map<String, Object?> payload = const {},
  }) {
    final entry = EventLogEntry(
      at: _clock(),
      type: type,
      severity: severity,
      payload: payload,
    );

    unawaited(
      _repository.add(entry).then<void>(
        (id) {
          if (!_logged.isClosed) {
            _logged.add(
              EventLogEntry(
                id: id,
                at: entry.at,
                type: type,
                severity: severity,
                payload: payload,
              ),
            );
          }
        },
        onError: (Object _) {},
      ),
    );
  }
}
