enum TtsStatus {
  ready,

  /// Cihazda hiç metin okuma motoru kurulu değil.
  engineMissing,

  /// Motor var ama Türkçe ses paketi yüklü değil.
  languageMissing,

  /// Motor sorgulanamadı veya başlatılamadı.
  unavailable,
}

abstract class TtsPort {
  /// Konuşma bitince tamamlanır. `stop()` çağrılırsa hemen tamamlanır.
  Future<void> speak(String text);

  Future<void> stop();

  /// Motorun ve Türkçe dil paketinin kullanılabilirliğini denetler (hata atmaz).
  Future<TtsStatus> checkStatus();
}
