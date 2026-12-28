import '../entities/camera_frame.dart';
import '../entities/device_events.dart';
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

/// The index is the CAPTURE_REQUEST code. [uxga] (1600x1200) is a proposal for
/// text reading: glasses without it send no reply, so the caller needs a
/// fallback.
enum CaptureResolution { qvga, vga, svga, uxga }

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

/// STREAM_CONTROL (Full-mode stream rate). The app requests its fps once per connection and
/// on a user change (`StreamRateController`, decision D10b, docs/device_protocol_v2.md §7.8);
/// the developer screen can also send it by hand.
abstract class StreamControlPort {
  /// `false` when nothing was sent (not connected, or this source has no such message).
  bool setStream({
    required bool paused,
    required int fpsMax,
    required int jpegQuality,
  });
}

/// STREAM_STATE from the glasses; sources without it never emit.
abstract class StreamStatePort {
  Stream<DeviceStreamState> get streamStates;
}
