// Hardware bench: 2x VL53L1X + dual motor driver (DRV8833-style wiring). No Wi-Fi.
// Line-based serial commands; every command ends with "DONE <cmd>". See README.md.
#include <Arduino.h>
#include <VL53L1X.h>
#include <Wire.h>
#include <esp_system.h>

#include <algorithm>

#ifndef HW_I2C_HZ
#define HW_I2C_HZ 100000
#endif

static const int kSdaPin = 5;     // D4
static const int kSclPin = 6;     // D5
static const int kXshut1Pin = 1;  // D0, ToF1 (right side)
static const int kXshut2Pin = 2;  // D1, ToF2 (left side)
static const int kMotorAPin = 4;  // D3, driver AIN1 (PWM); AIN2 is wired to GND
static const int kMotorBPin = 7;  // D8, driver BIN1 (PWM); BIN2 is wired to GND
static const uint8_t kLedcA = 4;  // same channels as the main firmware's haptics
static const uint8_t kLedcB = 5;
static const uint32_t kPwmHz = 20000;
static const uint8_t kPwmBits = 8;

static const uint8_t kAddr1 = 0x30;
static const uint8_t kAddr2 = 0x31;
static const uint32_t kBudgetUs = 33000;
static const uint32_t kPeriodMs = 66;  // inter-measurement period (design value)
static const float kAbortTempC = 70.0f;
static const uint32_t kTempEveryMs = 5000;

static VL53L1X tof[2];
static bool tofReady = false;
static bool aborted = false;
static uint32_t lastTempMs = 0;
static uint32_t i2cErrors = 0;
static esp_reset_reason_t bootReset = ESP_RST_UNKNOWN;

// ---------- helpers ----------

static const char* resetReasonName(esp_reset_reason_t r) {
  switch (r) {
    case ESP_RST_POWERON: return "POWERON";
    case ESP_RST_SW: return "SW";
    case ESP_RST_PANIC: return "PANIC";
    case ESP_RST_INT_WDT: return "INT_WDT";
    case ESP_RST_TASK_WDT: return "TASK_WDT";
    case ESP_RST_WDT: return "WDT";
    case ESP_RST_DEEPSLEEP: return "DEEPSLEEP";
    case ESP_RST_BROWNOUT: return "BROWNOUT";
    default: return "OTHER";
  }
}

// XSHUT: OUTPUT LOW = sensor off; INPUT (high-Z) = sensor on. Never drive HIGH.
static void xshutOff(int pin) {
  pinMode(pin, OUTPUT);
  digitalWrite(pin, LOW);
}
static void xshutOn(int pin) { pinMode(pin, INPUT); }

static void motorSet(int motor, int pct) {  // motor 0 = A, 1 = B
  int duty = constrain(pct, 0, 100) * 255 / 100;
  ledcWrite(motor == 0 ? kLedcA : kLedcB, duty);
}
static void motorsOff() {
  motorSet(0, 0);
  motorSet(1, 0);
}

static void tempTick(bool force = false) {
  uint32_t now = millis();
  if (!force && now - lastTempMs < kTempEveryMs) return;
  lastTempMs = now;
  float t = temperatureRead();
  Serial.printf("T t=%.1f die=%.1f\n", now / 1000.0f, t);
  if (t >= kAbortTempC && !aborted) {
    aborted = true;
    motorsOff();
    xshutOff(kXshut1Pin);
    xshutOff(kXshut2Pin);
    tofReady = false;
    Serial.printf("ABORT die temperature %.1f C >= %.1f C; motors off, ToF held in reset\n", t,
                  kAbortTempC);
  }
}

// Reads a 16-bit value from a 16-bit register address; -1 on I2C error.
static int readReg16(uint8_t addr, uint16_t reg) {
  Wire.beginTransmission(addr);
  Wire.write(static_cast<uint8_t>(reg >> 8));
  Wire.write(static_cast<uint8_t>(reg & 0xFF));
  if (Wire.endTransmission(false) != 0) return -1;
  if (Wire.requestFrom(addr, static_cast<uint8_t>(2)) != 2) return -1;
  int hi = Wire.read();
  int lo = Wire.read();
  return (hi << 8) | lo;
}

// Scans 0x08..0x77, prints each hit with its VL53L1X model ID register 0x010F.
static void scanBus() {
  int found = 0;
  for (uint8_t a = 0x08; a <= 0x77; a++) {
    Wire.beginTransmission(a);
    if (Wire.endTransmission() == 0) {
      int id = readReg16(a, 0x010F);
      Serial.printf("  found 0x%02X model[0x010F]=0x%04X\n", a, id < 0 ? 0 : id);
      found++;
    }
  }
  if (found == 0) Serial.println("  no devices");
  Serial.printf("  total=%d\n", found);
}

