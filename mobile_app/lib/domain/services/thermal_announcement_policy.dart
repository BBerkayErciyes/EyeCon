import '../entities/thermal_level.dart';
import '../localization/app_language.dart';

/// Shortest gap between two identical thermal notices (warming, camera back, cooled).
/// Entering protection mode is never held back: the camera really went off.
const Duration kThermalNoticeCooldown = Duration(seconds: 60);

/// What a thermal level change means for the user.
enum ThermalNotice {
  /// Entered WARMING from NORMAL: the glasses cap the stream (5 fps).
  warming,

  /// Entered HOT or CRITICAL from below: protection mode, stream and camera off.
  protection,

  /// Left protection mode (HOT/CRITICAL -> WARMING/NORMAL): the camera is back.
  cameraBack,

  /// WARMING -> NORMAL: the stream runs at the requested rate again.
  cooled,
}

/// Speaks once per ENTRY into a thermal state (pure, stateful, no clock of its own).
/// The firmware owns the levels and their hysteresis; this only reacts to transitions.
/// The same level again says nothing, HOT <-> CRITICAL (both protection mode) says nothing,
/// and the same notice is not repeated within [kThermalNoticeCooldown] (except
/// [ThermalNotice.protection]). A STATUS without the temperature extension (`null`)
/// changes nothing. The wording never claims the glasses are safe.
class ThermalAnnouncementPolicy {
  ThermalLevel? _last;
  final Map<ThermalNotice, DateTime> _spokenAt = {};

  /// The notice for the move to [level], or `null`.
  ThermalNotice? noticeFor(ThermalLevel? level, {required DateTime now}) {
    if (level == null) return null;

    final previous = _last;

    _last = level;

    if (previous == level) return null;

    final wasProtected = previous != null && _protected(previous);
    final notice = switch (level) {
      ThermalLevel.hot ||
      ThermalLevel.critical => wasProtected ? null : ThermalNotice.protection,
      ThermalLevel.warming =>
        wasProtected ? ThermalNotice.cameraBack : ThermalNotice.warming,
      ThermalLevel.normal =>
        previous == null
            ? null
            : wasProtected
            ? ThermalNotice.cameraBack
            : ThermalNotice.cooled,
    };

    if (notice == null) return null;

    final last = _spokenAt[notice];

    if (notice != ThermalNotice.protection &&
        last != null &&
        now.difference(last) < kThermalNoticeCooldown) {
      return null;
    }

    _spokenAt[notice] = now;

    return notice;
  }

  /// The sentence to speak for [level], or `null` for nothing.
  String? update(ThermalLevel? level, {DateTime? now}) {
    final notice = noticeFor(level, now: now ?? DateTime.now());

    return notice == null ? null : textFor(notice);
  }

  void reset() {
    _last = null;
    _spokenAt.clear();
  }

  static bool _protected(ThermalLevel level) =>
      level == ThermalLevel.hot || level == ThermalLevel.critical;

  static String textFor(ThermalNotice notice) => switch (notice) {
    ThermalNotice.warming => tr(
      'Gözlük ısındı, görüntü hızı düşürüldü.',
      'The glasses are warm; the video rate was lowered.',
    ),
    ThermalNotice.protection => tr(
      'Gözlük aşırı ısındı. Koruma modu: kamera kapatıldı. '
          'Soğuyunca otomatik devam eder.',
      'The glasses are too hot. Protection mode: the camera is off. '
          'It resumes by itself when they cool down.',
    ),
    ThermalNotice.cameraBack => tr(
      'Gözlük soğudu, kamera tekrar açıldı.',
      'The glasses cooled down; the camera is on again.',
    ),
    ThermalNotice.cooled => tr(
      'Gözlük soğudu, görüntü hızı normale döndü.',
      'The glasses cooled down; the video rate is back to normal.',
    ),
  };
}
