// tof_motor_simple: two VL53L1X (A, B) each drive one coin motor with a continuous,
// distance-proportional duty. No Wi-Fi.
// Serial output after boot:
//   "A=0.870 73 B=1.700 49"        distance in m and applied duty percent per side ("--", 0 = invalid)
//   "INVALID t=12.345 A"            one line per invalid reading, with elapsed seconds
//   "I2C t=12.345 A probe"          I2C error (first of a run, then at most every kI2cLogEveryMs)
//   "Power loss: ..." / "Power back: ..." / "First valid reading ..."  rail cut / recovery
//   "Button N pressed|released x.xx s|held 5.0 s"
//   "T=45.2"                        die temperature every kTempPrintEveryMs
// A slide switch can cut the 3V3 rail (ToF VIN, motor driver VM/STBY): see powerLost().
#include <Arduino.h>
#include <VL53L1X.h>
#include <Wire.h>

#include <math.h>

// ---- Tunables ------------------------------------------------------------------------
// Duty (percent) is linear in distance between D_NEAR and D_FAR:
//   D_NEAR <= d <= D_FAR : duty = DUTY_MIN + (DUTY_MAX - DUTY_MIN) * (D_FAR - d) / (D_FAR - D_NEAR)
//   d < D_NEAR           : DUTY_MAX
// d < D_FAR turns the motor on. From D_FAR to D_OFF the state is kept (off stays off, on
// drops to DUTY_MIN). Above D_OFF, or on an invalid reading, the motor is off.
static const int DUTY_MIN = 40;    // percent; 30 percent was not felt on this bench, 40 was
static const int DUTY_MAX = 100;   // percent
static const float D_FAR = 2.0f;   // m: duty = DUTY_MIN
static const float D_NEAR = 0.2f;  // m: duty = DUTY_MAX
static const float D_OFF = 2.5f;   // m: motor off above this
static const int DUTY_STEP_MIN = 2;  // only rewrite PWM when duty changes by >= this (points)
// ----------------------------------------------------------------------------------------

static const int kSdaPin = 5;      // D4
static const int kSclPin = 6;      // D5
static const int kXshutAPin = 1;   // D0
static const int kXshutBPin = 2;   // D1
static const int kMotorAPin = 4;   // D3, driver AIN1 (PWM); AIN2 wired to GND
static const int kMotorBPin = 7;   // D8, driver BIN1 (PWM); BIN2 wired to GND
static const int kButton1Pin = 9;  // D10, to GND, INPUT_PULLUP (shared with unused SD pins)
static const int kButton2Pin = 8;  // D9, to GND, INPUT_PULLUP
static const uint32_t kDebounceMs = 30;
static const uint32_t kLongHoldMs = 5000;  // only printed; no action is attached
static const uint8_t kLedcA = 4;
static const uint8_t kLedcB = 5;
static const uint32_t kPwmHz = 20000;
// 10 bits at 20 kHz (80 MHz / 20 kHz = 4000 ticks, so up to 11 bits fit): 100 percent is
// 1023/1023 (always high) and 40 percent is 409/1023 = 39.98 percent.
static const uint8_t kPwmBits = 10;
static const uint32_t kPwmMax = (1u << kPwmBits) - 1;

static const uint32_t kI2cHz = 100000;
// One failed transfer may block at most this long. A sensor register read is a write plus a
// read (2 transfers), so one failed read blocks <= 2 x 20 ms = 40 ms < 0.05 s.
static const uint16_t kWireTimeoutMs = 20;   // was the core default of 50 ms
static const uint16_t kSensorTimeoutMs = 50; // Pololu setTimeout(): init() wait; was 200 ms
static const uint8_t kAddr[2] = {0x30, 0x31};
static const int kXshut[2] = {kXshutAPin, kXshutBPin};
static const uint32_t kBudgetUs = 33000;
static const uint32_t kPeriodMs = 66;    // inter-measurement period, as in hw_bench
static const uint32_t kStaleMs = 500;    // no new measurement for this long = sensor not answering
static const uint32_t kI2cFailMs = 100;  // I2C errors lasting this long = power loss
static const uint32_t kRetryMs = 1000;   // address re-assignment retry period after power loss
static const uint32_t kI2cLogEveryMs = 100;  // rate limit for I2C error lines within a run
static const float kTripTempC = 70.0f;
static const uint32_t kTempCheckEveryMs = 5000;   // trip check
static const uint32_t kTempPrintEveryMs = 10000;  // "T=xx.x" line

