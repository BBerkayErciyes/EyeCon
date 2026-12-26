// Hand port of embedded_esp32/hw_bench/glasses_v2_bridge/src/thermal_policy.h (the
// v2_softap_bench copy has the same thresholds). PROVISIONAL values (2026-12-11) until the
// IR-thermometer table in docs/thermal_calibration.md is filled; firmware needs Cem's review
// and a flash.
//
// The firmware header is pure on purpose, but this machine has no host C++
// compiler, so the PlatformIO native test could not run. These tests pin the
// SAME table through a line-by-line Dart copy. When the header's thresholds or
// rules change, change this file and its test in the same commit.

enum ThermalRefLevel { normal, warming, hot, critical }

const int warmingEnterC = 70;
const int hotEnterC = 75;
const int criticalEnterC = 80;
const int exitHysteresisC = 4;
const int minHoldMs = 30000;

/// WARMING: stream capped at this fps, JPEG quality unchanged.
const bool warmingThrottles = true;
const int warmingFps = 5;
const int warmingQualityAdd = 0;

/// Protection mode: stream off and camera off from HOT up.
bool cameraOffAt(ThermalRefLevel level) =>
    level.index >= ThermalRefLevel.hot.index;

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
