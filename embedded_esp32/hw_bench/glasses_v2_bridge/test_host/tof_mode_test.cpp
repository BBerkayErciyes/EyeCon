// Host unit tests for src/tof_mode.h (no Arduino, no board). Build and run on the PC:
//   MSVC (Developer Command Prompt): cl /nologo /EHsc /std:c++17 /W4 /I ..\src tof_mode_test.cpp && tof_mode_test.exe
//   g++:                             g++ -std=c++17 -Wall -Wextra -I ../src tof_mode_test.cpp -o t && ./t
// Exit code 0 = all passed.
#include <cstdio>

#include "tof_mode.h"

using namespace tofmode;

namespace {

int failures = 0;
void check(const char* name, bool ok) {
  std::printf("%s %s\n", ok ? "PASS" : "FAIL", name);
  if (!ok) failures++;
}

constexpr uint32_t kPeriod = 66;
constexpr float kSun = 100.0f, kIndoor = 5.0f;
constexpr float kBetween = (kEnterShortAmbient + kExitShortAmbient) / 2;

struct Run {
  State s;
  uint32_t now = 0;
  int changes = 0;
  Run() { reset(s, 0); }
  void feed(int n, bool valid, float ambient) {
    for (int i = 0; i < n; i++) {
      now += kPeriod;
      const Mode before = s.mode;
      if (step(s, valid, ambient, now) != before) changes++;
    }
  }
  // Feeds until the mode changes; returns the number of readings, or -1.
  int until(bool valid, float ambient, int max = 1000) {
    for (int i = 1; i <= max; i++) {
      const Mode before = s.mode;
      feed(1, valid, ambient);
      if (s.mode != before) return i;
    }
    return -1;
  }
  void toShort() { until(false, kSun); }
};

}  // namespace

int main() {
  {
    Run r;
    r.feed(2000, false, kIndoor);
    check("indoors, nothing near: stays Medium", r.s.mode == kMedium && r.changes == 0);
  }
  {
    Run r;
    r.feed(2000, true, kSun);
    check("sun, Medium still measures: never leaves Medium", r.changes == 0);
  }
  {
    Run r;
    const int n = r.until(false, kSun);
    check("sun, nothing valid: Short after the minimum dwell",
          r.s.mode == kShort && !r.s.probing && r.now >= kMinDwellMs && n >= kEnterSamples);
  }
  {
    Run r;
    r.feed(100, true, kSun);
    const int n = r.until(false, kSun);
    check("sun, target lost later: Short after kEnterSamples", n == kEnterSamples);
  }
  {
    Run r;
    r.feed(100, true, kSun);
    for (int i = 0; i < 50; i++) {
      r.feed(kEnterSamples - 1, false, kSun);
      r.feed(1, true, kSun);
    }
    check("one valid reading restarts the entry count", r.changes == 0);
  }
  {
    Run r;
    r.feed(500, false, kBetween);
    check("between the thresholds: Medium stays", r.changes == 0);
    r.toShort();
    r.feed(500, true, kBetween);
    check("between the thresholds: Short stays", r.s.mode == kShort && !r.s.probing);
  }
  {
    Run r;
    r.toShort();
    r.feed(500, true, kSun);
    check("Short sees something: no probe", r.s.mode == kShort && !r.s.probing);
  }
  {
    Run r;
    r.toShort();
    const uint32_t t0 = r.now;
    r.until(false, kSun);
    check("Short sees nothing: probes Medium after kProbeEveryMs",
          r.s.mode == kMedium && r.s.probing && r.now - t0 >= kProbeEveryMs &&
              r.now - t0 < kProbeEveryMs + 2 * kPeriod);
    const int n = r.until(false, kSun);
    check("empty probe: back to Short after kProbeSamples", r.s.mode == kShort && n == kProbeSamples);
  }
  {
    Run r;
    r.toShort();
    r.until(false, kSun);
    r.feed(1, true, kSun);
    check("probe finds something: stays in Medium", r.s.mode == kMedium && !r.s.probing);
    const uint32_t t0 = r.now;
    r.until(false, kSun);
    check("after that, the dwell applies before Short", r.s.mode == kShort && r.now - t0 >= kMinDwellMs);
  }
  {
    Run r;
    r.toShort();
    r.until(false, kSun);
    r.feed(1, false, kIndoor);
    check("probe in dim light: stays in Medium", r.s.mode == kMedium && !r.s.probing);
  }
  {
    Run r;
    r.toShort();
    const uint32_t t0 = r.now;
    r.until(true, kIndoor);
    check("dim again with a target: Medium after exit count and dwell",
          r.s.mode == kMedium && !r.s.probing && r.now - t0 >= kMinDwellMs);
  }
  {
    Run r;
    r.toShort();
    r.feed(kExitSamples - 1, true, kIndoor);
    r.feed(1, true, kSun);
    r.feed(kExitSamples - 1, true, kIndoor);
    check("one bright reading restarts the exit count", r.s.mode == kShort);
  }
  {
    Run r;
    r.toShort();
    r.feed(500, true, -1.0f);
    check("unknown ambient does not leave Short", r.s.mode == kShort);
    Run m;
    m.feed(500, false, -1.0f);
    check("unknown ambient does not leave Medium", m.changes == 0);
  }
  {
    Run r;
    r.toShort();
    r.changes = 0;
    r.feed(909, false, kSun);  // 60 s of sun with nothing in range
    check("one probe (two switches) per ~2 s at most", r.changes > 0 && r.changes <= static_cast<int>(2 * 60000 / kProbeEveryMs));
  }
  std::printf("%s (%d failed)\n", failures ? "FAILED" : "ALL PASSED", failures);
  return failures ? 1 : 0;
}
