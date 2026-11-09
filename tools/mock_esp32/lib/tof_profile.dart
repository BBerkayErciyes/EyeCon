import 'scenario.dart';

/// One keyframe of a ToF profile: at [atMs] after the profile started the side reads [mm].
class TofKey {
  final int atMs;
  final int mm;

  const TofKey(this.atMs, this.mm);
}

/// A scripted distance-over-time curve per side (left / right).
///
/// Between two keyframes the distance is interpolated linearly; before the first key it holds
/// the first value, after the last key the last value. A side with no keys reports "no
/// reading" (0xFFFF, status 1). The profile is only a source of distances: it does not know
/// the Saver trigger rules (see `SaverTrigger`).
class TofProfile {
  final String name;
  final List<TofKey> left;
  final List<TofKey> right;

  const TofProfile({
    required this.name,
    this.left = const [],
    this.right = const [],
  });

  /// JSON shape: `{"left": [[atMs, mm], ...], "right": [[atMs, mm], ...]}`.
  factory TofProfile.fromJson(String name, Map<String, dynamic> json) {
    List<TofKey> keys(String side) {
      final raw = json[side];
      if (raw == null) return const [];
      if (raw is! List) {
        throw ScenarioException(
          'tofProfiles.$name.$side must be a list of [atMs, mm] pairs',
        );
      }
      final out = <TofKey>[];
      var previous = -1;
      for (final item in raw) {
        if (item is! List ||
            item.length != 2 ||
            item[0] is! int ||
            item[1] is! int ||
            (item[0] as int) < 0 ||
            (item[1] as int) < 0 ||
            (item[1] as int) > 0xFFFE) {
          throw ScenarioException(
            'tofProfiles.$name.$side: each key must be [atMs >= 0, mm 0..65534], got $item',
          );
        }
        final at = item[0] as int;
        if (at <= previous) {
          throw ScenarioException(
            'tofProfiles.$name.$side: atMs must be strictly increasing, got $at after $previous',
          );
        }
        previous = at;
        out.add(TofKey(at, item[1] as int));
      }
      return out;
    }

    return TofProfile(name: name, left: keys('left'), right: keys('right'));
  }

  /// Distance in mm at [elapsedMs] for the side, or null when the side has no keys.
  int? mmAt(bool leftSide, int elapsedMs) {
    final keys = leftSide ? left : right;
    if (keys.isEmpty) return null;
    if (elapsedMs <= keys.first.atMs) return keys.first.mm;
    if (elapsedMs >= keys.last.atMs) return keys.last.mm;
    for (var i = 1; i < keys.length; i++) {
      final b = keys[i];
      if (elapsedMs <= b.atMs) {
        final a = keys[i - 1];
        final span = b.atMs - a.atMs;
        return a.mm + ((b.mm - a.mm) * (elapsedMs - a.atMs) / span).round();
      }
    }
    return keys.last.mm;
  }

  /// Length of the longest side.
  int get durationMs {
    final l = left.isEmpty ? 0 : left.last.atMs;
    final r = right.isEmpty ? 0 : right.last.atMs;
    return l > r ? l : r;
  }
}
