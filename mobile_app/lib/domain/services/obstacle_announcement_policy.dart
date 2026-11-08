import '../entities/direction.dart';
import '../entities/fused_obstacle.dart';
import '../entities/threat_level.dart';

/// How long an unchanged obstacle stays silent before it may be announced again.
///
/// PROPOSED value, not from the SRS or the protocol spec. Tune on the glasses.
const Duration kObstacleRepeatInterval = Duration(seconds: 10);

/// An obstacle must be missing this long before it counts as "clear". Stops a
/// reading that flickers around the outermost band from re-announcing every time.
///
/// PROPOSED value, not from the SRS or the protocol spec.
const Duration kObstacleClearHold = Duration(seconds: 1);

/// Phone mode: a different object class on the same side and band is announced,
/// but not sooner than this after the last announcement of that side (YOLO labels
/// flicker from frame to frame).
///
/// PROPOSED value, not from the SRS. Off (null) in device mode.
const Duration kObstacleClassChangeMinInterval = Duration(seconds: 3);

class _Track {
  /// Band last spoken, or silently adopted when the obstacle moved farther away.
  ThreatLevel spokenBand;
  DateTime spokenAt;

  /// Class name last spoken for this side (null = anonymous "engel").
  String? spokenClass;

  /// Set while the obstacle is missing from the reports.
  DateTime? absentSince;

  _Track(this.spokenBand, this.spokenAt, this.spokenClass);
}

/// Decides which obstacles are worth saying out loud, so that an obstacle that
/// has not changed is not repeated every time the speech engine goes idle.
///
/// Pure logic: the clock is passed in with every call. Each direction (left, right,
/// center) is tracked on its own. An obstacle is announced when
/// - it appears (first time, or after it was clear for [clearHold]),
/// - it moves into a closer band ([ThreatLevel]; the fusion evaluator already applies
///   the hysteresis, so jitter around a threshold keeps the same band),
/// - it stays in the same band for [repeatInterval],
/// - only when [classChangeInterval] is set (phone mode): its object class changes
///   while the band stays the same, at least [classChangeInterval] after the last
///   announcement of that side. A class change in a farther band stays silent.
///
/// While the speech engine is busy ([select]'s `busy`), everything except Danger
/// is dropped, not queued: the next report is fresher anyway. A dropped obstacle
/// is not marked as spoken, so it is announced as soon as the engine is free.
class ObstacleAnnouncementPolicy {
  final Duration repeatInterval;
  final Duration clearHold;

  /// Null = class changes are not news (device mode).
  final Duration? classChangeInterval;

  /// Debug-only decision log (side, band, previous band, decision, reason).
  /// Null in release builds; wired in the providers under `kDebugMode`.
  final void Function(String message)? debugLog;

  final Map<Direction, _Track> _tracks = {};

  ObstacleAnnouncementPolicy({
    this.repeatInterval = kObstacleRepeatInterval,
    this.clearHold = kObstacleClearHold,
    this.classChangeInterval,
    this.debugLog,
  });

  void reset() {
    _tracks.clear();
    _lastLogged.clear();
  }

  /// Forgets that [direction] was announced (the announcement never reached the
  /// speaker, e.g. the queue dropped it as stale), so the next report announces it.
  void forget(Direction direction) {
    _tracks.remove(direction);
    _lastLogged.remove(direction);
  }

  /// Updates presence only (no announcement). Lets reports that are never spoken,
  /// like ToF-only sensor reports, still tell the policy that an obstacle is gone.
  void observe(List<FusedObstacle> obstacles, DateTime now) {
    _updatePresence({for (final o in obstacles) o.direction}, now);
  }

  /// Returns the obstacles to announce, most severe first (input order), at most [limit].
  List<FusedObstacle> select(
    List<FusedObstacle> obstacles,
    DateTime now, {
    required bool busy,
    int? limit,
  }) {
    _updatePresence({for (final o in obstacles) o.direction}, now);

    final result = <FusedObstacle>[];
    final seen = <Direction>{};

    for (final obstacle in obstacles) {
      if (limit != null && result.length >= limit) break;

      // Only the most severe obstacle per direction counts (input is sorted).
      if (!seen.add(obstacle.direction)) continue;
      if (obstacle.level == ThreatLevel.none) continue;

      final track = _tracks[obstacle.direction];
      final level = obstacle.level;
      final previous = track?.spokenBand;
      final sinceSpoken = track == null ? null : now.difference(track.spokenAt);

      if (track != null && level.index < track.spokenBand.index) {
        // Moved farther away: remember it silently, so coming closer again is news.
        track.spokenBand = level;
      }

      final String? newsReason = track == null
          ? 'new'
          : level.index > track.spokenBand.index
          ? 'closer'
          : now.difference(track.spokenAt) >= repeatInterval
          ? 'repeat'
          : _isClassChange(track, obstacle, previous, now)
          ? 'class'
          : null;

      if (newsReason == null) {
        _log(
          obstacle,
          previous,
          'silent',
          'same-band<repeat since=${sinceSpoken!.inMilliseconds}ms',
        );
        continue;
      }

      // Busy: drop, do not queue. Danger still goes through and interrupts.
      if (busy && level != ThreatLevel.danger) {
        _log(obstacle, previous, 'drop', 'busy ($newsReason)');
        continue;
      }

      _tracks[obstacle.direction] =
          (track ?? _Track(level, now, obstacle.className))
            ..spokenBand = level
            ..spokenAt = now
            ..spokenClass = obstacle.className
            ..absentSince = null;
      result.add(obstacle);
      _log(
        obstacle,
        previous,
        'announce',
        busy ? '$newsReason, danger over busy' : newsReason,
      );
    }

    return result;
  }

  bool _isClassChange(
    _Track track,
    FusedObstacle obstacle,
    ThreatLevel? previousBand,
    DateTime now,
  ) {
    final interval = classChangeInterval;

    return interval != null &&
        obstacle.level == previousBand &&
        obstacle.className != track.spokenClass &&
        now.difference(track.spokenAt) >= interval;
  }

  final Map<Direction, String> _lastLogged = {};

  void _log(
    FusedObstacle o,
    ThreatLevel? previous,
    String decision,
    String reason,
  ) {
    final log = debugLog;

    if (log == null) return;

    // Repeated identical silent/drop decisions (5 per second) are logged once.
    final signature = '${o.level.name}|$decision';

    if (decision != 'announce' && _lastLogged[o.direction] == signature) return;

    _lastLogged[o.direction] = signature;

    log(
      '[POLICY] side=${o.direction.name} band=${o.level.name} '
      'prev=${previous?.name ?? '-'} dist=${o.distanceMm ?? '-'} -> $decision ($reason)',
    );
  }

  void _updatePresence(Set<Direction> present, DateTime now) {
    for (final entry in _tracks.entries.toList()) {
      final track = entry.value;

      if (present.contains(entry.key)) {
        track.absentSince = null;
        continue;
      }

      final since = track.absentSince ??= now;

      if (now.difference(since) >= clearHold) _tracks.remove(entry.key);
    }
  }
}
