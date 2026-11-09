/// Per-side Saver burst trigger, only as far as `docs/device_protocol_v2.md` §4 states it:
///
/// - a side triggers when its ToF reads below [triggerMm] (2.0 m),
/// - it is re-armed after a reading above [rearmMm] (2.5 m),
/// - 3 s cooldown per side ([cooldownMs]), which starts when the burst ends.
///
/// Not specified by the document, so NOT modelled beyond the minimum below (see
/// docs/glasses_simulator.md, "Unspecified Saver details"):
/// the initial armed state, how an out-of-range / error reading (status 1 or 2) counts, what
/// happens to a side that crosses while another side's burst is running, whether the
/// condition is level- or edge-triggered, and whether a burst that ends abnormally starts the
/// cooldown. The choices made here are stated next to each line.
class SaverTrigger {
  /// Side bit in the FRAME `flags` byte and in the burst mask: left = 2, right = 4.
  static const int leftBit = 2;
  static const int rightBit = 4;

  final int triggerMm;
  final int rearmMm;
  final int cooldownMs;

  // Unspecified: initial state. Choice: a side is NOT armed until it has read above
  // [rearmMm] once, so a profile has to start far away.
  final List<bool> _armed = [false, false];
  final List<int> _cooldownUntilMs = [0, 0];

  SaverTrigger({
    this.triggerMm = 2000,
    this.rearmMm = 2500,
    this.cooldownMs = 3000,
  });

  bool armed(bool leftSide) => _armed[leftSide ? 0 : 1];

  /// Feeds one pair of readings (as put on the wire) and returns the mask of sides that
  /// trigger now (0 = none). [burstActive]: a burst is running; nothing triggers then
  /// (unspecified; choice: the side is not evaluated for triggering, re-arming still happens).
  int evaluate({
    required int nowMs,
    required int leftMm,
    required int leftStatus,
    required int rightMm,
    required int rightStatus,
    required bool burstActive,
  }) {
    var mask = 0;
    for (final side in const [0, 1]) {
      final mm = side == 0 ? leftMm : rightMm;
      final status = side == 0 ? leftStatus : rightStatus;

      // Unspecified: status 1 (out of range) and 2 (sensor error) carry mm = 0xFFFF. Choice:
      // only status 0 readings are looked at; others neither trigger nor re-arm.
      if (status != 0) continue;

      if (mm > rearmMm) {
        _armed[side] = true;
        continue;
      }

      // Unspecified: level- vs edge-triggered. Choice: level (armed && below the threshold).
      if (!burstActive &&
          _armed[side] &&
          mm < triggerMm &&
          nowMs >= _cooldownUntilMs[side]) {
        _armed[side] = false;
        mask |= side == 0 ? leftBit : rightBit;
      }
    }
    return mask;
  }

  /// A burst for [mask] ended at [nowMs]: the cooldown of those sides starts (spec §4).
  /// Unspecified: an aborted burst (mode change, drop). Choice: same.
  void burstEnded(int nowMs, int mask) {
    if (mask & leftBit != 0) _cooldownUntilMs[0] = nowMs + cooldownMs;
    if (mask & rightBit != 0) _cooldownUntilMs[1] = nowMs + cooldownMs;
  }

  void reset() {
    _armed[0] = _armed[1] = false;
    _cooldownUntilMs[0] = _cooldownUntilMs[1] = 0;
  }
}
