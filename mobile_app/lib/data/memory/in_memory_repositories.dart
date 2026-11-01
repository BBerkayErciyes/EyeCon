import '../../domain/entities/persistence.dart';
import '../../domain/ports/repositories.dart';

/// Veritabanı kurulmadan önce (ve testlerde) kullanılan bellek içi depolar.

class InMemorySettingsRepository implements SettingsRepository {
  UserSettings _settings;

  InMemorySettingsRepository([this._settings = const UserSettings()]);

  @override
  Future<UserSettings> load() async => _settings;

  @override
  Future<void> save(UserSettings settings) async => _settings = settings;
}

class InMemoryEventLogRepository implements EventLogRepository {
  final List<EventLogEntry> entries = [];
  int _nextId = 1;

  @override
  Future<int> add(EventLogEntry entry) async {
    final id = _nextId++;

    entries.add(
      EventLogEntry(
        id: id,
        at: entry.at,
        type: entry.type,
        severity: entry.severity,
        payload: entry.payload,
      ),
    );

    return id;
  }

  @override
  Future<List<EventLogEntry>> recent({int limit = 50, EventType? type}) async {
    final matching = entries.where((e) => type == null || e.type == type);

    return matching.toList().reversed.take(limit).toList();
  }

  @override
  Future<void> prune({required DateTime before, int maxRows = 5000}) async {
    entries.removeWhere((e) => e.at.isBefore(before));

    if (entries.length > maxRows) {
      entries.removeRange(0, entries.length - maxRows);
    }
  }
}

class InMemoryRecognitionRepository implements RecognitionRepository {
  final List<RecognitionRecord> records = [];
  int _nextId = 1;

  @override
  Future<int> add(RecognitionRecord record) async {
    final id = _nextId++;

    records.add(
      RecognitionRecord(
        id: id,
        at: record.at,
        kind: record.kind,
        trigger: record.trigger,
        mode: record.mode,
        summary: record.summary,
        payload: record.payload,
        confidence: record.confidence,
        tofLeftMm: record.tofLeftMm,
        tofRightMm: record.tofRightMm,
        latencyMs: record.latencyMs,
      ),
    );

    return id;
  }

  @override
  Future<List<RecognitionRecord>> recent({int limit = 50}) async =>
      records.reversed.take(limit).toList();
}
