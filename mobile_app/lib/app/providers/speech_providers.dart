import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/pipeline/obstacle_reporter.dart';
import '../../application/settings/scaled_haptic_port.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../application/speech/announcement_hold.dart';
import '../../application/speech/announcement_queue.dart';
import '../../application/speech/speech_activity.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/services/obstacle_announcement_policy.dart';
import '../app_environment.dart';
import '../../data/speech/flutter_tts_engine.dart';
import '../../domain/entities/haptic_command.dart';
import '../../domain/ports/tts_port.dart';
import 'device_providers.dart';
import 'phone_providers.dart';
import 'persistence_providers.dart';
import 'pipeline_providers.dart';
import 'search_providers.dart';

final ttsProvider = Provider<TtsPort>((ref) => FlutterTtsEngine());

/// Read-only speaking / progress state fed by the TTS events.
final speechActivityProvider =
    StateNotifierProvider<SpeechActivityNotifier, SpeechActivity>(
      (ref) => SpeechActivityNotifier(ref.watch(ttsProvider).events),
    );

/// Is the TTS speaking right now.
final isSpeakingProvider = Provider<bool>(
  (ref) => ref.watch(speechActivityProvider.select((a) => a.speaking)),
);

/// True while the utterance being spoken is a text/barcode reading.
final textReadingSpeechProvider =
    StateNotifierProvider<TextReadingSpeechFlag, bool>(
      (ref) => TextReadingSpeechFlag(
        ref
            .watch(announcementQueueProvider)
            .started
            .map((e) => e.announcement.key),
        ref.watch(ttsProvider).events,
      ),
    );

/// The text reading is being spoken right now (not any other announcement).
final isReadingTextProvider = Provider<bool>(
  (ref) =>
      ref.watch(textReadingSpeechProvider) && ref.watch(isSpeakingProvider),
);

/// Character-based progress (0..1) of the text reading only; 0 while another
/// announcement is spoken. No durations.
final readingProgressProvider = Provider<double>(
  (ref) => ref.watch(isReadingTextProvider)
      ? ref.watch(speechActivityProvider.select((a) => a.progress))
      : 0.0,
);

final announcementQueueProvider = Provider<AnnouncementQueue>((ref) {
  final queue = AnnouncementQueue(
    tts: ref.watch(ttsProvider),
    speechEnabled: () => ref.read(userSettingsControllerProvider).speechEnabled,
  );

  ref.onDispose(queue.dispose);

  return queue;
});

/// Metin/barkod okuması sürerken engel anonslarını bekletir.
final announcementHoldProvider = Provider<AnnouncementHold>(
  (ref) => AnnouncementHold(),
);

/// Plays one vibration the user asked for ("Uyarıyı dene"), even with vibration
/// off: on the glasses when they are connected, otherwise on the phone. False
/// when it could not be played.
final Provider<Future<bool> Function(HapticCommand)> tryHapticProvider =
    Provider<Future<bool> Function(HapticCommand)>(
      (ref) => (command) async {
        final onGlasses =
            ref.read(appEnvironmentProvider) == AppEnvironment.device &&
            ref.read(deviceConnectionProvider).state ==
                DeviceConnectionState.connected;

        try {
          await ScaledHapticPort(
            onGlasses
                ? ref.read(hapticProvider)
                : ref.read(phoneHapticAdapterProvider),
            () => ref.read(userSettingsControllerProvider).hapticIntensity,
          ).send(command);

          return true;
        } catch (_) {
          return false;
        }
      },
    );

/// Voices the phone has for the app language.
final ttsVoicesProvider = FutureProvider.autoDispose<List<String>>((ref) {
  ref.watch(userSettingsControllerProvider.select((s) => s.language));

  return ref.watch(ttsProvider).voices();
});

/// The haptic port with the user's vibration strength and switch applied.
final scaledHapticProvider = Provider<HapticPort>(
  (ref) => ScaledHapticPort(
    ref.watch(hapticProvider),
    () => ref.read(userSettingsControllerProvider).hapticIntensity,
    enabled: () => ref.read(userSettingsControllerProvider).vibrationEnabled,
  ),
);

/// Başlatma (`start()`) uygulama açılışındaki kontrolcünün işidir.
final obstacleReporterProvider = Provider<ObstacleReporter>((ref) {
  final reporter = ObstacleReporter(
    reports: ref.watch(obstaclePipelineProvider).reports,
    haptic: ref.watch(scaledHapticProvider),
    logger: ref.watch(eventLoggerProvider),
    debugLog: kDebugMode ? debugPrint : null,
    // Glasses and phone: unchanged obstacles are not repeated on every report.
    // Phone mode also announces a class change (YOLO labels) on the same band.
    // Mock mode keeps announcing every vision report.
    announcementPolicy: switch (ref.watch(appEnvironmentProvider)) {
      AppEnvironment.device => ObstacleAnnouncementPolicy(
        debugLog: kDebugMode ? debugPrint : null,
      ),
      AppEnvironment.phone => ObstacleAnnouncementPolicy(
        classChangeInterval: kObstacleClassChangeMinInterval,
        debugLog: kDebugMode ? debugPrint : null,
      ),
      AppEnvironment.mock => null,
    },
    announcements: ref.watch(announcementQueueProvider),
    // Her raporda güncel değer okunur; arama modu çalışırken değiştirilebilir.
    searchTarget: () => ref.read(searchTargetProvider)?.className,
    isHeld: () => ref.read(announcementHoldProvider).active,
    distanceOf: ref.watch(detectionDistanceProvider),
  );

  ref.onDispose(reporter.stop);

  return reporter;
});
