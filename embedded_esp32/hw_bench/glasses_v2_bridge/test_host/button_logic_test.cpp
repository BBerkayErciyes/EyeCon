// Host unit tests for src/button_logic.h (no Arduino, no board). Build and run on the PC:
//   MSVC (Developer Command Prompt): cl /nologo /EHsc /std:c++17 /W4 /I ..\src button_logic_test.cpp && button_logic_test.exe
//   g++:                             g++ -std=c++17 -Wall -I ../src button_logic_test.cpp -o t && ./t
// Exit code 0 = all passed.
#include <cstdio>
#include <vector>

#include "button_logic.h"

using buttons::kDouble;
using buttons::kHold;
using buttons::kSingle;
using buttons::kTriple;

namespace {

// Same numbers as main.cpp (kDebounceMs, kTapMaxMs, kMultiTapMs, kHoldMs on berkay/safety-availability).
constexpr buttons::Timing kT = {30, 500, 400, 5000};
constexpr uint32_t kPeriod = 5;  // button task period

int failures = 0;

void check(bool ok, const char* what) {
  if (!ok) {
    failures++;
    std::printf("FAIL: %s\n", what);
  }
}

// Drives one button sampled every `period` ms; `pressedAt(t)` gives the raw level.
// Starts at t = 1000 to avoid the zero-time corner. Returns the events with their times.
struct Event {
  uint8_t gesture;
  uint32_t at;
};

template <typename F>
std::vector<Event> run(F pressedAt, uint32_t untilMs, uint32_t period = kPeriod, const buttons::Timing& t = kT) {
  buttons::State s;
  std::vector<Event> out;
  for (uint32_t now = 1000; now <= 1000 + untilMs; now += period) {
    const uint8_t g = buttons::step(s, pressedAt(now - 1000), now, t);
    if (g != buttons::kNone) out.push_back({g, now - 1000});
  }
  return out;
}

// Presses: list of [start, end) intervals in ms (relative).
struct Press {
  uint32_t from, to;
};
auto presses(std::vector<Press> list) {
  return [list](uint32_t t) {
    for (const auto& p : list)
      if (t >= p.from && t < p.to) return true;
    return false;
  };
}

void single_tap() {
  const auto ev = run(presses({{100, 250}}), 2000);
  check(ev.size() == 1 && ev[0].gesture == kSingle, "one 150 ms tap -> single");
  // Released at 250, stable at ~280, sequence closes 400 ms later.
  check(!ev.empty() && ev[0].at >= 680 && ev[0].at <= 700, "single fires ~400 ms after the debounced release");
}

void double_and_triple() {
  auto ev = run(presses({{100, 200}, {350, 450}}), 2000);
  check(ev.size() == 1 && ev[0].gesture == kDouble, "two taps 150 ms apart -> double");

  ev = run(presses({{100, 200}, {350, 450}, {600, 700}}), 2000);
  check(ev.size() == 1 && ev[0].gesture == kTriple, "three taps -> triple");
  // Triple fires on the third (debounced) release, not after the 400 ms gap.
  check(!ev.empty() && ev[0].at >= 725 && ev[0].at <= 740, "triple fires on the third release");
}

void taps_too_far_apart() {
  const auto ev = run(presses({{100, 200}, {800, 900}}), 2500);
  check(ev.size() == 2 && ev[0].gesture == kSingle && ev[1].gesture == kSingle, "gap > 400 ms -> two singles");
}

void bounce_is_ignored() {
  // 10 ms spikes (shorter than the 30 ms debounce) never count.
  const auto ev = run(presses({{100, 110}, {130, 140}, {160, 170}}), 2000);
  check(ev.empty(), "bounces shorter than 30 ms -> no event");
}

void long_press_is_not_a_tap() {
  const auto ev = run(presses({{100, 900}}), 2500);  // 800 ms: not a tap, not a hold
  check(ev.empty(), "800 ms press -> no event");
}

void hold_fires_once_and_no_tap_after() {
  const auto ev = run(presses({{100, 7000}}), 9000);
  check(ev.size() == 1 && ev[0].gesture == kHold, "7 s press -> exactly one hold");
  // Debounced press at ~130, hold 5000 ms later.
  check(!ev.empty() && ev[0].at >= 5125 && ev[0].at <= 5140, "hold fires holdMs after the debounced press");
}

void release_before_hold_is_silent() {
  const auto ev = run(presses({{100, 4900}}), 7000);
  check(ev.empty(), "release before holdMs -> no SOS and no tap");
}

void hold_with_3_s_timing() {
  // berkay/sos-timing uses kHoldMs = 3000: the logic takes it from Timing, nothing else changes.
  const buttons::Timing t3 = {30, 500, 400, 3000};
  auto ev = run(presses({{100, 3500}}), 5000, kPeriod, t3);
  check(ev.size() == 1 && ev[0].gesture == kHold, "3 s timing: 3.4 s press -> hold");
  ev = run(presses({{100, 2900}}), 5000, kPeriod, t3);
  check(ev.empty(), "3 s timing: 2.8 s press -> nothing");
}

void tap_then_hold() {
  // A tap followed (within 400 ms) by a hold: the hold wins, the pending tap is dropped.
  const auto ev = run(presses({{100, 200}, {400, 6000}}), 8000);
  check(ev.size() == 1 && ev[0].gesture == kHold, "tap + hold -> only the hold");
}

void old_bug_3_s_sampling_loses_taps() {
  // Documents the failure seen on 2026-12-08: sampled once per ~3 s (safety task blocked in I2C),
  // a 150 ms tap is not seen and a 5 s hold needs far longer than 5 s.
  auto ev = run(presses({{100, 250}}), 8000, 3040);
  check(ev.empty(), "3 s sampling: a tap is lost (the reason for the button task)");
  ev = run(presses({{100, 5600}}), 12000, 3040);
  check(ev.empty(), "3 s sampling: a 5.5 s hold does not fire");
}

void millis_wraparound() {
  buttons::State s;
  std::vector<uint8_t> ev;
  const uint32_t start = 0xFFFFFFFFu - 200;  // crosses 2^32 during the tap
  for (uint32_t k = 0; k < 400; k++) {
    const uint32_t now = start + k * kPeriod;  // wraps
    const uint32_t rel = k * kPeriod;
    const uint8_t g = buttons::step(s, rel >= 100 && rel < 250, now, kT);
    if (g != buttons::kNone) ev.push_back(g);
  }
  check(ev.size() == 1 && ev[0] == kSingle, "tap across the millis() wrap -> single");
}

// Like run(), but mutes on the first debounced press, as main.cpp does when that press wakes.
template <typename F>
std::vector<Event> runWake(F pressedAt, uint32_t untilMs) {
  buttons::State s;
  std::vector<Event> out;
  bool woke = false;
  for (uint32_t now = 1000; now <= 1000 + untilMs; now += kPeriod) {
    const bool was = s.stable;
    const uint8_t g = buttons::step(s, pressedAt(now - 1000), now, kT);
    if (!woke && !was && s.stable) {
      woke = true;
      buttons::mute(s);
    }
    if (g != buttons::kNone) out.push_back({g, now - 1000});
  }
  return out;
}

void waking_press_is_swallowed() {
  check(runWake(presses({{100, 250}}), 3000).empty(), "waking tap -> no gesture");
  check(runWake(presses({{100, 200}, {350, 450}, {600, 700}}), 3000).empty(), "waking triple -> no mode cycle");
  const auto ev = runWake(presses({{100, 200}, {2000, 2100}}), 4000);
  check(ev.size() == 1 && ev[0].gesture == kSingle, "the press after the waking one is reported");
}

void waking_hold_still_sends_sos() {
  const auto plain = run(presses({{100, 9000}}), 10000);
  const auto woke = runWake(presses({{100, 9000}}), 10000);
  check(plain.size() == 1 && woke.size() == 1 && woke[0].gesture == kHold && woke[0].at == plain[0].at,
        "waking hold -> SOS at the same time as a normal hold");
}

}  // namespace

int main() {
  waking_press_is_swallowed();
  waking_hold_still_sends_sos();
  single_tap();
  double_and_triple();
  taps_too_far_apart();
  bounce_is_ignored();
  long_press_is_not_a_tap();
  hold_fires_once_and_no_tap_after();
  release_before_hold_is_silent();
  hold_with_3_s_timing();
  tap_then_hold();
  old_bug_3_s_sampling_loses_taps();
  millis_wraparound();
  if (failures == 0) std::printf("button_logic_test: all passed\n");
  return failures == 0 ? 0 : 1;
}
