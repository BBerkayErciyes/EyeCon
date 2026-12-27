import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/pipeline/detector_arbiter.dart';
import '../../data/phone/vision_distance_estimator.dart';
import '../../data/vision/asset_model_variants.dart';
import '../../data/vision/policy_detector.dart';
import '../../data/vision/scaled_detector.dart';
import '../../data/vision/tflite_metadata.dart';
import '../../data/vision/vision_config.dart';
import '../../domain/services/detection_policy.dart';
import '../../data/vision/vision_model_manager.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../domain/entities/model_profile.dart';
import '../../domain/entities/model_variant.dart';
import '../../domain/entities/operating_mode.dart';
import '../../domain/ports/object_detector_port.dart';
import '../app_environment.dart';
import 'metrics_providers.dart';

/// Engel eşikleri ve sınıf listeleri. `main()` `assets/config/detection_policy.json`
/// ile geçersiz kılar; testlerde varsayılan kullanılır.
final detectionPolicyProvider = Provider<DetectionPolicy>(
  (ref) => DetectionPolicy.defaults,
);

/// Asistan başlarken gözlenen düşük pil geçersiz kılması (profil seçimi için).
final profileOverrideProvider = StateProvider<ModeOverride>(
  (ref) => ModeOverride.none,
);

/// True on iOS (Core ML models); tests override it.
final isIosPlatformProvider = Provider<bool>((ref) => Platform.isIOS);

/// Profiles whose model is bundled on this platform (the selector lists only
/// these). iOS hides try6/try7 until their Core ML packages exist.
final availableModelProfilesProvider = Provider<List<ModelProfile>>(
  (ref) =>
      ModelProfile.availableProfiles(isIOS: ref.watch(isIosPlatformProvider)),
);

/// Ayarlardan ve güç modundan ÇÖZÜLEN profil: otomatik açıkken
/// `powerModeProfiles` (Saver/düşük pil: fast, Home/Full: balanced), kapalıyken
/// elle sabitlenen profil. `accurate` yalnızca elle gelir.
final resolvedModelProfileProvider = Provider<ModelProfile>((ref) {
  final auto = ref.watch(
    userSettingsControllerProvider.select((s) => s.modelProfileAuto),
  );
  final pinned = ref.watch(
    userSettingsControllerProvider.select((s) => s.modelProfile),
  );

  // A saved profile that is not bundled on this platform resolves to balanced.
  if (!auto) {
    return pinned.resolvedFor(isIOS: ref.watch(isIosPlatformProvider));
  }

  return ref
      .watch(detectionPolicyProvider)
      .profileForMode(
        ref.watch(
              userSettingsControllerProvider.select((s) => s.lastUserMode),
            ) ??
            OperatingMode.home, // nothing picked: the balanced profile
        ref.watch(profileOverrideProvider),
      );
});

/// Asistan çalışırken profil SABİTLENİR: mod/pil değişse de çalışan model değişmez
/// (yeni profil bir sonraki Başlat'ta uygulanır). Boşta null.
final modelProfileLatchProvider = StateProvider<ModelProfile?>((ref) => null);

/// Gerçekte kullanılan profil: asistan çalışırken sabitlenmiş, değilse çözülen.
final modelProfileProvider = Provider<ModelProfile>(
  (ref) =>
      ref.watch(modelProfileLatchProvider) ??
      ref.watch(resolvedModelProfileProvider),
);

/// Seçili profilin eşik geçersiz kılmaları uygulanmış politika.
final activePolicyProvider = Provider<DetectionPolicy>(
  (ref) => ref
      .watch(detectionPolicyProvider)
      .forProfile(ref.watch(modelProfileProvider)),
);

/// Geliştirici anahtarı "Tüm tespitleri göster": ham adayların hepsini çizer.
/// Kalıcı değildir; uygulama açılışında her zaman kapalıdır.
final showAllDetectionsProvider = StateProvider<bool>((ref) => false);

/// The variant is latched with the profile while the assistant runs: choosing a profile
/// clears the stored variant, and following that at once would dispose the running
/// detector and pipeline. A record, because "no variant" (null file) is latched too.
final modelVariantLatchProvider = StateProvider<({String? file})?>(
  (ref) => null,
);

/// Geliştirici panelinden seçilen `variants/` dosyası (null = profil varsayılanı).
/// Asistan çalışırken başlatmadaki değerde sabittir.
final modelVariantFileProvider = Provider<String?>((ref) {
  final latch = ref.watch(modelVariantLatchProvider);

  if (latch != null) return latch.file;

  return ref.watch(
    userSettingsControllerProvider.select((settings) => settings.modelVariant),
  );
});

/// Gerçekte yüklenen model dosyası (asset yolu): seçili varyant, yoksa profilin modeli.
final activeModelPathProvider = Provider<String>(
  (ref) => ref
      .watch(detectionPolicyProvider)
      .modelPathFor(
        ref.watch(modelProfileProvider),
        variantFile: ref.watch(modelVariantFileProvider),
      ),
);

/// Günlüklerde ([BENCH], [METRICS], [DETECT]) yazılan etkin model adı: `yolo26n_int8`.
final activeModelNameProvider = Provider<String>(
  (ref) => DetectionPolicy.modelNameOf(ref.watch(activeModelPathProvider)),
);

