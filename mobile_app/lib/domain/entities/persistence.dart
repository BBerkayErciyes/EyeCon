import 'operating_mode.dart';

/// `UserSettings` tablosunun tek satırı.
class UserSettings {
  /// Konuşma hızı (flutter_tts değeri; 0.5 normal).
  final double ttsRate;

  /// 0..1
  final double ttsVolume;

  /// Titreşim şiddeti çarpanı, yüzde (10..100).
  final int hapticIntensity;

  final OperatingMode lastUserMode;

  final String emergencyName;
  final String emergencyNumber;

  /// Kişi doğrulandığında dolar; boşsa SOS araması yapılmaz.
  final DateTime? emergencyVerifiedAt;

  const UserSettings({
    this.ttsRate = 0.65,
    this.ttsVolume = 1.0,
    this.hapticIntensity = 100,
    this.lastUserMode = OperatingMode.home,
    this.emergencyName = '',
    this.emergencyNumber = '',
    this.emergencyVerifiedAt,
  });

  bool get hasVerifiedContact =>
      emergencyNumber.isNotEmpty && emergencyVerifiedAt != null;

  UserSettings copyWith({
    double? ttsRate,
    double? ttsVolume,
    int? hapticIntensity,
    OperatingMode? lastUserMode,
    String? emergencyName,
    String? emergencyNumber,
    DateTime? emergencyVerifiedAt,
    bool clearVerification = false,
  }) {
    return UserSettings(
      ttsRate: ttsRate ?? this.ttsRate,
      ttsVolume: ttsVolume ?? this.ttsVolume,
      hapticIntensity: hapticIntensity ?? this.hapticIntensity,
      lastUserMode: lastUserMode ?? this.lastUserMode,
      emergencyName: emergencyName ?? this.emergencyName,
      emergencyNumber: emergencyNumber ?? this.emergencyNumber,
      emergencyVerifiedAt: clearVerification
          ? null
          : (emergencyVerifiedAt ?? this.emergencyVerifiedAt),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is UserSettings &&
      other.ttsRate == ttsRate &&
      other.ttsVolume == ttsVolume &&
      other.hapticIntensity == hapticIntensity &&
      other.lastUserMode == lastUserMode &&
      other.emergencyName == emergencyName &&
      other.emergencyNumber == emergencyNumber &&
      other.emergencyVerifiedAt == emergencyVerifiedAt;

  @override
  int get hashCode => Object.hash(
        ttsRate,
        ttsVolume,
        hapticIntensity,
        lastUserMode,
        emergencyName,
        emergencyNumber,
        emergencyVerifiedAt,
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
