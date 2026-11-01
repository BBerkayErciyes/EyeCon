import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/device/paired_device_store.dart';
import '../../application/logging/event_logger.dart';
import '../../data/memory/in_memory_device_repository.dart';
import '../../data/memory/in_memory_repositories.dart';
import '../../domain/ports/device_repository.dart';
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

final deviceRepositoryProvider = Provider<DeviceRepository>(
  (ref) => InMemoryDeviceRepository(),
);

/// Gözlük parolası gibi gizli değerler. `main()` Keystore/Keychain ile geçersiz kılar.
final secretStoreProvider = Provider<SecretStore>(
  (ref) => InMemorySecretStore(),
);

final pairedDeviceStoreProvider = Provider<PairedDeviceStore>(
  (ref) => PairedDeviceStore(
    devices: ref.watch(deviceRepositoryProvider),
    secrets: ref.watch(secretStoreProvider),
  ),
);

final eventLoggerProvider = Provider<EventLogger>(
  (ref) => EventLogger(ref.watch(eventLogRepositoryProvider)),
);
