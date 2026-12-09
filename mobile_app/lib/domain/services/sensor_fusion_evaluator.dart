import '../entities/bounding_box.dart';
import '../entities/detection.dart';
import '../entities/direction.dart';
import '../entities/distance_band.dart';
import '../entities/distance_reading.dart';
import '../entities/fused_obstacle.dart';
import '../entities/threat_level.dart';
import 'fusion_config.dart';
import 'image_distance_estimator.dart';

const int _unknownDistance = 1 << 30;

class _SideState {
  final bool usable;
  final ThreatLevel level;
  final int? distanceMm;
  final Detection? match;

  const _SideState({
    required this.usable,
    required this.level,
    required this.match,
    this.distanceMm,
  });
}

/// Sol/sağ ToF mesafelerini YOLO tespitleriyle birleştirir.
/// Mesafe ve yön ToF'tan, sınıf YOLO'dan gelir.
/// Zamansal durum (onay penceresi, histerezis) tutar; `now` dışarıdan verilir.
class SensorFusionEvaluator {
  final FusionConfig _config;

  /// Image-based distance for vision-only obstacles (no usable ToF). `null` = off.
  /// A usable ToF always wins: this is never consulted for a covered detection.
  final ImageDistanceEstimator? _imageDistance;

  final Map<TofSide, List<ThreatLevel>> _history = {
    for (final side in TofSide.values) side: <ThreatLevel>[],
  };
  final Map<TofSide, ThreatLevel> _emitted = {
    for (final side in TofSide.values) side: ThreatLevel.none,
  };

  SensorFusionEvaluator({
    FusionConfig config = const FusionConfig(),
    ImageDistanceEstimator? imageDistance,
  }) : _config = config,
       _imageDistance = imageDistance;

  void reset() {
    for (final side in TofSide.values) {
      _history[side]!.clear();
      _emitted[side] = ThreatLevel.none;
    }
  }

  List<FusedObstacle> evaluate({
    required DateTime now,
    DistanceReading? left,
    DistanceReading? right,
    List<Detection> detections = const [],
  }) {
    assert(left == null || left.side == TofSide.left);
    assert(right == null || right.side == TofSide.right);

    final candidates = detections
        .where((d) => d.confidence >= _config.minDetectionConfidence)
        .toList();

    // A hazard (open manhole, stairs down...) is never matched to a ToF cone:
    // the ToF measures whatever lies ahead (a wall, a person), not the hole, so
    // naming that reading after the hole would be wrong.
    final matchable = candidates.where((d) => d.hazardLevel == null).toList();

    final leftState = _evaluateSide(
      TofSide.left,
      left,
      _config.leftZone,
      matchable,
      now,
    );
    final rightState = _evaluateSide(
      TofSide.right,
      right,
      _config.rightZone,
      matchable,
      now,
    );

    final obstacles = [
      ..._tofObstacles(leftState, rightState),
      ..._hazardObstacles(candidates),
      ..._visionOnlyObstacles(matchable, leftState, rightState),
    ]..sort(_bySeverity);

    return obstacles;
  }

  _SideState _evaluateSide(
    TofSide side,
    DistanceReading? reading,
    HorizontalZone zone,
    List<Detection> candidates,
    DateTime now,
  ) {
    final match = _bestMatch(zone, candidates);

    if (reading == null || !_isUsable(reading, now)) {
      _history[side]!.clear();
      _emitted[side] = ThreatLevel.none;
      return _SideState(usable: false, level: ThreatLevel.none, match: match);
    }

    final distance = reading.distanceMm!;
    final raw = _levelFor(distance, _emitted[side]!);
    final confirmed = _confirm(side, raw);
    _emitted[side] = confirmed;

    return _SideState(
      usable: true,
      level: confirmed,
      distanceMm: distance,
      match: match,
    );
  }

  bool _isUsable(DistanceReading reading, DateTime now) {
    final distance = reading.distanceMm;

    return reading.status == RangeStatus.valid &&
        distance != null &&
        distance >= _config.minRangeMm &&
        distance <= _config.maxRangeMm &&
        now.difference(reading.timestamp) <= _config.maxReadingAge;
  }

  ThreatLevel _levelFor(int distanceMm, ThreatLevel previous) {
    final level = distanceMm <= _config.dangerMm
        ? ThreatLevel.danger
        : distanceMm <= _config.warningMm
        ? ThreatLevel.warning
        : distanceMm <= _config.infoMm
        ? ThreatLevel.info
        : ThreatLevel.none;

    // Daha düşük banda ancak sınırın hysteresis kadar ötesinde geçilir.
    if (level.index < previous.index &&
        distanceMm <= _boundaryOf(previous) + _config.hysteresisMm) {
      return previous;
    }

    return level;
  }

  int _boundaryOf(ThreatLevel level) {
    switch (level) {
      case ThreatLevel.danger:
        return _config.dangerMm;
      case ThreatLevel.warning:
        return _config.warningMm;
      case ThreatLevel.info:
        return _config.infoMm;
      case ThreatLevel.none:
        return 0;
    }
  }