// Hold both ToF in reset, release ToF1 -> 0x30, release ToF2 -> 0x31, start continuous.
static bool bringUpToF() {
  tofReady = false;
  xshutOff(kXshut1Pin);
  xshutOff(kXshut2Pin);
  delay(20);
  const int pins[2] = {kXshut1Pin, kXshut2Pin};
  const uint8_t addrs[2] = {kAddr1, kAddr2};
  for (int i = 0; i < 2; i++) {
    xshutOn(pins[i]);
    delay(10);
    tof[i].setBus(&Wire);
    tof[i].setAddress(0x29);
    tof[i].setTimeout(200);
    if (!tof[i].init()) {
      Serial.printf("ERR init ToF%d failed\n", i + 1);
      return false;
    }
    tof[i].setAddress(addrs[i]);
  }
  for (int i = 0; i < 2; i++) {
    tof[i].setDistanceMode(VL53L1X::Medium);
    tof[i].setMeasurementTimingBudget(kBudgetUs);
    tof[i].startContinuous(kPeriodMs);
  }
  tofReady = true;
  return true;
}

static bool ensureToF() {
  if (aborted) return false;
  if (!tofReady && !bringUpToF()) return false;
  return true;
}

struct Sample {
  uint16_t mm;
  uint8_t status;
  float sig;
  uint32_t tUs;
};

// Non-blocking: true when a new reading was fetched for sensor i.
static bool poll(int i, Sample& s) {
  if (!tof[i].dataReady()) return false;
  tof[i].read(false);
  if (tof[i].last_status != 0) i2cErrors++;
  s.mm = tof[i].ranging_data.range_mm;
  s.status = static_cast<uint8_t>(tof[i].ranging_data.range_status);
  s.sig = tof[i].ranging_data.peak_signal_count_rate_MCPS;
  s.tUs = micros();
  return true;
}

static void stopToF() {
  if (!tofReady) return;
  tof[0].stopContinuous();
  tof[1].stopContinuous();
}

// ---------- commands ----------

static void cmdScan(int mode) {
  tofReady = false;
  xshutOff(kXshut1Pin);
  xshutOff(kXshut2Pin);
  delay(20);
  if (mode == 1) xshutOn(kXshut1Pin);
  if (mode == 2) xshutOn(kXshut2Pin);
  delay(20);
  Serial.printf("scan mode=%d (0: both off, 1: only ToF1, 2: only ToF2)\n", mode);
  scanBus();
  xshutOff(kXshut1Pin);
  xshutOff(kXshut2Pin);
}

static void cmdAddr() {
  if (!bringUpToF()) return;
  Serial.println("addresses assigned (ToF1=0x30, ToF2=0x31); scan:");
  scanBus();
}

// Prints every new reading of both sensors for `ms` milliseconds.
static void cmdRead(uint32_t ms) {
  if (!ensureToF()) return;
  uint32_t end = millis() + ms;
  while (millis() < end && !aborted) {
    for (int i = 0; i < 2; i++) {
      Sample s;
      if (poll(i, s))
        Serial.printf("S %d %u %u %.2f %lu\n", i + 1, s.mm, s.status, s.sig,
                      static_cast<unsigned long>(s.tUs));
    }
    tempTick();
  }
}

static void cmdMotor(char which, int pct, uint32_t ms) {
  int m = (which == 'A' || which == 'a') ? 0 : 1;
  Serial.printf("motor %c duty=%d%% for %lu ms\n", m == 0 ? 'A' : 'B', pct,
                static_cast<unsigned long>(ms));
  motorSet(m, pct);
  uint32_t end = millis() + ms;
  while (millis() < end) {
    tempTick();
    delay(5);
  }
  motorsOff();
}

// Both ToF + (optionally) both motors at 60% for `secs`; counts errors and invalid statuses.
static void cmdInterf(uint32_t secs, int motorsOn) {
  if (!ensureToF()) return;
  i2cErrors = 0;
  uint32_t reads[2] = {0, 0}, invalid[2] = {0, 0};
  if (motorsOn) {
    motorSet(0, 60);
    motorSet(1, 60);
  }
  uint32_t end = millis() + secs * 1000UL;
  while (millis() < end && !aborted) {
    for (int i = 0; i < 2; i++) {
      Sample s;
      if (poll(i, s)) {
        reads[i]++;
        if (s.status != 0) invalid[i]++;
      }
    }
    tempTick();
  }
  motorsOff();
  Serial.printf("interf motors=%d secs=%lu reads1=%lu invalid1=%lu reads2=%lu invalid2=%lu i2cErrors=%lu\n",
                motorsOn, static_cast<unsigned long>(secs), static_cast<unsigned long>(reads[0]),
                static_cast<unsigned long>(invalid[0]), static_cast<unsigned long>(reads[1]),
                static_cast<unsigned long>(invalid[1]), static_cast<unsigned long>(i2cErrors));
}

