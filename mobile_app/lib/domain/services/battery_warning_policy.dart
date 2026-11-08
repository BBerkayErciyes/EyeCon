import '../entities/device_events.dart';

enum BatteryWarning { none, low, critical }

/// Pil yüzdesinden sesli uyarı kararı (saf, durumlu).
///
/// - `low`: yüzde < [lowBelow] olunca bir kez; [lowRearmAt] ve üstüne çıkınca yeniden kurulur.
/// - `critical`: yüzde < [criticalBelow] olunca bir kez; [criticalRearmAt] ve üstüne
///   çıkınca yeniden kurulur. Doğrudan kritik bölgeye düşülürse yalnızca kritik söylenir.
/// - Şarj olurken uyarı verilmez ve ikisi de yeniden kurulur.
/// Histerezis, eşik civarında dalgalanan pilde uyarının tekrar etmesini önler.
class BatteryWarningPolicy {
  final int lowBelow;
  final int lowRearmAt;
  final int criticalBelow;
  final int criticalRearmAt;

  bool _lowArmed = true;
  bool _criticalArmed = true;

  BatteryWarningPolicy({
    this.lowBelow = 15,
    this.lowRearmAt = 18,
    this.criticalBelow = 5,
    this.criticalRearmAt = 8,
  }) : assert(criticalBelow < lowBelow);

  BatteryWarning update(int percent, {bool charging = false}) {
    if (charging) {
      _lowArmed = true;
      _criticalArmed = true;

      return BatteryWarning.none;
    }

    if (percent >= lowRearmAt) _lowArmed = true;
    if (percent >= criticalRearmAt) _criticalArmed = true;

    if (percent < criticalBelow && _criticalArmed) {
      _criticalArmed = false;
      // Kritik söylendi; düşük de aynı düşüşte verilmiş sayılır.
      _lowArmed = false;

      return BatteryWarning.critical;
    }

    if (percent < lowBelow && percent >= criticalBelow && _lowArmed) {
      _lowArmed = false;

      return BatteryWarning.low;
    }

    return BatteryWarning.none;
  }

  void reset() {
    _lowArmed = true;
    _criticalArmed = true;
  }
}

/// RSSI (dBm) -> kullanıcıya gösterilen sinyal kalitesi.
/// Battery warnings that follow the glasses' own battery level (decision D9): STATUS
/// `lowBattery` / `critical` flags and MODE_STATE `override`. The glasses already apply the
/// 15/18 and 5/8 hysteresis on the filtered percent, so this policy only speaks when the
/// level gets worse: normal -> low (low), normal or low -> critical (critical). Getting
/// better (critical -> low, low -> normal) re-arms it silently. Charging re-arms it.
class BatteryFlagWarningPolicy {
  BatteryFlag _level = BatteryFlag.normal;

  BatteryWarning update(BatteryFlag level, {bool charging = false}) {
    if (charging) {
      _level = BatteryFlag.normal;

      return BatteryWarning.none;
    }

    final worse = level.index > _level.index;

    _level = level;

    if (!worse) return BatteryWarning.none;

    return level == BatteryFlag.critical
        ? BatteryWarning.critical
        : BatteryWarning.low;
  }

  void reset() => _level = BatteryFlag.normal;
}

enum SignalQuality { unknown, good, fair, weak }

SignalQuality signalQualityOf(int? rssiDbm) {
  if (rssiDbm == null || rssiDbm == 0) return SignalQuality.unknown;
  if (rssiDbm >= -60) return SignalQuality.good;
  if (rssiDbm >= -75) return SignalQuality.fair;

  return SignalQuality.weak;
}