static VL53L1X tof[2];
static int duty[2] = {0, 0};  // applied duty in percent, 0 = off
static bool valid[2] = {false, false};
static float meters[2] = {0, 0};
static uint32_t lastReadMs[2] = {0, 0};
static uint32_t lastTempCheckMs = 0;
static uint32_t lastTempPrintMs = 0;
static bool tempTripped = false;
static bool sensorsUp = false;           // false while waiting for the rail / re-addressing
static uint32_t errSinceMs[2] = {0, 0};  // start of the current run of I2C errors, 0 = none
static uint32_t errLoggedMs[2] = {0, 0};
static uint32_t outageStartMs = 0;       // first I2C error of the current outage, 0 = none
static uint32_t lastErrAnyMs = 0;
static uint32_t lossMs = 0;              // when power loss was classified
static uint32_t lastRetryMs = 0;
static uint32_t recoveredMs = 0;         // when sensors were re-addressed
static bool awaitFirstValid = false;

#ifdef LOOP_STATS
static uint32_t loopLastUs = 0;
static uint32_t loopMaxUs = 0;
static uint32_t probeMaxUs = 0, readyMaxUs = 0, readMaxUs = 0;
#define TIMED(maxvar, stmt) do { uint32_t t0_ = micros(); stmt; uint32_t d_ = micros() - t0_; if (d_ > maxvar) maxvar = d_; } while (0)
#else
#define TIMED(maxvar, stmt) stmt
#endif

struct Button {
  int pin;
  int number;
  bool raw;           // last raw level (true = pressed)
  bool stable;        // debounced state (true = pressed)
  uint32_t changeMs;  // when raw last changed
  uint32_t pressMs;   // when the debounced press started
  bool longPrinted;
};
static Button buttons[2] = {{kButton1Pin, 1, false, false, 0, 0, false},
                            {kButton2Pin, 2, false, false, 0, 0, false}};

static float elapsedS() { return millis() / 1000.0f; }
static char sideName(int i) { return i == 0 ? 'A' : 'B'; }

static int currentDuty(int i) { return tempTripped ? 0 : duty[i]; }

static void applyMotor(int i) {
  uint32_t value = (static_cast<uint32_t>(currentDuty(i)) * kPwmMax + 50) / 100;
  ledcWrite(i == 0 ? kLedcA : kLedcB, value);
}

// Both motors to 0 (PWM duty 0 = pin held LOW) right now. Used on the first I2C error, before
// anything is classified. A motor only restarts from a fresh valid reading of its own side
// (nextDuty is then called with cur = 0, so no stale duty or hysteresis state is reused).
static void haltMotors() {
  for (int i = 0; i < 2; i++) {
    duty[i] = 0;
    valid[i] = false;
    applyMotor(i);
  }
}

// Next duty (percent, 0 = off) for a valid distance d given the applied duty cur.
static int nextDuty(float d, int cur) {
  if (d > D_OFF) return 0;
  if (d >= D_FAR) return cur > 0 ? DUTY_MIN : 0;  // keep state; an "on" motor drops to DUTY_MIN
  int target = DUTY_MAX;
  if (d > D_NEAR) {
    target = static_cast<int>(lroundf(DUTY_MIN + (DUTY_MAX - DUTY_MIN) * (D_FAR - d) / (D_FAR - D_NEAR)));
  }
  if (cur == 0) return target;                      // entering: no jitter filter
  return abs(target - cur) >= DUTY_STEP_MIN ? target : cur;
}

// First error of a run: motors off at once. Logged at the start of a run and then at most
// every kI2cLogEveryMs.
static void onI2cError(int i, const char* what) {
  uint32_t now = millis();
  if (errSinceMs[i] == 0) {
    errSinceMs[i] = now;
    haltMotors();
  }
  if (outageStartMs == 0) outageStartMs = now;
  lastErrAnyMs = now;
  if (errLoggedMs[i] == 0 || now - errLoggedMs[i] >= kI2cLogEveryMs) {
    errLoggedMs[i] = now;
    Serial.printf("I2C t=%.3f %c %s\n", now / 1000.0f, sideName(i), what);
  }
}

// XSHUT: OUTPUT LOW = sensor off; INPUT (high-Z) = sensor on. Never drive HIGH.
static bool bringUp() {
  for (int i = 0; i < 2; i++) {
    pinMode(kXshut[i], OUTPUT);
    digitalWrite(kXshut[i], LOW);
  }
  delay(20);
  for (int i = 0; i < 2; i++) {
    pinMode(kXshut[i], INPUT);
    delay(10);
    tof[i].setBus(&Wire);
    tof[i].setAddress(0x29);
    tof[i].setTimeout(kSensorTimeoutMs);
    if (!tof[i].init()) return false;
    tof[i].setAddress(kAddr[i]);
  }
  for (int i = 0; i < 2; i++) {
    tof[i].setDistanceMode(VL53L1X::Medium);
    tof[i].setMeasurementTimingBudget(kBudgetUs);
    tof[i].startContinuous(kPeriodMs);
  }
  return true;
}

