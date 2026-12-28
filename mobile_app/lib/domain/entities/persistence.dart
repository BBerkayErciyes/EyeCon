import 'app_appearance.dart';
import '../localization/app_language.dart';
import 'model_profile.dart';
import 'operating_mode.dart';

export 'app_appearance.dart';

/// `UserSettings` tablosunun tek satırı.
class UserSettings {
  /// Konuşma hızı (flutter_tts değeri; 0.5 normal).
  final double ttsRate;

  /// 0..1
  final double ttsVolume;

  /// Titreşim şiddeti çarpanı, yüzde (10..100).
  final int hapticIntensity;

  /// `null` = the user never picked a mode: the app then sends none to the glasses, which
  /// boot in Saver (obstacle warnings on).
  final OperatingMode? lastUserMode;

  final String emergencyName;
  final String emergencyNumber;

  /// Kişi doğrulandığında dolar; boşsa SOS araması yapılmaz.
  final DateTime? emergencyVerifiedAt;

  /// Elle seçilen model profili; yalnızca [modelProfileAuto] KAPALIYKEN kullanılır.
  /// `accurate` ancak buradan (elle) seçilebilir.
  final ModelProfile modelProfile;

  /// Açıkken profil güç moduna göre seçilir (Saver/düşük pil: fast, Home/Full:
  /// balanced); [modelProfile] yok sayılır. Varsayılan açık.
  final bool modelProfileAuto;

  /// Kamera çözünürlüğü (geliştirici ayarı).
  final CapturePreset capturePreset;

  /// `assets/models/variants/` altından seçilen dosya adı (ör.
  /// `yolo26s_int8.tflite`); null = profilin varsayılan modeli.
  final String? modelVariant;

  /// İlk açılış kurulumu tamamlandı mı (bir kez çalışır).
  final bool onboardingDone;

  /// Screen appearance. Both choices are high contrast; light is the default.
  final AppAppearance appearance;

  /// Geliştirici modu (sürüm numarasına 7 dokunuşla açılır).
  final bool developerMode;

  /// Developer: show the "Son kare" card (latest glasses frame) on the device home screen.
  /// Effective only in debug/profile builds; the card is never built in release.
  final bool framePreviewEnabled;

  /// "Ürün bilgisi sorgusu": the barcode number is sent to a third party
  /// (Open Food Facts), so it is OFF by default.
  final bool productLookupEnabled;

  /// Allergens the user wants warnings for: normalized Open Food Facts tags
  /// (`en:milk`). No screen yet.
  final List<String> allergenProfile;

  /// Spoken announcements. Off: only SOS and a lost connection are spoken, and
  /// what the user asks to hear.
  final bool speechEnabled;

  /// Vibration commands from the phone. The glasses' own obstacle reflex never
  /// depends on it.
  final bool vibrationEnabled;

  /// Name of the chosen speech voice; null is the phone's default voice.
  final String? ttsVoice;

  /// App and speech language.
  final AppLanguage language;

  const UserSettings({
    this.language = AppLanguage.tr,
    this.ttsRate = 0.65,
    this.ttsVolume = 1.0,
    this.hapticIntensity = 100,
    this.lastUserMode,
    this.emergencyName = '',
    this.emergencyNumber = '',
    this.emergencyVerifiedAt,
    this.modelProfile = ModelProfile.balanced,
    this.modelProfileAuto = true,
    this.capturePreset = CapturePreset.medium,
    this.modelVariant,
    this.onboardingDone = false,
    this.appearance = AppAppearance.light,
    this.developerMode = false,
    this.framePreviewEnabled = true,
    this.productLookupEnabled = false,
    this.allergenProfile = const [],
    this.speechEnabled = true,
    this.vibrationEnabled = true,
    this.ttsVoice,
  });

  bool get hasVerifiedContact =>
      emergencyNumber.isNotEmpty && emergencyVerifiedAt != null;

