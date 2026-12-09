enum TtsStatus {
  ready,

  /// Cihazda hiç metin okuma motoru kurulu değil.
  engineMissing,

  /// Motor var ama Türkçe ses paketi yüklü değil.
  languageMissing,

  /// Motor sorgulanamadı veya başlatılamadı.
  unavailable,
}

/// Observation events of the running utterance. Additive: speak/stop semantics
/// are unchanged.
enum TtsEventKind { started, progress, finished }

class TtsEvent {
  final TtsEventKind kind;

  /// Share of characters spoken so far, 0..1 (no total duration exists).
  /// 0 for `started`, 1 for `finished`.
  final double ratio;

  const TtsEvent(this.kind, [this.ratio = 0]);
}

abstract class TtsPort {
  /// Start/progress/finish events (finish also on cancel or error). Default:
  /// never emits.
  Stream<TtsEvent> get events => const Stream<TtsEvent>.empty();

  /// Konuşma bitince tamamlanır. `stop()` çağrılırsa hemen tamamlanır.
  Future<void> speak(String text);

  Future<void> stop();

  /// Motorun ve Türkçe dil paketinin kullanılabilirliğini denetler (hata atmaz).
  Future<TtsStatus> checkStatus();

  /// Kullanıcı ayarları: `rate` motorun hız değeri (Android'de 0.5 normal),
  /// `volume` 0..1. Sonraki konuşmalara uygulanır. Desteklemeyen motorlarda
  /// etkisizdir.
  ///
  /// `voice` one of [voices], null for the phone's default voice.
  Future<void> configure({
    required double rate,
    required double volume,
    String? voice,
  }) async {}

  /// Names of the installed voices for the app language, usable offline.
  Future<List<String>> voices() async => const [];
}
