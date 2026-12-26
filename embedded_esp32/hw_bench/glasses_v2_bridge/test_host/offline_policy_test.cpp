// Host unit tests for src/offline_policy.h (no Arduino, no board). Build and run on the PC:
//   MSVC (Developer Command Prompt): cl /nologo /EHsc /std:c++17 /W4 /I ..\src offline_policy_test.cpp && offline_policy_test.exe
//   g++:                             g++ -std=c++17 -Wall -Wextra -I ../src offline_policy_test.cpp -o t && ./t
// Exit code 0 = all passed.
#include <cstdio>

#include "offline_policy.h"

using namespace offline;

namespace {
int failures = 0;
void check(const char* name, bool ok) {
  std::printf("%s %s\n", ok ? "PASS" : "FAIL", name);
  if (!ok) failures++;
}
}  // namespace

int main() {
  {
    State s;
    reset(s, 1000);
    check("from boot: still on just before 2 min", step(s, false, false, false, 1000 + kIdleOffMs - 1) == kNone);
    check("from boot: off at 2 min", step(s, false, false, false, 1000 + kIdleOffMs) == kTurnOff && !s.radioOn);
    check("off is reported once", step(s, false, false, false, 1000 + 2 * kIdleOffMs) == kNone);
    check("press: on again", step(s, false, false, true, 500000) == kTurnOn && s.radioOn);
    check("2 min start again after a wake", step(s, false, false, false, 500000 + kIdleOffMs - 1) == kNone &&
                                                 step(s, false, false, false, 500000 + kIdleOffMs) == kTurnOff);
  }
  {
    State s;
    reset(s, 0);
    bool stayed = true;
    for (uint32_t t = 0; t < 600000; t += 1000) stayed = stayed && step(s, true, false, false, t) == kNone;
    check("a client keeps it on", stayed && s.radioOn);
    check("client gone: the 2 min count from then", step(s, false, false, false, 599000 + kIdleOffMs - 1) == kNone &&
                                                       step(s, false, false, false, 599000 + kIdleOffMs) == kTurnOff);
  }
  {
    State s;
    reset(s, 0);
    check("SOS or a held button: never off", step(s, false, true, false, 10 * kIdleOffMs) == kNone && s.radioOn);
    check("SOS while asleep turns it on",
          step(s, false, false, false, 12 * kIdleOffMs) == kTurnOff &&
              step(s, false, true, false, 12 * kIdleOffMs + 1) == kTurnOn);
  }
  {
    State s;
    reset(s, 0xFFFFFFFFu - 1000);
    check("millis wrap: not off early", step(s, false, false, false, 5000) == kNone);
    check("millis wrap: off after 2 min", step(s, false, false, false, kIdleOffMs) == kTurnOff);
  }
  std::printf("%s (%d failed)\n", failures ? "FAILED" : "ALL PASSED", failures);
  return failures ? 1 : 0;
}