static void printLine() {
  char a[12], b[12];
  if (valid[0]) snprintf(a, sizeof a, "%.3f", meters[0]); else snprintf(a, sizeof a, "--");
  if (valid[1]) snprintf(b, sizeof b, "%.3f", meters[1]); else snprintf(b, sizeof b, "--");
  Serial.printf("A=%s %d B=%s %d\n", a, currentDuty(0), b, currentDuty(1));
}

// Rail cut (or a sensor stopped answering): motors off with the pins held LOW (never HIGH
// while the rail may be off), sensors marked uninitialized, XSHUT held LOW.
static void powerLost(const char* which) {
  haltMotors();
  for (int i = 0; i < 2; i++) errSinceMs[i] = 0;
  ledcDetachPin(kMotorAPin);
  ledcDetachPin(kMotorBPin);
  pinMode(kMotorAPin, OUTPUT);
  digitalWrite(kMotorAPin, LOW);
  pinMode(kMotorBPin, OUTPUT);
  digitalWrite(kMotorBPin, LOW);
  for (int i = 0; i < 2; i++) {
    pinMode(kXshut[i], OUTPUT);
    digitalWrite(kXshut[i], LOW);
  }
  sensorsUp = false;
  uint32_t now = millis();
  lossMs = now;
  lastRetryMs = now;
  if (outageStartMs == 0) outageStartMs = now;
  Serial.printf("Power loss t=%.3f: sensor %s stopped answering, %.3f s after the first I2C error, motors off\n",
                now / 1000.0f, which, (now - outageStartMs) / 1000.0f);
}

// Called every kRetryMs while sensors are down. Resets the I2C bus, then re-assigns addresses.
static void tryRecover() {
#ifdef LOOP_STATS
  uint32_t r0 = millis();
#endif
  Wire.end();
  Wire.begin(kSdaPin, kSclPin, kI2cHz);
  Wire.setTimeOut(kWireTimeoutMs);
#ifdef LOOP_STATS
  uint32_t r1 = millis();
#endif
  bool up = bringUp();
#ifdef LOOP_STATS
  Serial.printf("REC wire_reset_ms=%lu bringup_ms=%lu ok=%d\n", static_cast<unsigned long>(r1 - r0),
                static_cast<unsigned long>(millis() - r1), up ? 1 : 0);
#endif
  if (!up) return;
  ledcAttachPin(kMotorAPin, kLedcA);
  ledcAttachPin(kMotorBPin, kLedcB);
  ledcWrite(kLedcA, 0);
  ledcWrite(kLedcB, 0);
  uint32_t now = millis();
  lastReadMs[0] = lastReadMs[1] = now;
  errSinceMs[0] = errSinceMs[1] = 0;
  errLoggedMs[0] = errLoggedMs[1] = 0;
  sensorsUp = true;
  recoveredMs = now;
  awaitFirstValid = true;
  Serial.printf("Power back t=%.3f: both sensors re-addressed %.3f s after the loss line, %.3f s after the first I2C error\n",
                now / 1000.0f, (now - lossMs) / 1000.0f, (now - outageStartMs) / 1000.0f);
}

static void pollButtons() {
  uint32_t now = millis();
  for (Button& b : buttons) {
    bool raw = digitalRead(b.pin) == LOW;
    if (raw != b.raw) {
      b.raw = raw;
      b.changeMs = now;
    }
    if (b.raw != b.stable && now - b.changeMs >= kDebounceMs) {
      b.stable = b.raw;
      if (b.stable) {
        b.pressMs = now;
        b.longPrinted = false;
        Serial.printf("Button %d pressed\n", b.number);
      } else {
        Serial.printf("Button %d released %.2f s\n", b.number, (now - b.pressMs) / 1000.0f);
      }
    }
    if (b.stable && !b.longPrinted && now - b.pressMs >= kLongHoldMs) {
      b.longPrinted = true;
      Serial.printf("Button %d held 5.0 s\n", b.number);
    }
  }
}

void setup() {
  // Motors off first, before anything else can fail or restart.
  pinMode(kMotorAPin, OUTPUT);
  digitalWrite(kMotorAPin, LOW);
  pinMode(kMotorBPin, OUTPUT);
  digitalWrite(kMotorBPin, LOW);
  ledcSetup(kLedcA, kPwmHz, kPwmBits);
  ledcAttachPin(kMotorAPin, kLedcA);
  ledcSetup(kLedcB, kPwmHz, kPwmBits);
  ledcAttachPin(kMotorBPin, kLedcB);
  ledcWrite(kLedcA, 0);
  ledcWrite(kLedcB, 0);

  Serial.begin(115200);
  delay(1500);
  Wire.begin(kSdaPin, kSclPin, kI2cHz);
  Wire.setTimeOut(kWireTimeoutMs);
  Serial.println("tof_motor_simple ready");
  pinMode(kButton1Pin, INPUT_PULLUP);
  pinMode(kButton2Pin, INPUT_PULLUP);
  // Motors stay off until both sensors are up; if they are not (rail off at boot), the loop
  // keeps retrying every kRetryMs exactly like after a power loss.
  sensorsUp = bringUp();
  if (!sensorsUp) powerLost("(none at boot)");
  lastTempCheckMs = lastTempPrintMs = millis();
  lastReadMs[0] = lastReadMs[1] = millis();
}

