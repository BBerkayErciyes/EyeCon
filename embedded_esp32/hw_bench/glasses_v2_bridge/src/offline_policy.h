// Offline-Reflex (spec §4): with nobody on the Wi-Fi for kIdleOffMs, the SoftAP (and the camera)
// go off; a button press turns them on again. Pure: no Arduino, so it is tested on a host
// (test_host/offline_policy_test.cpp). Warnings, motors and buttons do not depend on it.
#pragma once
#include <stdint.h>

namespace offline {

constexpr uint32_t kIdleOffMs = 120000;  // also counted from boot

enum Action : uint8_t { kNone = 0, kTurnOff = 1, kTurnOn = 2 };

struct State {
  bool radioOn = true;
  uint32_t idleSinceMs = 0;
};

inline void reset(State& s, uint32_t now) {
  s.radioOn = true;
  s.idleSinceMs = now;
}

// hasClient: a station or WebSocket client is there. keepOn: an SOS is pending or a button is held.
// pressed: a button was pressed since the last call.
inline Action step(State& s, bool hasClient, bool keepOn, bool pressed, uint32_t now) {
  if (hasClient || keepOn || pressed) {
    s.idleSinceMs = now;
    if (s.radioOn) return kNone;
    s.radioOn = true;
    return kTurnOn;
  }
  if (s.radioOn && now - s.idleSinceMs >= kIdleOffMs) {
    s.radioOn = false;
    return kTurnOff;
  }
  return kNone;
}

}  // namespace offline
