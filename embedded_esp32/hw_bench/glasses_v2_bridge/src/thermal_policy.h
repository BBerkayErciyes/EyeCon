// Thermal state machine for the v2 SoftAP bench. Pure functions only: no Arduino,
// no globals, no I/O, so the same logic can be tested on a host.
//
// ALL THRESHOLDS LIVE IN THIS ONE HEADER and are TEMPORARY:
//  * They are compared with the ESP32-S3 on-die sensor (temperatureRead()), i.e. a DIE
//    temperature. Espressif's operating-temperature limits (-40 ~ 65 C for the R8
//    modules, 85 C only with PSRAM ECC) are AMBIENT limits, a different quantity, and
//    the die runs hotter than the air around the board. The numbers below are therefore
//    not a datasheet limit and not a skin-contact limit; the surface temperature the
//    wearer feels must be measured (docs/thermal_calibration.md) and these values
//    re-derived from that table.
//  * They were set by the team before any calibration. On the bench the die already
//    read 64-74 C while streaming, so with these values a normal Full stream can reach
//    HOT or CRITICAL. Tune them with measurements, not by feel.
#pragma once
#include <stdint.h>

namespace thermal {

enum Level : uint8_t { kNormal = 0, kWarming = 1, kHot = 2, kCritical = 3 };

// Entry thresholds, die temperature in whole degrees Celsius (level N starts at >=).
constexpr int kWarmingEnterC = 60;   // NORMAL  < 60
constexpr int kHotEnterC = 66;       // WARMING 60..65
constexpr int kCriticalEnterC = 71;  // HOT     66..70, CRITICAL >= 71

// Leaving a level needs the temperature to fall this far below that level's entry
// threshold AND the level to have been held for at least kMinHoldMs. One level at a time.
constexpr int kExitHysteresisC = 4;
constexpr uint32_t kMinHoldMs = 30000;

// Actions per level (applied by main.cpp).
// WARMING throttle switch. false (decision 2026-12-08): die 55-60 C is acceptable on this board,
// so WARMING keeps the requested fps and JPEG quality; the level is still computed and reported
// in STATUS. HOT (stream off), CRITICAL (camera off) and the 70 C motor trip are unchanged.
// Set to true to restore the old 5 fps / quality +8 behaviour below.
constexpr bool kWarmingThrottles = false;
constexpr uint8_t kWarmingFps = 5;          // stream rate cap while WARMING (only if kWarmingThrottles)
constexpr uint8_t kWarmingQualityAdd = 8;   // JPEG quality number +8 (only if kWarmingThrottles)

struct State {
  Level level;
  uint32_t sinceMs;  // when `level` was entered
};

constexpr int enterThresholdC(Level level) {
  return level == kWarming ? kWarmingEnterC
         : level == kHot   ? kHotEnterC
         : level == kCritical ? kCriticalEnterC
                              : -128;
}

// Level the temperature alone asks for (no hysteresis).
constexpr Level levelForTemp(int tempC) {
  return tempC >= kCriticalEnterC ? kCritical
         : tempC >= kHotEnterC    ? kHot
         : tempC >= kWarmingEnterC ? kWarming
                                   : kNormal;
}

constexpr int median3(int a, int b, int c) {
  return a > b ? (b > c ? b : (a > c ? c : a)) : (a > c ? a : (b > c ? c : b));
}

// One step with the median temperature. Rising is immediate (jumps to the asked level);
// falling is one level per step and only after the exit margin and the hold time.
inline State step(State state, int medianC, uint32_t nowMs) {
  const Level wanted = levelForTemp(medianC);
  if (wanted > state.level) return State{wanted, nowMs};
  if (state.level != kNormal && wanted < state.level &&
      medianC < enterThresholdC(state.level) - kExitHysteresisC &&
      (uint32_t)(nowMs - state.sinceMs) >= kMinHoldMs) {
    return State{(Level)(state.level - 1), nowMs};
  }
  return state;
}

}  // namespace thermal
