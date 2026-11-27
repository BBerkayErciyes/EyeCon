import '../entities/thermal_level.dart';

/// Speaks once when the glasses' thermal level RISES into warming, hot or critical
/// (pure, stateful). Same level again, falling levels and "normal" stay silent, so
/// a level that flickers around a firmware threshold is not repeated by the app.
/// The wording never claims the glasses are safe.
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
      ThermalLevel.warming => 'Gözlük ısındı, görüntü akışı yavaşlatıldı.',
      ThermalLevel.hot =>
        'Gözlük çok ısındı, sürekli görüntü akışı durduruldu.',
      ThermalLevel.critical => 'Gözlük çok ısındı, kamera kapatıldı.',
      ThermalLevel.normal => null,
    };
  }

  void reset() => _last = null;
}
