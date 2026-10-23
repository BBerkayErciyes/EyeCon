/// ToF + kare akışlarını başlatan/durduran kaynak: gerçek cihaz (WebSocket
/// sunucusu) veya senaryo motoru.
abstract class SignalSourcePort {
  String get label;

  /// Kaynak kendiliğinden bittiğinde (ör. senaryo sonu) veya durdurulunca
  /// tamamlanır. Gerçek cihazda hiç tamamlanmaz.
  Future<void> get finished;

  Future<void> start();

  Future<void> stop();
}
