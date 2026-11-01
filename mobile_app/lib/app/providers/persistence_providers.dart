import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/logging/event_logger.dart';
import '../../data/memory/in_memory_repositories.dart';
import '../../domain/ports/repositories.dart';

/// Varsayılanlar bellek içidir (testler ve veritabanı açılmadan önce).
/// `main()` SQLite depolarıyla geçersiz kılar.
final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => InMemorySettingsRepository(),
);

final eventLogRepositoryProvider = Provider<EventLogRepository>(
  (ref) => InMemoryEventLogRepository(),
);

final recognitionRepositoryProvider = Provider<RecognitionRepository>(
  (ref) => InMemoryRecognitionRepository(),
);

final eventLoggerProvider = Provider<EventLogger>(
  (ref) => EventLogger(ref.watch(eventLogRepositoryProvider)),
);
