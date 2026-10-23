enum TofSide {
  left,
  right,
}

enum RangeStatus {
  valid,
  outOfRange,
  invalid,
}

class DistanceReading {
  final TofSide side;
  final RangeStatus status;
  final DateTime timestamp;

  /// Geçersiz okumalarda null olabilir.
  final int? distanceMm;

  const DistanceReading({
    required this.side,
    required this.status,
    required this.timestamp,
    this.distanceMm,
  });
}
