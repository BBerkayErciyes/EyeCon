import 'dart:async';

import '../../domain/entities/persistence.dart';
import '../../domain/ports/repositories.dart';

/// `RecognitionRepository` sarmalayıcısı: kayıt başarıyla yazılınca [added]
/// akışında duyurulur (ana ekran "Son sonuç" kartı için).
class RecognitionFeed implements RecognitionRepository {
  final RecognitionRepository _inner;
  final StreamController<RecognitionRecord> _added =
      StreamController<RecognitionRecord>.broadcast();

  RecognitionFeed(this._inner);

  Stream<RecognitionRecord> get added => _added.stream;

  @override
  Future<int> add(RecognitionRecord record) async {
    final id = await _inner.add(record);

    if (!_added.isClosed) {
      _added.add(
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
    }

    return id;
  }

  @override
  Future<List<RecognitionRecord>> recent({int limit = 50}) =>
      _inner.recent(limit: limit);

  Future<void> dispose() => _added.close();
}
