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
// PROVISIONAL (2026-12-11): set from the requested behaviour, NOT from a measurement. They stay
// provisional until the IR-thermometer calibration table in docs/thermal_calibration.md is filled
// and these values are re-derived from it. Needs Cem's review and a flash before any use.
//   NORMAL   < 70 C : stream at the requested fps (up to 15)
//   WARMING 70..74 C: stream capped at kWarmingFps (5 fps)
//   HOT     75..79 C: protection mode, continuous stream off AND camera off (esp_camera_deinit)
//   CRITICAL >= 80 C: same action as HOT (camera already off); kept as its own level so the logs
//                     and STATUS show the die is still rising in protection mode
constexpr int kWarmingEnterC = 70;
constexpr int kHotEnterC = 75;
constexpr int kCriticalEnterC = 80;

// Leaving a level needs the temperature to fall this far below that level's entry
// threshold AND the level to have been held for at least kMinHoldMs. One level at a time.
constexpr int kExitHysteresisC = 4;
constexpr uint32_t kMinHoldMs = 30000;

// Actions per level (applied by main.cpp).
// WARMING throttles again (2026-12-11, with WARMING now entering at 70 C): fps capped at
// kWarmingFps. JPEG quality is NOT changed any more (kWarmingQualityAdd = 0): STREAM_STATE echoes
// the quality really used and the phone sends that value back in STREAM_CONTROL, so a +N here
// would creep up on every reconnect. The 70 C motor trip (kTripTempC in main.cpp) is unchanged.
constexpr bool kWarmingThrottles = true;
constexpr uint8_t kWarmingFps = 5;          // stream rate cap while WARMING
constexpr uint8_t kWarmingQualityAdd = 0;   // JPEG quality unchanged while WARMING

// Protection mode: from this level up the camera is switched off (stream off as well) so the
// die can cool; it is re-initialised when the level falls below it. The SoftAP, the WebSocket,
// STATUS (incl. chipTempC/thermalLevel), BUTTON_EVENT and the whole SOS path stay alive in
// EVERY level: nothing here may touch them.
constexpr Level kCameraOffFrom = kHot;
constexpr bool cameraOffAt(Level level) { return level >= kCameraOffFrom; }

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