  ThreatLevel _confirm(TofSide side, ThreatLevel raw) {
    final history = _history[side]!..add(raw);

    if (history.length > _config.confirmationWindow) {
      history.removeAt(0);
    }

    if (raw == ThreatLevel.none || raw == ThreatLevel.danger) return raw;

    final support = history.where((level) => level.atLeast(raw)).length;

    return support >= _config.confirmationsRequired ? raw : ThreatLevel.none;
  }

  Detection? _bestMatch(HorizontalZone zone, List<Detection> candidates) {
    Detection? best;
    var bestOverlap = 0.0;

    for (final detection in candidates) {
      final overlap = zone.overlap(detection.box);

      if (overlap < _config.minZoneOverlap) continue;

      if (best == null ||
          overlap > bestOverlap ||
          (overlap == bestOverlap && detection.confidence > best.confidence)) {
        best = detection;
        bestOverlap = overlap;
      }
    }

    return best;
  }

  List<FusedObstacle> _tofObstacles(_SideState left, _SideState right) {
    final leftActive = left.level != ThreatLevel.none;
    final rightActive = right.level != ThreatLevel.none;

    // Her iki koniyi de kapatan tek nesne: ortada tek engel.
    if (leftActive &&
        rightActive &&
        left.match != null &&
        identical(left.match, right.match)) {
      return [
        _fromTof(
          direction: Direction.center,
          level: left.level.index >= right.level.index
              ? left.level
              : right.level,
          distanceMm: left.distanceMm! < right.distanceMm!
              ? left.distanceMm!
              : right.distanceMm!,
          match: left.match,
        ),
      ];
    }

    return [
      if (leftActive)
        _fromTof(
          direction: Direction.left,
          level: left.level,
          distanceMm: left.distanceMm!,
          match: left.match,
        ),
      if (rightActive)
        _fromTof(
          direction: Direction.right,
          level: right.level,
          distanceMm: right.distanceMm!,
          match: right.match,
        ),
    ];
  }

  FusedObstacle _fromTof({
    required Direction direction,
    required ThreatLevel level,
    required int distanceMm,
    required Detection? match,
  }) {
    return FusedObstacle(
      direction: direction,
      level: level,
      distanceMm: distanceMm,
      source: match == null ? ObstacleSource.tofOnly : ObstacleSource.fused,
      className: _spokenName(match),
      confidence: match?.confidence,
      hedged: match?.nameMode == NameMode.hedged,
    );
  }

  /// Hazard detections (see `Detection.hazardLevel`): their level comes from the
  /// vision rules in `ObstacleDetectionFilter`, with no distance. ToF state is
  /// irrelevant: a "clear" ToF reading must not suppress a hole it cannot see.
  Iterable<FusedObstacle> _hazardObstacles(List<Detection> candidates) sync* {
    for (final detection in candidates) {
      final level = detection.hazardLevel;

      if (level == null) continue;

      yield FusedObstacle(
        direction: _directionOf(detection.box),
        level: level,
        source: ObstacleSource.visionOnly,
        className: _spokenName(detection),
        confidence: detection.confidence,
        hedged: detection.nameMode == NameMode.hedged,
      );
    }
  }

  /// Kapsadığı konilerin hiçbiri güvenilir değilse YOLO'ya düşülür.
  /// Güvenilir bir ToF "boş" diyorsa tespit yanlış alarm sayılıp bastırılır.
  Iterable<FusedObstacle> _visionOnlyObstacles(
    List<Detection> candidates,
    _SideState left,
    _SideState right,
  ) sync* {
    for (final detection in candidates) {
      if (detection.confidence < _config.visionOnlyMinConfidence) continue;

      final covered = [
        if (_config.leftZone.overlap(detection.box) >= _config.minZoneOverlap)
          left,
        if (_config.rightZone.overlap(detection.box) >= _config.minZoneOverlap)
          right,
      ];

      if (covered.any((state) => state.usable)) continue;

      yield FusedObstacle(
        direction: _directionOf(detection.box),
        level: _config.visionOnlyLevel,
        source: ObstacleSource.visionOnly,
        className: _spokenName(detection),
        confidence: detection.confidence,
        hedged: detection.nameMode == NameMode.hedged,
        estimatedBand: _trustedBand(detection),
      );
    }
  }

  /// The band of a trusted image-based estimate; low confidence stays silent.
  DistanceBand? _trustedBand(Detection detection) {
    final estimate = _imageDistance?.estimate(detection);

    return estimate != null && estimate.confidence == EstimateConfidence.medium
        ? estimate.band
        : null;
  }

  /// Sınıf adı yalnızca adlı/"muhtemelen" tespitlerde söylenir; genel "engel"
  /// için null.
  String? _spokenName(Detection? detection) =>
      detection == null || detection.nameMode == NameMode.anonymous
      ? null
      : detection.className;

  Direction _directionOf(BoundingBox box) {
    if (box.centerX < _config.centerBandStart) return Direction.left;
    if (box.centerX > _config.centerBandEnd) return Direction.right;
    return Direction.center;
  }

  int _bySeverity(FusedObstacle a, FusedObstacle b) {
    final byLevel = b.level.index.compareTo(a.level.index);

    if (byLevel != 0) return byLevel;

    return (a.distanceMm ?? _unknownDistance).compareTo(
      b.distanceMm ?? _unknownDistance,
    );
  }
}
