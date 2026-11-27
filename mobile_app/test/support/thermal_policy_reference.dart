// Hand port of embedded_esp32/v2_softap_bench/src/thermal_policy.h.
//
// The firmware header is pure on purpose, but this machine has no host C++
// compiler, so the PlatformIO native test could not run. These tests pin the
// SAME table through a line-by-line Dart copy. When the header's thresholds or
// rules change, change this file and its test in the same commit.

enum ThermalRefLevel { normal, warming, hot, critical }

const int warmingEnterC = 60;
const int hotEnterC = 66;
const int criticalEnterC = 71;
const int exitHysteresisC = 4;
const int minHoldMs = 30000;

class ThermalRefState {
  final ThermalRefLevel level;
  final int sinceMs;

  const ThermalRefState(this.level, this.sinceMs);
}

int enterThresholdC(ThermalRefLevel level) => switch (level) {
  ThermalRefLevel.warming => warmingEnterC,
  ThermalRefLevel.hot => hotEnterC,
  ThermalRefLevel.critical => criticalEnterC,
  ThermalRefLevel.normal => -128,
};

ThermalRefLevel levelForTemp(int tempC) {
  if (tempC >= criticalEnterC) return ThermalRefLevel.critical;
  if (tempC >= hotEnterC) return ThermalRefLevel.hot;
  if (tempC >= warmingEnterC) return ThermalRefLevel.warming;

  return ThermalRefLevel.normal;
}

int median3(int a, int b, int c) {
  final sorted = [a, b, c]..sort();

  return sorted[1];
}

ThermalRefState step(ThermalRefState state, int medianC, int nowMs) {
  final wanted = levelForTemp(medianC);

  if (wanted.index > state.level.index) return ThermalRefState(wanted, nowMs);

  if (state.level != ThermalRefLevel.normal &&
      wanted.index < state.level.index &&
      medianC < enterThresholdC(state.level) - exitHysteresisC &&
      nowMs - state.sinceMs >= minHoldMs) {
    return ThermalRefState(
      ThermalRefLevel.values[state.level.index - 1],
      nowMs,
    );
  }

  return state;
}
