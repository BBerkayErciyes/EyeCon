import '../../domain/ports/device_ports.dart';
import '../pipeline/obstacle_report.dart';
import '../../domain/localization/app_language.dart';

enum AssistantPhase {
  idle,
  starting,
  running,
  stopping,

  /// Çalışma bitti (kullanıcı durdurdu ya da kaynak kendiliğinden bitti);
  /// `stopReason` dolu. Yeniden başlatılabilir.
  stopped,

  /// Başlatma başarısız oldu; `errorMessage` dolu.
  failed,
}

enum AssistantStopReason {
  user,

  /// Senaryo sonu gibi kaynağın kendi bitişi.
  sourceFinished,
}

/// Çalışmayı durdurmayan ama kullanıcıya gösterilmesi gereken sorunlar.
enum AssistantIssue {
  ttsEngineMissing,
  ttsLanguageMissing,
  ttsUnavailable,
  visionModelUnavailable,
  persistenceUnavailable;

  String get message {
    switch (this) {
      case AssistantIssue.ttsEngineMissing:
        return tr(
          'Cihazda metin okuma (TTS) motoru bulunamadı. '
              'Sesli uyarılar kapalı; yalnızca titreşim çalışıyor.',
          'No text-to-speech engine was found on this device. Spoken warnings are off; only vibration works.',
        );
      case AssistantIssue.ttsLanguageMissing:
        return tr(
          'Türkçe ses paketi yüklü değil. Ayarlar > Metin okuma '
              'bölümünden Türkçe sesi indirin. Sesli uyarılar kapalı; '
              'yalnızca titreşim çalışıyor.',
          'The English voice is not installed. Download it in Settings > Text-to-speech. Spoken warnings are off; only vibration works.',
        );
      case AssistantIssue.ttsUnavailable:
        return tr(
          'Metin okuma motoru başlatılamadı. Sesli uyarılar kapalı; '
              'yalnızca titreşim çalışıyor.',
          'The text-to-speech engine could not start. Spoken warnings are off; only vibration works.',
        );
      case AssistantIssue.visionModelUnavailable:
        return tr(
          'Görüntü analiz modeli yüklenemedi; nesne adı söylenmeyecek. '
              'Mesafe sensörünün titreşim uyarısı Ev modunda kapalıdır.',
          'The vision model could not be loaded; object names will not be spoken. The vibration warning of the distance sensor is off in Home mode.',
        );
      case AssistantIssue.persistenceUnavailable:
        return tr(
          'Kayıtlar açılamadı. Ayarlar varsayılan değerlerle çalışıyor; '
              'geçmiş kaydedilmeyecek.',
          'Saved data could not be opened. Settings use default values; history will not be saved.',
        );
    }
  }
}

class AssistantState {
  final AssistantPhase phase;
  final List<AssistantIssue> issues;
  final DeviceConnectionState? connection;

  /// Son kare tabanlı (vision) rapor.
  final ObstacleReport? lastReport;
  final String? errorMessage;
  final AssistantStopReason? stopReason;

  /// Device environment: the glasses did not reach `connected` in time after
  /// Start (spoken once, shown in the status area). Cleared by any other link
  /// state and by a new run.
  final bool glassesUnreachable;

  const AssistantState({
    this.phase = AssistantPhase.idle,
    this.issues = const [],
    this.connection,
    this.lastReport,
    this.errorMessage,
    this.stopReason,
    this.glassesUnreachable = false,
  });

  bool get isRunning => phase == AssistantPhase.running;

  bool get hasIssues => issues.isNotEmpty;

  AssistantState copyWith({
    AssistantPhase? phase,
    List<AssistantIssue>? issues,
    DeviceConnectionState? connection,
    ObstacleReport? lastReport,
    String? errorMessage,
    AssistantStopReason? stopReason,
    bool? glassesUnreachable,
  }) {
    return AssistantState(
      phase: phase ?? this.phase,
      issues: issues ?? this.issues,
      connection: connection ?? this.connection,
      lastReport: lastReport ?? this.lastReport,
      errorMessage: errorMessage ?? this.errorMessage,
      stopReason: stopReason ?? this.stopReason,
      glassesUnreachable: glassesUnreachable ?? this.glassesUnreachable,
    );
  }
}