void loop() {
  uint32_t now = millis();
#ifdef LOOP_STATS
  uint32_t us = micros();
  if (loopLastUs != 0 && us - loopLastUs > loopMaxUs) loopMaxUs = us - loopLastUs;
  loopLastUs = us;
#endif
  pollButtons();

  if (!sensorsUp) {
    if (now - lastRetryMs >= kRetryMs) {
      lastRetryMs = now;
      tryRecover();
    }
  } else {
    bool updated = false;
    for (int i = 0; i < 2 && sensorsUp; i++) {
      // Cheap address-only probe first: it catches errors the library's last_status misses.
      int probeErr;
      TIMED(probeMaxUs, Wire.beginTransmission(kAddr[i]); probeErr = Wire.endTransmission());
      if (probeErr != 0) {
        onI2cError(i, "probe");
      } else {
        bool ready;
        TIMED(readyMaxUs, ready = tof[i].dataReady());
        if (tof[i].last_status != 0) {
          onI2cError(i, "dataReady");
        } else {
          errSinceMs[i] = 0;  // probe and register read both worked
        }
        if (ready && tof[i].last_status == 0) {
          TIMED(readMaxUs, tof[i].read(false));
          if (tof[i].last_status != 0) {
            onI2cError(i, "read");
          } else {
            errSinceMs[i] = 0;
            lastReadMs[i] = now;
            valid[i] = tof[i].ranging_data.range_status == VL53L1X::RangeValid;
            if (valid[i]) {
              meters[i] = tof[i].ranging_data.range_mm / 1000.0f;
              // duty[i] is 0 after any I2C error, so a motor restarts only from this fresh reading.
              duty[i] = nextDuty(meters[i], duty[i]);
              if (awaitFirstValid) {
                awaitFirstValid = false;
                Serial.printf("First valid reading t=%.3f %c: %.3f s after Power back, %.3f s after the first I2C error\n",
                              now / 1000.0f, sideName(i), (now - recoveredMs) / 1000.0f,
                              (now - outageStartMs) / 1000.0f);
                outageStartMs = 0;
              }
            } else {
              duty[i] = 0;  // invalid reading: motor off (policy unchanged; logged below)
              Serial.printf("INVALID t=%.3f %c\n", now / 1000.0f, sideName(i));
            }
            applyMotor(i);
            updated = true;
          }
        }
      }
      // "No answer" = I2C errors for kI2cFailMs, or no new measurement for kStaleMs.
      // An invalid RANGE (nothing in view) still counts as an answer.
      uint32_t t = millis();  // fresh: errSinceMs may have been set after `now` was taken
      if ((errSinceMs[i] != 0 && t - errSinceMs[i] >= kI2cFailMs) ||
          t - lastReadMs[i] > kStaleMs) {
        powerLost(sideName(i) == 'A' ? "A" : "B");
      }
    }
    if (updated && sensorsUp) printLine();
    // Forget a short glitch that did not become a power loss.
    if (sensorsUp && errSinceMs[0] == 0 && errSinceMs[1] == 0 && !awaitFirstValid &&
        outageStartMs != 0 && now - lastErrAnyMs > 1000) {
      outageStartMs = 0;
    }
  }

  if (now - lastTempCheckMs >= kTempCheckEveryMs) {
    lastTempCheckMs = now;
    float t = temperatureRead();
    if (!tempTripped && t >= kTripTempC) {
      tempTripped = true;
      applyMotor(0);
      applyMotor(1);
      Serial.println("Die temperature reached 70 C: motors off until restart");
    }
    if (now - lastTempPrintMs >= kTempPrintEveryMs - 500) {  // checks run every 5 s
      lastTempPrintMs = now;
      Serial.printf("T=%.1f\n", t);
#ifdef LOOP_STATS
      Serial.printf("LOOP max_ms=%.1f probe=%.1f ready=%.1f read=%.1f\n", loopMaxUs / 1000.0f,
                    probeMaxUs / 1000.0f, readyMaxUs / 1000.0f, readMaxUs / 1000.0f);
      loopMaxUs = probeMaxUs = readyMaxUs = readMaxUs = 0;
#endif
    }
  }
}
