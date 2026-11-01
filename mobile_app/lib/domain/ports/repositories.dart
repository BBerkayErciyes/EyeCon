import '../entities/persistence.dart';

abstract class SettingsRepository {
  /// Kayıt yoksa varsayılan ayarlar.
  Future<UserSettings> load();

  Future<void> save(UserSettings settings);
}

abstract class EventLogRepository {
  /// Eklenen satırın kimliği.
  Future<int> add(EventLogEntry entry);

  /// En yeni önce.
  Future<List<EventLogEntry>> recent({int limit = 50, EventType? type});

  /// `before`'dan eski satırları ve `maxRows` üstündeki en eskileri siler.
  Future<void> prune({required DateTime before, int maxRows = 5000});
}

abstract class RecognitionRepository {
  Future<int> add(RecognitionRecord record);

  /// En yeni önce.
  Future<List<RecognitionRecord>> recent({int limit = 50});
}
