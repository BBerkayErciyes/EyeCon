import '../../domain/ports/device_ports.dart';

/// Telefon-yalnız modda bağlanılacak bir gözlük yoktur; bağlantı her zaman
/// "bağlı" sayılır ve hiç kopmaz.
class LocalDeviceConnection implements DeviceConnectionPort {
  @override
  DeviceConnectionState get state => DeviceConnectionState.connected;

  @override
  Stream<DeviceConnectionState> get states =>
      const Stream<DeviceConnectionState>.empty();
}
