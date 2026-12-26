// Button debounce / tap / hold logic: pure, no Arduino or FreeRTOS, so it also builds on the host
// (test_host/button_logic_test.cpp). main.cpp samples the pins in its button task and calls step();
// the behaviour is the same as the old pollButtons() inside the safety task.
#pragma once

#include <stdint.h>

namespace buttons {

// Gesture codes: 0..2 are BUTTON_EVENT gestures (spec), kHold is internal (SOS).
constexpr uint8_t kSingle = 0, kDouble = 1, kTriple = 2, kHold = 3;
constexpr uint8_t kNone = 0xFF;  // step() produced no event

struct Timing {
  uint32_t debounceMs;  // raw level must stay this long before it counts
  uint32_t tapMaxMs;    // a press longer than this is not a tap
  uint32_t multiTapMs;  // gap after the last release that closes a tap sequence
  uint32_t holdMs;      // press held this long = hold (once per press)
};

struct State {
  bool raw = false, stable = false, holdSent = false;  // true = pressed
  bool muted = false;  // the current tap sequence only woke the glasses: report no tap gesture
  uint32_t changeMs = 0, pressMs = 0, lastReleaseMs = 0;
  uint8_t taps = 0;
};

// Call right after the press that woke the glasses: that whole tap sequence gives no single,
// double or triple. A hold still works, with the same timing.
inline void mute(State& b) { b.muted = true; }

inline uint8_t detect(State& b, bool pressed, uint32_t now, const Timing& t) {
  uint8_t event = kNone;
  if (pressed != b.raw) {
    b.raw = pressed;
    b.changeMs = now;
  }
  if (b.raw != b.stable && now - b.changeMs >= t.debounceMs) {
    b.stable = b.raw;
    if (b.stable) {
      b.pressMs = now;
      b.holdSent = false;
    } else {
      const uint32_t held = now - b.pressMs;
      if (b.holdSent || held > t.tapMaxMs) {
        b.taps = 0;
      } else {
        b.taps++;
        b.lastReleaseMs = now;
        if (b.taps >= 3) {
          b.taps = 0;
          return kTriple;
        }
      }
    }
  }
  if (b.stable && !b.holdSent && now - b.pressMs >= t.holdMs) {
    b.holdSent = true;
    b.taps = 0;
    event = kHold;
  } else if (!b.stable && b.taps > 0 && now - b.lastReleaseMs >= t.multiTapMs) {
    event = b.taps == 1 ? kSingle : kDouble;
    b.taps = 0;
  }
  return event;
}

// One sample of one button. `pressed` is the raw pin level (true = pressed), `now` in ms
// (wrap-safe unsigned arithmetic). Returns a gesture code or kNone; at most one event per call.
inline uint8_t step(State& b, bool pressed, uint32_t now, const Timing& t) {
  const uint8_t event = detect(b, pressed, now, t);
  if (!b.muted) return event;
  if (!b.stable && !b.raw && b.taps == 0) b.muted = false;  // the sequence is over
  return event == kHold ? event : kNone;
}

}  // namespace buttons
