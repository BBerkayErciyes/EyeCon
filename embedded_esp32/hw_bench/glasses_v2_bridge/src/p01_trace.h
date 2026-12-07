// P-01 latency trace (SRS: obstacle warning <= 200 ms). Built only with -DP01_TRACE=1; with the
// flag off every P01(...) hook in main.cpp expands to nothing.
//
// It only OBSERVES the reflex: it never changes a duty, a threshold or the task timing beyond the
// few microseconds of micros() calls and struct copies. No heap. One producer (the safety task),
// one consumer (the loop task, on a serial command).
//
// Timestamps are micros() and wrap after about 71 minutes: the host subtracts modulo 2^32.
#pragma once

#ifndef P01_TRACE
#define P01_TRACE 0
#endif

#if !P01_TRACE
#define P01(...)
#else
#define P01(...) __VA_ARGS__

#include <Arduino.h>
#include <math.h>

namespace p01 {

enum Fault : uint8_t { kI2cError = 1, kPowerLoss = 2, kPowerBack = 3, kStall = 4, kTrip = 5 };
constexpr uint8_t kNoSensor = 255, kNoStatus = 255;
constexpr uint8_t kFlagStarted = 0x01, kFlagHaptic = 0x02, kFlagMotorWasOn = 0x04,
                  kFlagFaultSincePrev = 0x08, kFlagFaultSinceClear = 0x10;
constexpr uint32_t kRecords = 128;

struct Record {
  uint8_t isFault, sensor, kind, prevStatus, duty, flags, level;
  uint16_t prevMm, mm;
  int16_t die10;
  uint32_t prevNotReadyUs, prevSampleUs, clearNotReadyUs, sampleUs, pwmUs;
};

struct Sensor {
  uint32_t lastNotReadyUs;  // last poll of this sensor that found no data
  uint32_t prevNotReadyUs, prevSampleUs;
  uint32_t clearNotReadyUs;  // same, for the last sample that saw clear space
  uint32_t faultsAtPrev, faultsAtClear;
  uint32_t lastOnUs;  // last time the motor with this index was seen running
  uint16_t prevMm;
  uint8_t prevStatus;
  bool everOn;
};

Record ring[kRecords];
volatile uint32_t head = 0;  // records ever written
uint32_t faults = 0;
Sensor sensors[2] = {{0, 0, 0, 0, 0, 0, 0, 0xFFFF, kNoStatus, false},
                     {0, 0, 0, 0, 0, 0, 0, 0xFFFF, kNoStatus, false}};
Record pending[2];
uint32_t pendingFaultsAtPrev[2], pendingFaultsAtClear[2];
bool hasPending[2] = {false, false};

inline void push(const Record& r) {
  ring[head % kRecords] = r;
  __sync_synchronize();
  head = head + 1;
}

inline void fault(uint8_t kind, uint8_t sensor) {
  faults++;
  if (kind == kPowerLoss) sensors[0].prevStatus = sensors[1].prevStatus = kNoStatus;
  Record r = {};
  r.isFault = 1;
  r.kind = kind;
  r.sensor = sensor;
  r.pwmUs = micros();
  push(r);
}

inline void notReady(int i, uint32_t askUs) { sensors[i].lastNotReadyUs = askUs; }

// A new measurement was read. status: 0 valid, 1 outOfRange, 2 invalid.
inline void sample(int i, uint32_t readyUs, uint8_t status, uint16_t mm, int dutyBefore,
                   int dutyAfter, uint16_t offMm) {
  Sensor& s = sensors[i];
  if (dutyBefore == 0 && dutyAfter > 0) {
    Record r = {};
    r.sensor = (uint8_t)i;
    r.prevStatus = s.prevStatus;
    r.prevMm = s.prevMm;
    r.prevNotReadyUs = s.prevNotReadyUs;
    r.prevSampleUs = s.prevSampleUs;
    r.clearNotReadyUs = s.clearNotReadyUs;
    r.sampleUs = readyUs;
    r.mm = mm;
    r.duty = (uint8_t)dutyAfter;
    pending[i] = r;
    pendingFaultsAtPrev[i] = s.faultsAtPrev;
    pendingFaultsAtClear[i] = s.faultsAtClear;
    hasPending[i] = true;
  }
  s.prevStatus = status;
  s.prevMm = mm;
  s.prevSampleUs = readyUs;
  s.prevNotReadyUs = s.lastNotReadyUs;
  s.faultsAtPrev = faults;
  if (status == 1 || (status == 0 && mm > offMm)) {
    s.clearNotReadyUs = s.lastNotReadyUs;
    s.faultsAtClear = faults;
  }
}

inline void motorBefore(int i, uint32_t lastPwm) {
  if (lastPwm == 0 || lastPwm == 0xFFFFFFFF) return;
  sensors[i].lastOnUs = micros();
  sensors[i].everOn = true;
}

// Right after the PWM of motor i was (or did not need to be) written.
inline void motorAfter(int i, bool started, bool haptic, float dieC, uint8_t level) {
  if (!hasPending[i]) return;
  hasPending[i] = false;
  Record& r = pending[i];
  r.pwmUs = micros();
  const Sensor& s = sensors[i];
  if (started) r.flags |= kFlagStarted;
  if (haptic) r.flags |= kFlagHaptic;
  if (s.everOn && (int32_t)(s.lastOnUs - r.clearNotReadyUs) > 0) r.flags |= kFlagMotorWasOn;
  if (faults != pendingFaultsAtPrev[i]) r.flags |= kFlagFaultSincePrev;
  if (faults != pendingFaultsAtClear[i]) r.flags |= kFlagFaultSinceClear;
  r.die10 = isnan(dieC) ? -1 : (int16_t)lroundf(dieC * 10);
  r.level = level;
  push(r);
}

// Loop task only.
inline void dump(uint32_t from) {
  const uint32_t end = head;
  __sync_synchronize();
  if (end - from > kRecords) {
    Serial.printf("P01L,%lu\n", (unsigned long)(end - from - kRecords));
    from = end - kRecords;
  }
  for (uint32_t n = from; n != end; n++) {
    const Record r = ring[n % kRecords];
    if (r.isFault) {
      Serial.printf("P01F,%lu,%u,%u,%lu\n", (unsigned long)n, r.kind, r.sensor, (unsigned long)r.pwmUs);
    } else {
      Serial.printf("P01E,%lu,%u,%u,%u,%u,%u,%u,%lu,%lu,%lu,%lu,%lu,%d,%u\n", (unsigned long)n, r.sensor,
                    r.prevStatus, r.prevMm, r.mm, r.duty, r.flags, (unsigned long)r.prevNotReadyUs,
                    (unsigned long)r.prevSampleUs, (unsigned long)r.clearNotReadyUs,
                    (unsigned long)r.sampleUs, (unsigned long)r.pwmUs, r.die10, r.level);
    }
  }
  Serial.printf("P01D,%lu\n", (unsigned long)end);
}

}  // namespace p01
#endif  // P01_TRACE
