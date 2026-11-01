import '../entities/device_events.dart';
import '../entities/operating_mode.dart';

/// Etkin modun kaynağı. Gerçek cihazda yetkili taraf firmware'dir
/// (`MODE_STATE`); telefon yalnızca yansıtır. `phone`/`mock` ortamında
/// `ModeController` ile yerel olarak simüle edilir.
abstract class ModePort {
  ModeState get state;

  Stream<ModeState> get states;

  /// MODE_SET. Kabul edilmezse false (ör. kritik pil, Full + düşük pil).
  Future<bool> setMode(OperatingMode mode);

  /// Üçlü basış. Yeni kullanıcı modu; reddedilirse null. Gerçek firmware bu
  /// döngüyü kendisi yürütür; orada çağrı bir etki yapmaz ve `state` değişimini
  /// bekler.
  Future<OperatingMode?> cycle();

  /// Basışın bir uyandırma olup olmadığını bildirir (yalnızca yerel simülasyon).
  /// Gerçek firmware uyandıran basışı hiç raporlamaz; oradaki karşılık `false`.
  Future<bool> wakeFromButton();

  /// SOS_ACK iletildi (SosWindow'un kapanma sayacını başlatır).
  Future<void> sosAcknowledged();
}

abstract class DeviceEventPort {
  Stream<ButtonEvent> get buttons;

  Stream<SosEvent> get sosEvents;

  /// SOS_ACK.
  Future<void> ackSos(SosOutcome outcome);
}

abstract class DeviceStatusPort {
  Stream<DeviceStatus> get statuses;
}