  UserSettings copyWith({
    AppLanguage? language,
    double? ttsRate,
    double? ttsVolume,
    int? hapticIntensity,
    OperatingMode? lastUserMode,
    String? emergencyName,
    String? emergencyNumber,
    DateTime? emergencyVerifiedAt,
    bool clearVerification = false,
    ModelProfile? modelProfile,
    bool? modelProfileAuto,
    CapturePreset? capturePreset,
    String? modelVariant,
    bool clearModelVariant = false,
    bool? onboardingDone,
    AppAppearance? appearance,
    bool? developerMode,
    bool? framePreviewEnabled,
    bool? productLookupEnabled,
    List<String>? allergenProfile,
    bool? speechEnabled,
    bool? vibrationEnabled,
    String? ttsVoice,
    bool clearTtsVoice = false,
  }) {
    return UserSettings(
      language: language ?? this.language,
      ttsRate: ttsRate ?? this.ttsRate,
      ttsVolume: ttsVolume ?? this.ttsVolume,
      hapticIntensity: hapticIntensity ?? this.hapticIntensity,
      lastUserMode: lastUserMode ?? this.lastUserMode,
      emergencyName: emergencyName ?? this.emergencyName,
      emergencyNumber: emergencyNumber ?? this.emergencyNumber,
      emergencyVerifiedAt: clearVerification
          ? null
          : (emergencyVerifiedAt ?? this.emergencyVerifiedAt),
      modelProfile: modelProfile ?? this.modelProfile,
      modelProfileAuto: modelProfileAuto ?? this.modelProfileAuto,
      capturePreset: capturePreset ?? this.capturePreset,
      modelVariant: clearModelVariant
          ? null
          : (modelVariant ?? this.modelVariant),
      onboardingDone: onboardingDone ?? this.onboardingDone,
      appearance: appearance ?? this.appearance,
      developerMode: developerMode ?? this.developerMode,
      framePreviewEnabled: framePreviewEnabled ?? this.framePreviewEnabled,
      productLookupEnabled: productLookupEnabled ?? this.productLookupEnabled,
      allergenProfile: allergenProfile ?? this.allergenProfile,
      speechEnabled: speechEnabled ?? this.speechEnabled,
      vibrationEnabled: vibrationEnabled ?? this.vibrationEnabled,
      ttsVoice: clearTtsVoice ? null : (ttsVoice ?? this.ttsVoice),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is UserSettings &&
      other.language == language &&
      other.ttsRate == ttsRate &&
      other.ttsVolume == ttsVolume &&
      other.hapticIntensity == hapticIntensity &&
      other.lastUserMode == lastUserMode &&
      other.emergencyName == emergencyName &&
      other.emergencyNumber == emergencyNumber &&
      other.emergencyVerifiedAt == emergencyVerifiedAt &&
      other.modelProfile == modelProfile &&
      other.modelProfileAuto == modelProfileAuto &&
      other.capturePreset == capturePreset &&
      other.modelVariant == modelVariant &&
      other.onboardingDone == onboardingDone &&
      other.appearance == appearance &&
      other.developerMode == developerMode &&
      other.framePreviewEnabled == framePreviewEnabled &&
      other.productLookupEnabled == productLookupEnabled &&
      other.speechEnabled == speechEnabled &&
      other.vibrationEnabled == vibrationEnabled &&
      other.ttsVoice == ttsVoice &&
      other.allergenProfile.join(',') == allergenProfile.join(',');

  @override
  int get hashCode => Object.hash(
    language,
    ttsRate,
    ttsVolume,
    hapticIntensity,
    lastUserMode,
    emergencyName,
    emergencyNumber,
    emergencyVerifiedAt,
    modelProfile,
    modelProfileAuto,
    capturePreset,
    modelVariant,
    onboardingDone,
    appearance,
    developerMode,
    framePreviewEnabled,
    productLookupEnabled,
    speechEnabled,
    Object.hash(vibrationEnabled, ttsVoice),
    Object.hashAll(allergenProfile),
  );
}

enum EventType {
  connect,
  disconnect,
  handshakeFail,
  modeChange,
  override,
  button,
  sos,
  battery,
  obstacle,
  barcode,
  error,
}

enum EventSeverity { info, warning, critical }

class EventLogEntry {
  final int? id;
  final DateTime at;
  final EventType type;
  final EventSeverity severity;

  /// JSON'a çevrilebilir ek bilgi.
  final Map<String, Object?> payload;

  const EventLogEntry({
    required this.at,
    required this.type,
    this.id,
    this.severity = EventSeverity.info,
    this.payload = const {},
  });
}

enum RecognitionKind { object, text, barcode }

enum RecognitionTrigger { buttonSingle, buttonDouble, saver, full, ui }

class RecognitionRecord {
  final int? id;
  final DateTime at;
  final RecognitionKind kind;
  final RecognitionTrigger trigger;
  final OperatingMode? mode;

  /// Sesli okunan özet.
  final String summary;
  final Map<String, Object?> payload;
  final double? confidence;
  final int? tofLeftMm;
  final int? tofRightMm;
  final int? latencyMs;

  const RecognitionRecord({
    required this.at,
    required this.kind,
    required this.trigger,
    required this.summary,
    this.id,
    this.mode,
    this.payload = const {},
    this.confidence,
    this.tofLeftMm,
    this.tofRightMm,
    this.latencyMs,
  });
}
