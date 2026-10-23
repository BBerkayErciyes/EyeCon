enum ThreatLevel {
  none,
  info,
  warning,
  danger;

  bool atLeast(ThreatLevel other) => index >= other.index;
}
