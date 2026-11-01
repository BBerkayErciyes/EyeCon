/// Bildirim izninin durumu. Android 12 ve altında izin gerekmez.
enum NotificationPermission { granted, denied, notRequired }

/// Uygulama ekran kapalıyken de çalışsın diye süreci canlı tutan ön plan
/// servisi (Android). Başlat'ta açılır, durdurulunca kapanır.
abstract class BackgroundServicePort {
  /// Servis başlatıldıysa true. Başlatılamazsa (platform desteklemiyor, sistem
  /// reddetti) false; asistan yine çalışır ama ekran kapanınca durabilir.
  Future<bool> start();

  Future<void> stop();
}

/// Ön plan servis bildirimi için çalışma anı izni (Android 13+).
abstract class NotificationPermissionPort {
  Future<NotificationPermission> status();

  /// Sistem izin penceresini açar; verildiyse true.
  Future<bool> request();
}
