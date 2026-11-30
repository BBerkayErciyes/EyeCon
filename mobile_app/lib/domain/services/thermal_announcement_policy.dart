import '../entities/thermal_level.dart';
import '../localization/app_language.dart';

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
      ThermalLevel.warming => tr(
        'Gözlük ısındı, görüntü akışı yavaşlatıldı.',
        'The glasses are warm; the video stream was slowed down.',
      ),
      ThermalLevel.hot => tr(
        'Gözlük çok ısındı, sürekli görüntü akışı durduruldu.',
        'The glasses are very hot; the continuous video stream was stopped.',
      ),
      ThermalLevel.critical => tr(
        'Gözlük çok ısındı, kamera kapatıldı.',
        'The glasses are very hot; the camera was turned off.',
      ),
      ThermalLevel.normal => null,
    };
  }

  void reset() => _last = null;
}
