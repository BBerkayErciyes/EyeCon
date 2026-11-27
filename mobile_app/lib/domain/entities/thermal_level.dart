/// Glasses thermal level as the firmware reports it in the STATUS temperature
/// extension (PROPOSAL, docs/device_protocol_v2.md). The firmware owns the
/// thresholds; the app never recomputes the level from the temperature.
enum ThermalLevel {
  /// 0: nothing limited.
  normal,

  /// 1: stream slowed to 5 fps and JPEG quality lowered.
  warming,

  /// 2: continuous stream off, capture on request only.
  hot,

  /// 3: camera off; Wi-Fi and the socket stay up.
  critical;

  /// Wire value to level; `null` for a value this app does not know.
  static ThermalLevel? fromWire(int value) =>
      value >= 0 && value < ThermalLevel.values.length
      ? ThermalLevel.values[value]
      : null;
}
