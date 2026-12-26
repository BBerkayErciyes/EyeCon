// Automatic VL53L1X distance mode (Short / Medium), one state per sensor. Pure functions only: no
// Arduino, no globals, no I/O, so the same logic is tested on a host (test_host/tof_mode_test.cpp).
//
// Why: in bright ambient light Medium only detects to about 0.6-0.8 m; Short keeps about 1.3 m.
// Medium is the default. Long is not used (slower, and little gain for distances above 2 m).
//
// ALL THRESHOLDS BELOW ARE NOT CALIBRATED: they are guesses. Calibrate them from the [tofcal]
// serial lines, indoors and in sunlight.
#pragma once
#include <stdint.h>

namespace tofmode {

enum Mode : uint8_t { kMedium = 0, kShort = 1 };

// Ambient light PER ENABLED SPAD (kcps). The total ambient rate is not comparable between
// readings because the sensor switches SPADs off in bright light. NOT CALIBRATED.
constexpr float kEnterShortAmbient = 40.0f;  // Medium -> Short at or above this
constexpr float kExitShortAmbient = 20.0f;   // Short -> Medium below this
// Consecutive readings needed (one reading per 66 ms). NOT CALIBRATED.
constexpr uint16_t kEnterSamples = 10;  // bright AND no valid distance
constexpr uint16_t kExitSamples = 30;   // dim
// Minimum time in a mode before the ambient light may change it. NOT CALIBRATED.
constexpr uint32_t kMinDwellMs = 2000;
// While Short sees nothing, Medium is tried this often: it reaches further, so a wrong ambient
// threshold cannot leave 1.3-2 m unseen for good. NOT CALIBRATED.
constexpr uint32_t kProbeEveryMs = 2000;
constexpr uint8_t kProbeSamples = 2;  // Medium readings per probe

struct State {
  Mode mode = kMedium;
  bool probing = false;    // in Medium for a moment, on behalf of Short
  uint32_t sinceMs = 0;    // last real mode change (probes do not count)
  uint32_t probeRefMs = 0; // last time Short saw something, or last probe
  uint16_t enterCount = 0, exitCount = 0;
  uint8_t probeCount = 0;
};

inline void reset(State& s, uint32_t now) {
  s = State();
  s.sinceMs = now;
}

inline void change(State& s, Mode m, uint32_t now) {
  reset(s, now);
  s.mode = m;
  s.probeRefMs = now;
}

// Feed one reading taken in s.mode. `valid` = a valid distance was measured. `ambient` is kcps
// per SPAD, negative = unknown (counts for neither direction). Returns the mode to use next.
inline Mode step(State& s, bool valid, float ambient, uint32_t now) {
  const bool bright = ambient >= kEnterShortAmbient;
  const bool dim = ambient >= 0.0f && ambient < kExitShortAmbient;

  if (s.mode == kShort) {
    s.exitCount = dim ? (s.exitCount < kExitSamples ? s.exitCount + 1 : s.exitCount) : 0;
    if (s.exitCount >= kExitSamples && now - s.sinceMs >= kMinDwellMs) {
      change(s, kMedium, now);
    } else if (valid) {
      s.probeRefMs = now;
    } else if (now - s.probeRefMs >= kProbeEveryMs) {
      s.mode = kMedium;  // probe: sinceMs and exitCount are kept
      s.probing = true;
      s.probeCount = 0;
    }
    return s.mode;
  }

  if (s.probing) {
    if (valid || dim) {
      change(s, kMedium, now);  // Medium works here: stay
    } else if (++s.probeCount >= kProbeSamples) {
      s.probing = false;
      s.mode = kShort;
      s.probeRefMs = now;
    }
    return s.mode;
  }

  // Medium: never leave it while it still measures something.
  s.enterCount = (bright && !valid) ? (s.enterCount < kEnterSamples ? s.enterCount + 1 : s.enterCount) : 0;
  if (s.enterCount >= kEnterSamples && now - s.sinceMs >= kMinDwellMs) change(s, kShort, now);
  return s.mode;
}

}  // namespace tofmode
