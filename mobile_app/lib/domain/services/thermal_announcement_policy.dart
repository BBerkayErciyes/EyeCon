import '../entities/thermal_level.dart';

/// Speaks once when the glasses' thermal level RISES into hot or critical (pure,
/// stateful). Same level again, falling levels, "normal" and "warming" stay silent, so
/// a level that flickers around a firmware threshold is not repeated by the app.
/// The wording never claims the glasses are safe.
///
/// Warming is silent since 2026-12-08: the firmware no longer slows the stream at
/// warming (`kWarmingThrottles = false` in `thermal_policy.h`), so the old sentence
/// "görüntü akışı yavaşlatıldı" would be false. Warming is still tracked, so a later
/// rise to hot is spoken.
class ThermalAnnouncementPolicy {
  ThermalLevel? _last;

  /// The text to speak for [level], or `null` for nothing. `null` [level] (a STATUS
  /// without the temperature extension) changes nothing.
  String? update(ThermalLevel? level) {
    if (level == null) return null;

    final previous = _last;

    _last = level;

    if (level == ThermalLevel.normal) return null;
    if (previous != null && level.index <= previous.index) return null;

    return switch (level) {
      ThermalLevel.warming => null,
      ThermalLevel.hot =>
        'Gözlük çok ısındı, sürekli görüntü akışı durduruldu.',
      ThermalLevel.critical => 'Gözlük çok ısındı, kamera kapatıldı.',
      ThermalLevel.normal => null,
    };
  }

  void reset() => _last = null;
}
