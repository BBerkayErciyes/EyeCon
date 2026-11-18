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

/// Pil iyileştirmesi (Doze/uygulama bekletme) durumu. Kısıtlıysa sistem
/// uygulamayı ekran kapalıyken durdurabilir (SOS ve engel uyarısı kesilir).
enum BatteryOptimization { exempt, restricted, notRequired }

abstract class BatteryOptimizationPort {
  Future<BatteryOptimization> optimizationStatus();

  /// Sistemin "pil kısıtlamasını kaldır" penceresini açar. Pencere açıldıysa
  /// true; kullanıcının seçimi için sonra `optimizationStatus()` yeniden okunmalıdır.
  Future<bool> requestExemption();
}

/// Kamera çalışma anı izni.
abstract class CameraPermissionPort {
  /// İzin verildiyse (ya da zaten varsa) true.
  Future<bool> request();
}

/// Ön plan servis bildirimi için çalışma anı izni (Android 13+).
abstract class NotificationPermissionPort {
  Future<NotificationPermission> status();

  /// Sistem izin penceresini açar; verildiyse true.
  Future<bool> request();
}

/// Çalışma anı izinleri (kullanıcıya sorulanlar).
enum AppPermission { camera, notifications, callPhone }

/// "Bir daha sorma" durumu ve sistem uygulama ayarları. Yeni izin penceresi
/// artık açılmayacaksa tek yol ayarlardır.
abstract class PermissionSettingsPort {
  /// İzin verilmemiş ve sistem artık pencere göstermeyecekse true. [assumeAsked]
  /// çağıran az önce istek yapıp ret aldıysa true verilir. Hata atmaz.
  Future<bool> isPermanentlyDenied(
    AppPermission permission, {
    bool assumeAsked = false,
  });

  /// Uygulamanın sistem ayarları sayfasını açar; açıldıysa true. Hata atmaz.
  Future<bool> openAppSettings();
}