static const int kMaxLat = 3000;
static uint16_t latAll[2][kMaxLat];
static uint16_t latChg[2][kMaxLat];

static void printLat(const char* tag, int side, uint16_t* v, int n) {
  if (n == 0) {
    Serial.printf("lat %s side=%d n=0\n", tag, side);
    return;
  }
  std::sort(v, v + n);
  Serial.printf("lat %s side=%d n=%d min_us=%u median_us=%u max_us=%u\n", tag, side, n, v[0],
                v[n / 2], v[n - 1]);
}

// ToF1 -> motor `map1` (0=A,1=B), ToF2 -> the other. On < 2000 mm, off > 2500 mm.
// Latency: micros() after the reading is in RAM until ledcWrite() returns.
static void cmdReflex(uint32_t secs, int map1, int pct) {
  if (!ensureToF()) return;
  int nAll[2] = {0, 0}, nChg[2] = {0, 0};
  bool on[2] = {false, false};
  uint32_t end = millis() + secs * 1000UL;
  while (millis() < end && !aborted) {
    for (int i = 0; i < 2; i++) {
      Sample s;
      if (!poll(i, s) || s.status != 0) continue;
      uint32_t t0 = micros();
      bool prev = on[i];
      if (s.mm < 2000) on[i] = true;
      else if (s.mm > 2500) on[i] = false;
      motorSet(i == 0 ? map1 : 1 - map1, on[i] ? pct : 0);
      uint32_t dt = micros() - t0;
      uint16_t d = dt > 65535 ? 65535 : dt;
      if (nAll[i] < kMaxLat) latAll[i][nAll[i]++] = d;
      if (on[i] != prev && nChg[i] < kMaxLat) latChg[i][nChg[i]++] = d;
    }
    tempTick();
  }
  motorsOff();
  for (int i = 0; i < 2; i++) {
    printLat("all_valid_readings", i + 1, latAll[i], nAll[i]);
    printLat("state_changes", i + 1, latChg[i], nChg[i]);
  }
}

static void printInfo() {
  Serial.printf("HW_BENCH READY reset=%s(%d) i2c_hz=%d uptime_s=%.1f\n", resetReasonName(bootReset),
                static_cast<int>(bootReset), HW_I2C_HZ, millis() / 1000.0f);
}

static void handle(String line) {
  line.trim();
  if (line.length() == 0) return;
  char cmd[16] = {0};
  char a = 0;
  int n1 = 0, n2 = 0, n3 = 0;
  int got = sscanf(line.c_str(), "%15s %c %d %d", cmd, &a, &n1, &n2);
  String c(cmd);
  if (aborted && c != "temp" && c != "stop" && c != "info") {
    Serial.println("ERR aborted by temperature; reset the board");
  } else if (c == "scan") {
    cmdScan(got >= 2 ? a - '0' : 0);
  } else if (c == "addr") {
    cmdAddr();
  } else if (c == "read") {
    cmdRead(line.length() > 5 ? (uint32_t)atoi(line.c_str() + 5) : 2000);
  } else if (c == "motor") {  // motor A 60 500
    cmdMotor(a, n1, n2);
  } else if (c == "interf") {  // interf 60 1
    cmdInterf((uint32_t)atoi(line.c_str() + 7), line.endsWith(" 1") ? 1 : 0);
  } else if (c == "reflex") {  // reflex 60 0 100  (secs, ToF1->motor 0=A/1=B, duty %)
    sscanf(line.c_str(), "%*s %d %d %d", &n1, &n2, &n3);
    cmdReflex(n1, n2, n3);
  } else if (c == "info") {
    printInfo();
  } else if (c == "temp") {
    tempTick(true);
  } else if (c == "stop") {
    motorsOff();
    stopToF();
    tofReady = false;
  } else {
    Serial.printf("ERR unknown command: %s\n", cmd);
  }
  Serial.printf("DONE %s\n", cmd);
}

void setup() {
  Serial.begin(115200);
  delay(1500);
  xshutOff(kXshut1Pin);
  xshutOff(kXshut2Pin);
  for (int m = 0; m < 2; m++) {
    ledcSetup(m == 0 ? kLedcA : kLedcB, kPwmHz, kPwmBits);
    ledcAttachPin(m == 0 ? kMotorAPin : kMotorBPin, m == 0 ? kLedcA : kLedcB);
  }
  motorsOff();
  Wire.begin(kSdaPin, kSclPin, HW_I2C_HZ);
  bootReset = esp_reset_reason();
  printInfo();
  tempTick(true);
}

void loop() {
  static String buf;
  while (Serial.available()) {
    char ch = Serial.read();
    if (ch == '\n') {
      handle(buf);
      buf = "";
    } else if (ch != '\r') {
      buf += ch;
    }
  }
  tempTick();
  delay(2);
}
