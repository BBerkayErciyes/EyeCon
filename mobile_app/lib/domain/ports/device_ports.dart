import '../entities/camera_frame.dart';
import '../entities/distance_reading.dart';
import '../entities/haptic_command.dart';

enum DeviceConnectionState {
  /// Gözlükle bağlantı yok (henüz kurulmadı, koptu ya da yeniden deneniyor).
  listening,

  /// El sıkışma tamamlandı; veri akıyor.
  connected,

  /// Protokol sürümleri uyuşmuyor: yeniden bağlanma denenmez, uygulama ya da
  /// gözlük yazılımı güncellenmelidir.
  incompatible,

  /// Gözlüğün Wi-Fi ağına ard arda katılınamadı (yalnızca gözlük modu): otomatik
  /// deneme durdu, kullanıcı "Yeniden dene" ile yeniden başlatır.
  networkFailed,
}

enum CaptureResolution { qvga, vga, svga }

abstract class DeviceConnectionPort {
  DeviceConnectionState get state;

  Stream<DeviceConnectionState> get states;
}

abstract class DistanceSensorPort {
  Stream<DistanceReading> get readings;
}

abstract class FrameSourcePort {
  Stream<CameraFrame> get frames;

  /// Kareyi işlediğimizi ESP32'ye bildirir; bir sonraki kare ancak bundan
  /// sonra gönderilir (geri basınç).
  Future<void> acknowledge(int sequence);

  /// OCR gibi isteğe bağlı çekimler için. İsteğin kimliğini döner: gözlük bu
  /// kimliği yanıt karesinde `CameraFrame.requestId` olarak taşır (akıştaki
  /// kareden ayırt etmek için). Kimlik kullanmayan kaynaklar null döner.
  Future<int?> requestCapture(CaptureResolution resolution);
}

abstract class HapticPort {
  /// Cihaz bağlı değilse `StateError` fırlatır.
  Future<void> send(HapticCommand command);
}
