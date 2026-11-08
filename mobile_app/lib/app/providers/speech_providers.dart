import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/pipeline/obstacle_reporter.dart';
import '../../application/settings/scaled_haptic_port.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../application/speech/announcement_hold.dart';
import '../../application/speech/announcement_queue.dart';
import '../../domain/services/obstacle_announcement_policy.dart';
import '../app_environment.dart';
import '../../data/speech/flutter_tts_engine.dart';
import '../../domain/ports/tts_port.dart';
import 'device_providers.dart';
import 'phone_providers.dart';
import 'persistence_providers.dart';
import 'pipeline_providers.dart';
import 'search_providers.dart';

final ttsProvider = Provider<TtsPort>((ref) => FlutterTtsEngine());

final announcementQueueProvider = Provider<AnnouncementQueue>((ref) {
  final queue = AnnouncementQueue(tts: ref.watch(ttsProvider));

  ref.onDispose(queue.dispose);

  return queue;
});

/// Metin/barkod okuması sürerken engel anonslarını bekletir.
final announcementHoldProvider = Provider<AnnouncementHold>(
  (ref) => AnnouncementHold(),
);

/// Başlatma (`start()`) uygulama açılışındaki kontrolcünün işidir.
final obstacleReporterProvider = Provider<ObstacleReporter>((ref) {
  final reporter = ObstacleReporter(
    reports: ref.watch(obstaclePipelineProvider).reports,
    haptic: ScaledHapticPort(
      ref.watch(hapticProvider),
      () => ref.read(userSettingsControllerProvider).hapticIntensity,
    ),
    logger: ref.watch(eventLoggerProvider),
    debugLog: kDebugMode ? debugPrint : null,
    // Glasses only: phone and mock modes keep announcing every vision report.
    announcementPolicy:
        ref.watch(appEnvironmentProvider) == AppEnvironment.device
        ? ObstacleAnnouncementPolicy(debugLog: kDebugMode ? debugPrint : null)
        : null,
    announcements: ref.watch(announcementQueueProvider),
    // Her raporda güncel değer okunur; arama modu çalışırken değiştirilebilir.
    searchTarget: () => ref.read(searchTargetProvider)?.className,
    isHeld: () => ref.read(announcementHoldProvider).active,
    distanceOf: ref.watch(detectionDistanceProvider),
  );

  ref.onDispose(reporter.stop);

  return reporter;
});