/// Geliştirici anahtarı "Güven ölçeği": açılışta JSON'daki `confidenceScale.enabled`
/// (varsayılan kapalı). Kalıcı değildir.
final confidenceScaleEnabledProvider = StateProvider<bool>(
  (ref) => ref.read(detectionPolicyProvider).confidenceScaleEnabled,
);

/// Etkin güven ölçeği; anahtar kapalıyken her model için 1.0.
final activeConfidenceScaleProvider = Provider<double>(
  (ref) => ref
      .watch(detectionPolicyProvider)
      .confidenceScaleFor(
        ref.watch(activeModelNameProvider),
        enabled: ref.watch(confidenceScaleEnabledProvider),
      ),
);

final modelVariantSourceProvider = Provider<ModelVariantSource>(
  (ref) => AssetModelVariantSource(),
);

/// Pakette gerçekten bulunan `variants/*.tflite` dosyaları (ad + boyut).
final availableModelVariantsProvider =
    FutureProvider.autoDispose<List<ModelVariant>>(
      (ref) => ref.read(modelVariantSourceProvider).list(),
    );

/// Bir model dosyasının metadata'sı (giriş boyutu...) — benchmark için.
final modelMetadataReaderProvider =
    Provider<Future<TfliteMetadata?> Function(String assetPath)>(
      (ref) => readModelMetadata,
    );

final visionConfigProvider = Provider<VisionConfig>(
  (ref) => VisionConfig.fromPolicy(
    ref.watch(detectionPolicyProvider),
    ref.watch(modelProfileProvider),
    variantFile: ref.watch(modelVariantFileProvider),
  ),
);

/// Ham YOLO dedektörü. Sahibi `visionDistanceEstimatorProvider` (phone) ya da
/// `objectDetectorProvider` (diğer ortamlar) olduğundan kapatmayı onlar yapar.
final _rawDetectorProvider = Provider<ObjectDetectorPort>((ref) {
  final scale = ref.watch(activeConfidenceScaleProvider);
  final model = VisionModelManager(
    config: ref.watch(visionConfigProvider),
    log: ref.read(metricsLogProvider),
  );

  return PolicyDetector(
    // Ölçek 1.0 iken sarmalayıcı yok: varsayılan davranış birebir aynı.
    scale == 1.0 ? model : ScaledDetector(model, scale),
    ref.watch(activePolicyProvider),
    // Gerçek ToF olmayan telefon modunda Danger bandı kutudan tahmin edilir;
    // gözlükte Danger zaten ToF'tan gelir (füzyon, sınıf doğrulamasından bağımsız).
    distanceMm: ref.watch(appEnvironmentProvider) == AppEnvironment.phone
        ? const BoxDistanceModel().estimateMm
        : null,
  );
});

/// Builds the YOLO model for a config (overridable in tests).
final devVisionModelFactoryProvider =
    Provider<ObjectDetectorPort Function(VisionConfig config)>(
      (ref) =>
          (config) => VisionModelManager(
            config: config,
            log: ref.read(metricsLogProvider),
          ),
    );

/// The developer screen's own detector for the phone-camera YOLO test: the ACTIVE model
/// ([visionConfigProvider]: profile, variant) with the active policy and confidence scale, like
/// the assistant's, but a separate instance (the assistant's detector is never used or
/// disposed). Rebuilt, so the new model is loaded, when the profile or variant changes.
final devPhoneDetectorProvider = Provider.autoDispose<ObjectDetectorPort>((
  ref,
) {
  final scale = ref.watch(activeConfidenceScaleProvider);
  final model = ref.watch(devVisionModelFactoryProvider)(
    ref.watch(visionConfigProvider),
  );
  final detector = PolicyDetector(
    scale == 1.0 ? model : ScaledDetector(model, scale),
    ref.watch(activePolicyProvider),
  );

  ref.onDispose(detector.dispose);

  return detector;
});

/// Phone-Only modda dedektörü sarar ve tespitlerden sol/sağ mesafe okuması
/// üretir. Hem dedektör hem mesafe sensörü olarak aynı örnek kullanılır.
final visionDistanceEstimatorProvider = Provider<VisionBasedDistanceEstimator>((
  ref,
) {
  final estimator = VisionBasedDistanceEstimator(
    inner: ref.watch(_rawDetectorProvider),
  );

  ref.onDispose(estimator.dispose);

  return estimator;
});

final objectDetectorProvider = Provider<ObjectDetectorPort>((ref) {
  if (ref.watch(appEnvironmentProvider) == AppEnvironment.phone) {
    return ref.watch(visionDistanceEstimatorProvider);
  }

  final detector = ref.watch(_rawDetectorProvider);

  ref.onDispose(detector.dispose);

  return detector;
});

/// Glasses only: the frame stream and button-initiated recognition share one detector.
/// Other environments keep using the plain detector, unchanged.
final detectorArbiterProvider = Provider<DetectorArbiter?>((ref) {
  if (ref.watch(appEnvironmentProvider) != AppEnvironment.device) return null;

  return DetectorArbiter(ref.watch(objectDetectorProvider));
});

final streamDetectorProvider = Provider<ObjectDetectorPort>(
  (ref) =>
      ref.watch(detectorArbiterProvider)?.stream ??
      ref.watch(objectDetectorProvider),
);

final userDetectorProvider = Provider<ObjectDetectorPort>(
  (ref) =>
      ref.watch(detectorArbiterProvider)?.user ??
      ref.watch(objectDetectorProvider),
);
