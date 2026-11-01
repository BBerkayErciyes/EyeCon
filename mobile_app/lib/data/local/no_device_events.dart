import '../../domain/entities/device_events.dart';
import '../../domain/ports/mode_ports.dart';

/// Düğmesi/SOS'u/pil bilgisi olmayan kaynaklar (telefon modu, protokol v2
/// taşıması gelene kadar gerçek cihaz): hiç olay üretmez.
class NoDeviceEvents implements DeviceEventPort {
  const NoDeviceEvents();

  @override
  Stream<ButtonEvent> get buttons => const Stream<ButtonEvent>.empty();

  @override
  Stream<SosEvent> get sosEvents => const Stream<SosEvent>.empty();

  @override
  Future<void> ackSos(SosOutcome outcome) async {}
}

class NoDeviceStatus implements DeviceStatusPort {
  const NoDeviceStatus();

  @override
  Stream<DeviceStatus> get statuses => const Stream<DeviceStatus>.empty();
}
