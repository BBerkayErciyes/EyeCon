import 'thermal_level.dart';

/// Protokol v2 BUTTON_EVENT hareketleri (3 sn basılı tutma SOS'tur; ayrı olay).
enum ButtonGesture { single, double, triple }

enum ButtonSide { left, right }

class ButtonEvent {
  final ButtonSide side;
  final ButtonGesture gesture;
  final DateTime at;

  const ButtonEvent({
    required this.gesture,
    required this.at,
    this.side = ButtonSide.left,
  });
}

/// SOS_EVENT: 3 sn basılı tutma. Firmware, onay gelene kadar `attempt`
/// artırarak yeniden gönderir.
class SosEvent {
  final int attempt;
  final DateTime at;

  const SosEvent({required this.at, this.attempt = 1});
}

/// SOS_ACK sonucu (protokol: 0 arama yapıldı, 1 kullanıcı onayı bekleniyor,
/// 2 başarısız / doğrulanmış kişi yok).
enum SosOutcome { callPlaced, awaitingUser, failed }

/// Battery level as the glasses report it in STATUS `flags` (decision D9): bit1
/// lowBattery, bit2 critical. The thresholds and their hysteresis (15/18, 5/8) are the
/// firmware's.
enum BatteryFlag { normal, low, critical }

/// STATUS: pil yüzdesi (`null` = bilinmiyor), şarj durumu ve Wi-Fi sinyal gücü
/// (RSSI, dBm; `null` = bilinmiyor).
///
/// [batteryFlag] is the glasses' own battery level (`null` = the source has no flags,
/// for example the in-app mock): then the app falls back to its own 15 % / 5 %
/// thresholds on [batteryPercent].
class DeviceStatus {
  final int? batteryPercent;
  final bool charging;
  final int? rssiDbm;
  final BatteryFlag? batteryFlag;

  /// Die temperature (whole degrees C) and firmware thermal level from the STATUS
  /// temperature extension; `null` = the source did not send them.
  final int? chipTempC;
  final ThermalLevel? thermalLevel;

  /// STATUS flags: did this ToF sensor answer the glasses recently. `null` = the
  /// source does not report it. The reason a sensor is silent is not sent.
  final bool? tofLeftOk;
  final bool? tofRightOk;

  const DeviceStatus({
    this.batteryPercent,
    this.charging = false,
    this.rssiDbm,
    this.batteryFlag,
    this.chipTempC,
    this.thermalLevel,
    this.tofLeftOk,
    this.tofRightOk,
  });
}

/// STREAM_STATE: is the continuous camera stream running. The message carries no
/// reason for a stopped stream.
class DeviceStreamState {
  final bool active;

  /// The rate the glasses really use (may be below the requested one: thermal cap,
  /// drop streak).
  final int fpsMax;

  /// The JPEG quality the glasses really use (0-63); `null` when not known.
  final int? jpegQuality;

  const DeviceStreamState({
    required this.active,
    required this.fpsMax,
    this.jpegQuality,
  });

  @override
  bool operator ==(Object other) =>
      other is DeviceStreamState &&
      other.active == active &&
      other.fpsMax == fpsMax &&
      other.jpegQuality == jpegQuality;

  @override
  int get hashCode => Object.hash(active, fpsMax, jpegQuality);
}
