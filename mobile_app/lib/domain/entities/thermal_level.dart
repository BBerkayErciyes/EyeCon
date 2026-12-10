/// Glasses thermal level as the firmware reports it in the STATUS temperature
/// extension (PROPOSAL, docs/device_protocol_v2.md). The firmware owns the
/// thresholds; the app never recomputes the level from the temperature.
enum ThermalLevel {
  /// 0: nothing limited.
  normal,

  /// 1: stream capped at 5 fps (JPEG quality unchanged).
  warming,

  /// 2: protection mode: continuous stream and camera off; Wi-Fi, the socket,
  /// STATUS, buttons and SOS stay up.
  hot,

  /// 3: same as [hot] (the die is still rising in protection mode).
  critical;

  /// Wire value to level; `null` for a value this app does not know.
  static ThermalLevel? fromWire(int value) =>
      value >= 0 && value < ThermalLevel.values.length
      ? ThermalLevel.values[value]
      : null;
}
