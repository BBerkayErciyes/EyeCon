import '../entities/device_events.dart';
import '../entities/operating_mode.dart';

/// Etkin modun kaynağı. Gerçek cihazda yetkili taraf firmware'dir
/// (`MODE_STATE`); telefon yalnızca yansıtır. `phone`/`mock` ortamında
/// `ModeController` ile yerel olarak simüle edilir.
abstract class ModePort {
  ModeState get state;

  /// Dinlemeye / simülasyona başlar. Tekrar çağrılması zararsızdır.
  void start();

  Future<void> stop();

  Stream<ModeState> get states;

  /// MODE_SET. Kabul edilmezse false (ör. kritik pil, Full + düşük pil).
  Future<bool> setMode(OperatingMode mode);

  /// Üçlü basış. Yeni kullanıcı modu; reddedilirse null. Gerçek firmware bu
  /// döngüyü kendisi yürütür; orada çağrı bir etki yapmaz, mevcut kullanıcı
  /// modunu döner ve yeni mod `states` üzerinden (MODE_STATE) gelir.
  Future<OperatingMode?> cycle();

  /// Basışın bir uyandırma olup olmadığını bildirir (yalnızca yerel simülasyon).
  /// Gerçek firmware uyandıran basışı hiç raporlamaz; oradaki karşılık `false`.
  Future<bool> wakeFromButton();

  /// SOS_ACK iletildi (SosWindow'un kapanma sayacını başlatır; yalnızca yerel
  /// simülasyon). Gerçek firmware bunu SOS_ACK mesajından zaten öğrenir.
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
