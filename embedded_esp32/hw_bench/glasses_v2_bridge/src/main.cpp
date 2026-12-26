// EyeCon glasses_v2_bridge: protocol v2 (docs/device_protocol_v2.md) over a SoftAP WebSocket
// (ws://192.168.4.1:8765/ws) PLUS two VL53L1X ToF sensors, two coin motors and two buttons.
// Built from v2_softap_bench (network, camera, thermal) and tof_motor_simple (ToF, reflex,
// buttons). Design: docs/hardware_bench_2026-11-26.md, section "glasses_v2_bridge".
//
// Tasks (core 1): `safety` (prio 5) owns I2C, motor pins, buttons and the die sensor and never
// touches the network. `guard` (prio 6) forces both motors off if `safety` stalls > 100 ms.
// The Arduino loop (prio 1) owns the WebSocket, camera and every network send.
//
// NOT implemented on purpose: battery, flash persistence of the mode, Saver triggers, Critical
// window, light sleep (Offline-Reflex only switches the SoftAP and camera off).
// The AP password comes from bench_secrets.h (git-ignored); neither it nor the SSID is printed.
#include <Arduino.h>
#include <VL53L1X.h>
#include <WebSocketsServer.h>
#include <WiFi.h>
#include <Wire.h>
#include <esp_camera.h>
#include <esp_mac.h>
#include <esp_wifi.h>
#include <freertos/FreeRTOS.h>
#include <freertos/queue.h>
#include <freertos/task.h>
#include <math.h>

#include "button_logic.h"
#include "offline_policy.h"
#include "thermal_policy.h"
#include "tof_mode.h"

#if __has_include("bench_secrets.h")
#include "bench_secrets.h"
#else
#error "Copy src/bench_secrets.example.h to src/bench_secrets.h and set your own bench password."
#endif

// An SOS hold (kHoldMs) sends SOS_EVENT only when this is 1. Bench default is 1 now; the phone app answers
// with a dry-run SOS_ACK (developer switch), so no real call starts. Build with
// -DSEND_SOS_EVENT=0 to disable.
#ifndef SEND_SOS_EVENT
#define SEND_SOS_EVENT 1
#endif
// TEMPORARY wiring diagnostic: prints the raw level of GPIO9 (button 1) and GPIO8 (button 2) every
// 0.1 s, only on change. H = released (INPUT_PULLUP), L = pressed. Set to 0 after the diagnosis.
#ifndef BTN_DIAG
#define BTN_DIAG 0
#endif
// Safety-availability diagnostics (OFF by default; -DSAFETY_DIAG=1): micros() per I2C call in
// tryRecover()/bringUp()/sensorsStep(), SDA/SCL levels during recovery, serial command `cyc`.
#ifndef SAFETY_DIAG
#define SAFETY_DIAG 0
#endif
#ifndef CAM_HMIRROR
#define CAM_HMIRROR 0
#endif
#ifndef CAM_VFLIP
#define CAM_VFLIP 0
#endif

namespace {

// ===== Protocol constants (v2) =====
constexpr uint8_t kProto = 2, kMinCompat = 2;
// caps: bit0 camera, bit1 tofLeft, bit2 tofRight, bit4 buttons (no battery: bit3 stays 0)
constexpr uint16_t kCaps = 0x01 | 0x02 | 0x04 | 0x10;
constexpr char kFirmware[] = "eyecon-glasses-v2-bridge-0.1";
constexpr uint8_t kTHello = 0x01, kTTof = 0x02, kTFrame = 0x03, kTStatus = 0x04, kTModeState = 0x05,
                  kTButton = 0x06, kTSos = 0x07, kTStreamState = 0x08;
constexpr uint8_t kTHelloAck = 0x80, kTHaptic = 0x81, kTCapture = 0x82, kTFrameDone = 0x83,
                  kTModeSet = 0x84, kTStreamCtl = 0x85, kTSosAck = 0x86;
constexpr uint16_t kCloseNormal = 1000, kCloseGoingAway = 1001, kCloseMismatch = 4001;
// TOF `side` and BUTTON_EVENT `button`: 0 left, 1 right. TOF `status`: 0 valid, 1 outOfRange, 2 invalid.
constexpr uint8_t kLeft = 0, kRight = 1;
constexpr uint8_t kTofValid = 0, kTofOutOfRange = 1, kTofInvalid = 2;
constexpr uint16_t kNoDistance = 0xFFFF;

// ===== Side mapping (as the wearer sees it): the ONLY place to change it =====
// Index 0 = "A", index 1 = "B". ToF and motor sides were checked on the bench on 2026-12-07
// with labelled parts (A = right, B = left); mounting them the other way round breaks it.
// The button sides were NOT checked. The app's developer screen assumes the same ToF sides.
constexpr uint8_t kSideOfTof[2] = {kRight, kLeft};     // ToF A, ToF B
constexpr uint8_t kSideOfMotor[2] = {kRight, kLeft};   // Motor A, Motor B
constexpr uint8_t kSideOfButton[2] = {kLeft, kRight};  // Button 1 (D10), Button 2 (D9)
// Reflex pairs sensor i with motor i (A with A, B with B), whatever the sides above say.

// ===== Network =====
constexpr uint16_t kPort = 8765;
constexpr uint8_t kChannel = 6;
constexpr uint32_t kHelloAckTimeoutMs = 3000, kPingMs = 5000, kIdleMs = 12000, kStatusMs = 5000,
                   kStatMs = 10000;
constexpr uint32_t kTofSendMs = 100;  // spec Q15: each side every 100 ms

// ===== Camera (same as v2_softap_bench) =====
constexpr int kQualityDefault = 12;
constexpr int kDiscardOnCapture = 3;
// One UXGA JPEG (1600x1200): the camera driver itself allows width * height / 5 = 375 KB.
constexpr size_t kTxBytes = 21 + 400 * 1024;

// ===== Pins =====
constexpr int kSdaPin = 5, kSclPin = 6;           // D4, D5
constexpr int kXshut[2] = {1, 2};                  // D0 (A), D1 (B): OUTPUT LOW = off, INPUT = on
constexpr int kMotorPin[2] = {4, 7};               // D3 AIN1 (A), D8 BIN1 (B); IN2 wired to GND
constexpr int kButtonPin[2] = {9, 8};              // D10 (1), D9 (2); INPUT_PULLUP, pressed = LOW
constexpr uint8_t kLedc[2] = {4, 5};
constexpr uint32_t kPwmHz = 20000;
constexpr uint8_t kPwmBits = 10;                   // 100 percent = 1023/1023 (always high)
constexpr uint32_t kPwmMax = (1u << kPwmBits) - 1;

// ===== ToF and reflex (all numbers named; same as tof_motor_simple) =====
constexpr uint32_t kI2cHz = 100000;
constexpr uint16_t kWireTimeoutMs = 20;
constexpr uint16_t kSensorTimeoutMs = 50;
constexpr uint8_t kAddr[2] = {0x30, 0x31};
constexpr uint32_t kBudgetUs = 33000;
constexpr uint32_t kPeriodMs = 66;
constexpr uint32_t kStaleMs = 500;      // no new measurement for this long = not answering
constexpr uint32_t kI2cFailMs = 100;    // I2C errors lasting this long = power loss
constexpr uint32_t kRetryMs = 1000;     // recovery backoff
constexpr uint32_t kI2cLogEveryMs = 100;
// Automatic distance mode (thresholds in tof_mode.h). While a sensor restarts in its new mode its
// motor keeps the last duty, but no longer than this. NOT CALIBRATED.
constexpr uint32_t kSwitchHoldMs = 200;
constexpr uint32_t kTofCalMs = 1000;  // [tofcal] line period
constexpr int kDutyMin = 40, kDutyMax = 100;  // percent
constexpr float kDFar = 2.0f, kDNear = 0.2f, kDOff = 2.5f;  // m
constexpr int kDutyStepMin = 2;                // rewrite duty only when it moves this much
constexpr float kTripTempC = 70.0f;            // hard stop of both motors, latched until restart
constexpr uint32_t kDieSampleMs = 1000;
constexpr uint32_t kStallMs = 100;             // guard: safety task silent this long = motors off
constexpr uint32_t kGuardPeriodMs = 10;
constexpr uint32_t kSafetyPeriodMs = 5;

// ===== Buttons (debounce from the brief; the tap numbers are firmware choices, not in the spec) =====
constexpr uint32_t kDebounceMs = 30;
constexpr uint32_t kTapMaxMs = 500;     // a press longer than this is not a tap
constexpr uint32_t kMultiTapMs = 400;   // gap that closes a tap sequence
constexpr uint32_t kHoldMs = 3000;      // SOS hold time (SRS said 5 s; see docs/srs_v1_1_notes.md)
constexpr uint8_t kGestureHold = buttons::kHold;  // internal: not a BUTTON_EVENT gesture
constexpr uint32_t kButtonPeriodMs = 5;  // button task sampling period
// Button task: core 1, above the safety task (5) and level with guard (6), so a blocked I2C call
// in the safety task can no longer delay button sampling. It never touches I2C.
constexpr UBaseType_t kButtonTaskPrio = 6;

// ===== SOS (spec §2.1 SOS_EVENT, §7.6 Q6/Q10) =====
constexpr uint32_t kSosRetryMs = 1000;        // SOS_EVENT repeated every 1 s until SOS_ACK
constexpr uint8_t kSosMaxAttempts = 10;       // budget per connection
constexpr uint32_t kSosCapMs = 60000;         // overall cap from the completed hold (kHoldMs)
constexpr uint32_t kSosNoPhoneWaitMs = 5000;  // no connection at hold completion: wait this long
// SOS started after the glasses slept and before the phone is back (team decision, differs from
// Q6): the phone needs time to find the AP again. The cap leaves the 10 attempts after that wait.
constexpr uint32_t kSosWokeWaitMs = 60000;
constexpr uint32_t kSosWokeCapMs = kSosWokeWaitMs + kSosMaxAttempts * kSosRetryMs;
constexpr uint32_t kSosWaitPulseEveryMs = 3000;  // while no phone is there
// Internal haptic patterns, not the ones on the wire (0..3).
constexpr uint8_t kPatternSosWait = 4;           // three short ticks
constexpr uint16_t kSosWaitPulseMs = 320;
constexpr uint8_t kRadioHapticLevel = 160;       // Wi-Fi off: one pulse; Wi-Fi on: two
// SOS_ACK outcome haptics: the spec says "a distinct pattern per outcome" but does not define
// them. These are FIRMWARE CHOICES (open question), played on both motors; reflex still wins.
constexpr uint8_t kSosAckPlaced[3] = {3, 255, 0};   // outcome 0: continuous
constexpr uint16_t kSosAckPlacedMs = 600;
constexpr uint16_t kSosAckAwaitMs = 400;            // outcome 1: doublePulse
constexpr uint16_t kSosAckFailedMs = 1200;          // outcome 2 and every give-up: rapid

// Exposes the library's protected close-with-code call (needed for 1001 / 4001).
class Server : public WebSocketsServer {
 public:
  using WebSocketsServer::WebSocketsServer;
  void closeWith(uint8_t num, uint16_t code) {
    if (num < WEBSOCKETS_SERVER_CLIENT_MAX && clientIsConnected(&_clients[num])) {
      WebSockets::clientDisconnect(&_clients[num], code);
    }
  }
};

Server ws(kPort);
char ssid[16];
uint8_t* tx = nullptr;

// ===== Shared between tasks =====
portMUX_TYPE mux = portMUX_INITIALIZER_UNLOCKED;
struct TofSample { uint8_t status; uint16_t mm; uint32_t atMs; };
TofSample sample[2] = {{kTofInvalid, kNoDistance, 0}, {kTofInvalid, kNoDistance, 0}};  // guarded by mux
struct Haptic { bool active; uint8_t pattern, intensity; uint16_t durationMs; uint32_t startMs; };
Haptic haptic[2] = {};  // guarded by mux
struct BtnEvt { uint8_t button, gesture; uint32_t atMs; };
QueueHandle_t btnQueue = nullptr;
volatile uint32_t beatMs = 0;       // safety task heartbeat
volatile bool stalled = false;      // set by guard, handled by safety
volatile bool sensorsUp = false;
volatile bool tripped = false;      // 70 C latch
volatile uint32_t nPress = 0;       // debounced press-downs (button task)
volatile bool buttonHeld = false;   // button task
volatile bool radioAsleep = false;  // loop task: Offline-Reflex, SoftAP off
volatile float dieC = NAN;          // published by safety only (single temperature reader)
volatile uint32_t dieAtMs = 0;
volatile uint32_t sensorAnswerMs[2] = {0, 0};  // last time sensor i answered I2C (STATUS ok flags)
volatile uint32_t sCycleMaxUs = 0, nStall = 0, nI2cErr = 0;
// Last reading of each sensor for the [tofcal] line (safety writes, loop prints). Guarded by mux.
struct TofCal {
  uint8_t mode, rangeStatus;
  bool probing;
  uint16_t mm, switches, gapMs, i2cMs;  // gapMs/i2cMs: last mode switch
  float ambientMcps, spads, ambientPerSpad;  // MCPS total, SPAD count, kcps per SPAD
};
TofCal cal[2] = {};
// User-selected mode: 0 Home, 1 Saver, 2 Full. Written by the loop task, read by the safety task.
// RAM only (spec Q8 flash persistence not done), so every boot starts in Saver: warnings on.
constexpr uint8_t kModeHome = 0, kModeSaver = 1;
volatile uint8_t userMode = kModeSaver;
// Home = no obstacle warning: no reflex, no TOF messages, no distances in FRAME. Gated on the
// USER mode on purpose, never on an effective mode a (future) battery override may force.
inline bool obstacleWarningOn() { return userMode != kModeHome; }

// ===== Session (loop task only) =====
int8_t client = -1;
bool handshaken = false, everConnected = false;
uint32_t connectedAt = 0, lastRx = 0, lastPing = 0, lastStatus = 0, lastStat = 0, lastTofSend = 0;
uint8_t streamFps = 10, streamQuality = kQualityDefault;
bool streamPaused = false;
uint32_t seq = 0, nextStreamAt = 0, framesDropped = 0;
uint32_t nCapture = 0, nCaptureFail = 0, nStream = 0, nFrameDone = 0, nHaptic = 0, nUnknown = 0;
uint32_t nTofSent = 0, nBtnSent = 0, loopMaxUs = 0;
// SOS state (loop task only)
bool sosActive = false, sosSentOnce = false;
bool sosAfterSleep = false;
uint32_t sosPulseAtMs = 0;
// Offline-Reflex (loop task only)
offline::State radio;
bool apConfigured = false;   // the AP started at boot; without it there is nothing to switch
bool apUp = false;
bool wokeNoPhoneYet = false; // woken from sleep and no handshake since
uint32_t sosHoldAtMs = 0, sosLastTxMs = 0, nSosTx = 0, nSosAck = 0;
uint8_t sosAttempt = 0;  // attempts sent on the CURRENT connection
framesize_t curSize = FRAMESIZE_VGA;
int curQuality = kQualityDefault;
uint16_t curW = 640, curH = 480;
thermal::State therm = {thermal::kNormal, 0};
int tempHist[3] = {0, 0, 0};
uint8_t tempSamples = 0;
int chipTempC = 0;
bool cameraOn = false;
bool curHMirror = CAM_HMIRROR != 0, curVFlip = CAM_VFLIP != 0;
volatile bool apJoined = false, apLeft = false;

void put16(uint8_t* p, uint16_t v) { p[0] = v; p[1] = v >> 8; }
void put32(uint8_t* p, uint32_t v) { put16(p, v); put16(p + 2, v >> 16); }
uint16_t get16(const uint8_t* p) { return p[0] | (p[1] << 8); }

// ============================================================================================
// Safety task: ToF, reflex, buttons, motors, die temperature. Owns I2C and the motor pins.
// ============================================================================================
VL53L1X tof[2];
int duty[2] = {0, 0};  // reflex duty percent, 0 = off (safety task only)
bool valid[2] = {false, false};
float meters[2] = {0, 0};
uint32_t lastReadMs[2] = {0, 0}, errSinceMs[2] = {0, 0}, errLoggedMs[2] = {0, 0};
uint32_t outageStartMs = 0, lastErrAnyMs = 0, lossMs = 0, lastRetryMs = 0, recoveredMs = 0;
bool awaitFirstValid = false;
uint32_t lastPwm[2] = {0xFFFFFFFF, 0xFFFFFFFF};
uint32_t lastDieMs = 0;
tofmode::State distMode[2];
uint32_t switchAtMs[2] = {0, 0};  // != 0: restarted in a new mode, no usable reading yet
bool dropFirst[2] = {false, false};
uint16_t nSwitch[2] = {0, 0}, lastGapMs[2] = {0, 0}, lastSwitchI2cMs[2] = {0, 0};

inline void beat() { beatMs = millis(); }
char sideName(int i) { return i == 0 ? 'A' : 'B'; }

void publish(int i, uint8_t status, uint16_t mm) {
  portENTER_CRITICAL(&mux);
  sample[i] = {status, mm, millis()};
  portEXIT_CRITICAL(&mux);
}

// v1 pattern timings (embedded_esp32/src/haptics.cpp).
bool patternOn(uint8_t pattern, uint32_t t) {
  switch (pattern) {
    case 0: return t < 150;                                     // pulse
    case 1: return t < 100 || (t >= 180 && t < 280);            // doublePulse
    case 2: return (t % 120) < 60;                              // rapid
    case 3: return true;                                        // continuous
    case kPatternSosWait: return t < 60 || (t >= 120 && t < 180) || (t >= 240 && t < 300);
    default: return false;
  }
}

// Motor i PWM value now. Reflex wins; HAPTIC only fills in where the reflex is off. Anything
// unsafe (70 C latch, stall, sensors down, an I2C error run) forces 0.
uint32_t wantedPwm(int i, uint32_t now) {
  if (tripped || stalled || !sensorsUp || errSinceMs[0] != 0 || errSinceMs[1] != 0) return 0;
  if (duty[i] > 0) return ((uint32_t)duty[i] * kPwmMax + 50) / 100;
  Haptic h;
  portENTER_CRITICAL(&mux);
  h = haptic[i];
  portEXIT_CRITICAL(&mux);
  if (!h.active) return 0;
  const uint32_t t = now - h.startMs;
  if (t >= h.durationMs) {
    portENTER_CRITICAL(&mux);
    haptic[i].active = false;
    portEXIT_CRITICAL(&mux);
    return 0;
  }
  return patternOn(h.pattern, t) ? ((uint32_t)h.intensity * kPwmMax + 127) / 255 : 0;
}

void applyMotors(uint32_t now) {
  for (int i = 0; i < 2; i++) {
    const uint32_t v = wantedPwm(i, now);
    if (v != lastPwm[i]) {
      lastPwm[i] = v;
      ledcWrite(kLedc[i], v);
    }
  }
}

// Both motors to 0 right now and the reflex state forgotten: a motor restarts only from a fresh
// valid reading of its own side.
void haltMotors() {
  for (int i = 0; i < 2; i++) {
    duty[i] = 0;
    valid[i] = false;
    lastPwm[i] = 0;
    ledcWrite(kLedc[i], 0);
  }
}

int nextDuty(float d, int cur) {
  if (d > kDOff) return 0;
  if (d >= kDFar) return cur > 0 ? kDutyMin : 0;  // keep state; an "on" motor drops to the minimum
  int target = kDutyMax;
  if (d > kDNear) {
    target = (int)lroundf(kDutyMin + (kDutyMax - kDutyMin) * (kDFar - d) / (kDFar - kDNear));
  }
  if (cur == 0) return target;
  return abs(target - cur) >= kDutyStepMin ? target : cur;
}

void onI2cError(int i, const char* what) {
  const uint32_t now = millis();
  nI2cErr = nI2cErr + 1;
  if (errSinceMs[i] == 0) {
    errSinceMs[i] = now;
    haltMotors();  // FIRST error: both motor pins LOW at once
  }
  if (outageStartMs == 0) outageStartMs = now;
  lastErrAnyMs = now;
  if (errLoggedMs[i] == 0 || now - errLoggedMs[i] >= kI2cLogEveryMs) {
    errLoggedMs[i] = now;
    Serial.printf("[i2c] t=%.3f %c %s\n", now / 1000.0f, sideName(i), what);
  }
}

#if SAFETY_DIAG
// ----- Safety-availability diagnostics (SAFETY_DIAG=1 only): where does the safety task block? -----
constexpr uint32_t kDiagSlowUs = 5000;  // a single I2C call slower than this is printed at once
uint32_t dMaxUs[2][3] = {};             // per sensor: probe, dataReady, read (since the last `cyc`)
uint32_t dCycleLifeMaxUs = 0;           // safety cycle max since boot (the [stat] value resets each 10 s)
const char* const kDiagCall[3] = {"probe", "dataReady", "read"};

void diagCall(int i, int call, uint32_t us) {
  if (us > dMaxUs[i][call]) dMaxUs[i][call] = us;
  if (us > kDiagSlowUs) Serial.printf("[diag] slow %c %s %lu us\n", sideName(i), kDiagCall[call], (unsigned long)us);
}

// bringUp() timings, printed by its caller.
struct DiagBringUp {
  uint32_t initUs[2], addrUs[2], cfgUs[2];
  int8_t failedAt;  // sensor index whose init() failed, -1 = none
} dbu;

void diagPrintBringUp(const char* when) {
  Serial.printf("[diag] bringUp(%s) init A=%lu B=%lu us, setAddress A=%lu B=%lu us, config A=%lu B=%lu us, failedAt=%d\n",
                when, (unsigned long)dbu.initUs[0], (unsigned long)dbu.initUs[1], (unsigned long)dbu.addrUs[0],
                (unsigned long)dbu.addrUs[1], (unsigned long)dbu.cfgUs[0], (unsigned long)dbu.cfgUs[1], dbu.failedAt);
}

// Serial `cyc`: safety cycle maxima and the per-call maxima, then resets the per-call maxima.
void diagPrintCycle() {
  Serial.printf("[diag] cyc safetyCycleMax(window)=%.1f ms lifetime=%.1f ms stalls=%lu\n", sCycleMaxUs / 1000.0f,
                dCycleLifeMaxUs / 1000.0f, (unsigned long)nStall);
  for (int i = 0; i < 2; i++) {
    Serial.printf("[diag] cyc %c max probe=%lu dataReady=%lu read=%lu us\n", sideName(i), (unsigned long)dMaxUs[i][0],
                  (unsigned long)dMaxUs[i][1], (unsigned long)dMaxUs[i][2]);
    dMaxUs[i][0] = dMaxUs[i][1] = dMaxUs[i][2] = 0;
  }
}
#endif

bool probe(uint8_t addr) {
  Wire.beginTransmission(addr);
  return Wire.endTransmission() == 0;
}

bool bringUp() {
  for (int i = 0; i < 2; i++) {
    pinMode(kXshut[i], OUTPUT);
    digitalWrite(kXshut[i], LOW);
  }
  delay(20);
#if SAFETY_DIAG
  dbu = {};
  dbu.failedAt = -1;
#endif
  for (int i = 0; i < 2; i++) {
    pinMode(kXshut[i], INPUT);  // never drive HIGH
    delay(10);
    tof[i].setBus(&Wire);
    tof[i].setAddress(0x29);
    tof[i].setTimeout(kSensorTimeoutMs);
#if SAFETY_DIAG
    uint32_t d0 = micros();
    const bool ok = tof[i].init();
    dbu.initUs[i] = micros() - d0;
    if (!ok) { dbu.failedAt = (int8_t)i; return false; }
    d0 = micros();
    tof[i].setAddress(kAddr[i]);
    dbu.addrUs[i] = micros() - d0;
#else
    if (!tof[i].init()) return false;
    tof[i].setAddress(kAddr[i]);
#endif
    beat();
  }
  for (int i = 0; i < 2; i++) {
#if SAFETY_DIAG
    const uint32_t d0 = micros();
#endif
    tof[i].setDistanceMode(VL53L1X::Medium);
    tof[i].setMeasurementTimingBudget(kBudgetUs);
    tof[i].startContinuous(kPeriodMs);
    tofmode::reset(distMode[i], millis());
    switchAtMs[i] = 0;
    dropFirst[i] = false;
#if SAFETY_DIAG
    dbu.cfgUs[i] = micros() - d0;
#endif
    beat();
  }
  Serial.printf("[tof] A at 0x%02X: %s, B at 0x%02X: %s\n", kAddr[0], probe(kAddr[0]) ? "ACK" : "NO ACK",
                kAddr[1], probe(kAddr[1]) ? "ACK" : "NO ACK");
  return true;
}

// Rail cut or a sensor stopped answering: motors off with the pins held LOW (never HIGH while
// the rail may be off), XSHUT held LOW.
void powerLost(const char* which) {
  haltMotors();
  for (int i = 0; i < 2; i++) errSinceMs[i] = 0;
  for (int i = 0; i < 2; i++) {
    ledcDetachPin(kMotorPin[i]);
    pinMode(kMotorPin[i], OUTPUT);
    digitalWrite(kMotorPin[i], LOW);
    pinMode(kXshut[i], OUTPUT);
    digitalWrite(kXshut[i], LOW);
    publish(i, kTofInvalid, kNoDistance);
  }
  sensorsUp = false;
  const uint32_t now = millis();
  lossMs = lastRetryMs = now;
  if (outageStartMs == 0) outageStartMs = now;
  Serial.printf("[tof] power loss t=%.3f: sensor %s stopped answering, %.3f s after the first I2C error, motors off\n",
                now / 1000.0f, which, (now - outageStartMs) / 1000.0f);
}

void tryRecover() {
#if SAFETY_DIAG
  // Read while the I2C driver still owns the pins (its internal pull-ups on): L = something holds
  // the line low (stuck sensor, unpowered chip clamping it); H = line released.
  const int sda = digitalRead(kSdaPin), scl = digitalRead(kSclPin);
  uint32_t d0 = micros();
  Wire.end();
  const uint32_t endUs = micros() - d0;
  d0 = micros();
  Wire.begin(kSdaPin, kSclPin, kI2cHz);
  Wire.setTimeOut(kWireTimeoutMs);
  const uint32_t beginUs = micros() - d0;
  d0 = micros();
  const bool up = bringUp();
  const uint32_t upUs = micros() - d0;
  Serial.printf("[diag] recover t=%.3f SDA=%c SCL=%c Wire.end=%lu us Wire.begin=%lu us bringUp=%lu us ok=%d\n",
                millis() / 1000.0f, sda ? 'H' : 'L', scl ? 'H' : 'L', (unsigned long)endUs, (unsigned long)beginUs,
                (unsigned long)upUs, up ? 1 : 0);
  diagPrintBringUp("recover");
#else
  Wire.end();
  Wire.begin(kSdaPin, kSclPin, kI2cHz);
  Wire.setTimeOut(kWireTimeoutMs);
  const bool up = bringUp();
#endif
  if (!up) return;
  for (int i = 0; i < 2; i++) {
    ledcAttachPin(kMotorPin[i], kLedc[i]);
    ledcWrite(kLedc[i], 0);
    lastPwm[i] = 0;
  }
  const uint32_t now = millis();
  lastReadMs[0] = lastReadMs[1] = now;
  errSinceMs[0] = errSinceMs[1] = 0;
  errLoggedMs[0] = errLoggedMs[1] = 0;
  sensorsUp = true;
  recoveredMs = now;
  awaitFirstValid = true;
  Serial.printf("[tof] power back t=%.3f: both sensors re-addressed %.3f s after the loss line\n", now / 1000.0f,
                (now - lossMs) / 1000.0f);
}

uint8_t tofStatusOf(VL53L1X::RangeStatus s) {
  if (s == VL53L1X::RangeValid) return kTofValid;
  if (s == VL53L1X::OutOfBoundsFail || s == VL53L1X::SignalFail) return kTofOutOfRange;
  return kTofInvalid;
}

// Restarts sensor i in another distance mode. Register writes only (no delay, no blocking read).
// duty[i] is left alone: the motor holds its state until the first usable reading, or until
// kSwitchHoldMs. Any I2C error re-initialises both sensors, so none keeps a half-written mode.
void switchMode(int i, tofmode::Mode m, bool log) {
  const uint32_t t0 = millis();
  beat();
  tof[i].stopContinuous();
  bool ok = tof[i].last_status == 0;
  beat();
  ok = tof[i].setDistanceMode(m == tofmode::kShort ? VL53L1X::Short : VL53L1X::Medium) && ok;
  ok = tof[i].last_status == 0 && ok;
  beat();
  tof[i].startContinuous(kPeriodMs);
  ok = tof[i].last_status == 0 && ok;
  beat();
  if (!ok) {
    onI2cError(i, "mode switch");
    powerLost(i == 0 ? "A" : "B");
    return;
  }
  const uint32_t now = millis();
  switchAtMs[i] = now ? now : 1;
  dropFirst[i] = true;
  lastReadMs[i] = now;
  lastSwitchI2cMs[i] = (uint16_t)(now - t0);
  nSwitch[i]++;
  if (log) {
    Serial.printf("[tofmode] %c -> %s (i2c %u ms)\n", sideName(i), m == tofmode::kShort ? "Short" : "Medium",
                  (unsigned)lastSwitchI2cMs[i]);
  }
}

// Ambient light of the reading just taken, for the mode decision and the [tofcal] line. Returns
// kcps per enabled SPAD, or -1 if unknown.
float noteReading(int i) {
  const float mcps = tof[i].ranging_data.ambient_count_rate_MCPS;
  const uint16_t raw = tof[i].readReg16Bit(VL53L1X::RESULT__DSS_ACTUAL_EFFECTIVE_SPADS_SD0);  // 8.8 fixed
  if (tof[i].last_status != 0) {
    onI2cError(i, "spads");
    return -1.0f;
  }
  const float spads = raw / 256.0f;
  const float perSpad = spads > 0 ? mcps * 1000.0f / spads : -1.0f;
  portENTER_CRITICAL(&mux);
  cal[i] = {(uint8_t)distMode[i].mode, (uint8_t)tof[i].ranging_data.range_status, distMode[i].probing,
            tof[i].ranging_data.range_mm, nSwitch[i], lastGapMs[i], lastSwitchI2cMs[i], mcps, spads, perSpad};
  portEXIT_CRITICAL(&mux);
  return perSpad;
}

void sensorsStep() {
  bool any = false;
  int switchSensor = -1;  // at most one mode switch per cycle
  tofmode::Mode switchTo = tofmode::kMedium;
  bool switchLog = false;
  for (int i = 0; i < 2 && sensorsUp; i++) {
#if SAFETY_DIAG
    uint32_t d0 = micros();
#endif
    const int probeErr = (Wire.beginTransmission(kAddr[i]), Wire.endTransmission());
#if SAFETY_DIAG
    diagCall(i, 0, micros() - d0);
#endif
    beat();
    if (probeErr != 0) {
      onI2cError(i, "probe");
    } else {
      sensorAnswerMs[i] = millis();
#if SAFETY_DIAG
      d0 = micros();
#endif
      const bool ready = tof[i].dataReady();
#if SAFETY_DIAG
      diagCall(i, 1, micros() - d0);
#endif
      beat();
      if (tof[i].last_status != 0) {
        onI2cError(i, "dataReady");
      } else {
        errSinceMs[i] = 0;
      }
      if (ready && tof[i].last_status == 0) {
#if SAFETY_DIAG
        d0 = micros();
#endif
        tof[i].read(false);
#if SAFETY_DIAG
        diagCall(i, 2, micros() - d0);
#endif
        beat();
        if (tof[i].last_status != 0) {
          onI2cError(i, "read");
        } else if (dropFirst[i] || (switchAtMs[i] != 0 && tof[i].ranging_data.range_status ==
                                                              VL53L1X::RangeValidNoWrapCheckFail)) {
          // The first result after a restart has no wrap check: it reads as "invalid" even with an
          // obstacle there. Ignore it, so a mode switch never looks like "path clear".
          errSinceMs[i] = 0;
          dropFirst[i] = false;
          lastReadMs[i] = millis();
        } else {
          errSinceMs[i] = 0;
          const uint32_t now = millis();
          lastReadMs[i] = now;
          if (switchAtMs[i] != 0) {
            lastGapMs[i] = (uint16_t)(now - switchAtMs[i]);
            switchAtMs[i] = 0;
          }
          const uint8_t st = tofStatusOf(tof[i].ranging_data.range_status);
          valid[i] = st == kTofValid;
          if (valid[i]) {
            meters[i] = tof[i].ranging_data.range_mm / 1000.0f;
            duty[i] = nextDuty(meters[i], duty[i]);
            publish(i, kTofValid, (uint16_t)tof[i].ranging_data.range_mm);
            if (awaitFirstValid) {
              awaitFirstValid = false;
              Serial.printf("[tof] first valid reading t=%.3f %c: %.3f s after power back\n", now / 1000.0f,
                            sideName(i), (now - recoveredMs) / 1000.0f);
              outageStartMs = 0;
            }
          } else {
            duty[i] = 0;  // not a valid range: motor off
            publish(i, st, kNoDistance);
          }
          const float ambient = noteReading(i);
          const tofmode::State before = distMode[i];
          const tofmode::Mode next = tofmode::step(distMode[i], st == kTofValid, ambient, now);
          if (before.probing && !distMode[i].probing && next == tofmode::kMedium) {
            Serial.printf("[tofmode] %c stays Medium (the probe saw something or it is dim)\n", sideName(i));
          }
          if (next != before.mode) {
            if (switchSensor < 0) {
              switchSensor = i;
              switchTo = next;
              // Probes come every 2 s in sunlight: only real mode changes are printed.
              switchLog = !distMode[i].probing && !before.probing;
            } else {
              distMode[i] = before;  // the other sensor switches this cycle; decide again next time
            }
          }
          any = true;
        }
      }
    }
    // No usable reading soon enough after a switch: stop holding, motor off, sample invalid.
    if (switchAtMs[i] != 0 && millis() - switchAtMs[i] > kSwitchHoldMs && (duty[i] > 0 || valid[i])) {
      duty[i] = 0;
      valid[i] = false;
      publish(i, kTofInvalid, kNoDistance);
    }
    const uint32_t t = millis();
    if ((errSinceMs[i] != 0 && t - errSinceMs[i] >= kI2cFailMs) || t - lastReadMs[i] > kStaleMs) {
      powerLost(i == 0 ? "A" : "B");
    }
  }
  (void)any;
  if (switchSensor >= 0 && sensorsUp) switchMode(switchSensor, switchTo, switchLog);
  if (sensorsUp && errSinceMs[0] == 0 && errSinceMs[1] == 0 && !awaitFirstValid && outageStartMs != 0 &&
      millis() - lastErrAnyMs > 1000) {
    outageStartMs = 0;
  }
}

// ----- Buttons: sampled in their own task (spec §5), never in the safety task, so a blocked I2C
// call cannot delay them. Events go to the loop task through the same queue as before. -----
buttons::State btn[2];
constexpr buttons::Timing kButtonTiming = {kDebounceMs, kTapMaxMs, kMultiTapMs, kHoldMs};

void emit(int i, uint8_t gesture) {
  BtnEvt e = {(uint8_t)i, gesture, millis()};
  xQueueSend(btnQueue, &e, 0);  // never blocks; a full queue drops the event
}

void pollButtons() {
  const uint32_t now = millis();
  for (int i = 0; i < 2; i++) {
    const bool was = btn[i].stable;
    const uint8_t g = buttons::step(btn[i], digitalRead(kButtonPin[i]) == LOW, now, kButtonTiming);
    if (!was && btn[i].stable) {
      nPress = nPress + 1;
      if (radioAsleep) buttons::mute(btn[i]);  // this press only wakes (a hold still counts)
    }
    if (g != buttons::kNone) emit(i, g);
  }
  buttonHeld = btn[0].stable || btn[1].stable;
}

void dieTick() {
  const uint32_t now = millis();
  if (now - lastDieMs < kDieSampleMs) return;
  lastDieMs = now;
  const float t = temperatureRead();
  dieC = t;
  dieAtMs = now ? now : 1;
  if (!tripped && t >= kTripTempC) {
    tripped = true;
    haltMotors();
    Serial.printf("[safety] die temperature %.1f C reached %.0f C: both motors off until restart\n", t, kTripTempC);
  }
}

#if BTN_DIAG
void btnDiagTick() {
  static uint32_t last = 0;
  static int prev9 = -1, prev8 = -1;
  const uint32_t now = millis();
  if (now - last < 100) return;
  last = now;
  const int a = digitalRead(kButtonPin[0]), b = digitalRead(kButtonPin[1]);
  if (a != prev9 || b != prev8) {
    prev9 = a; prev8 = b;
    Serial.printf("[diag] t=%.1f GPIO9(button1)=%c GPIO8(button2)=%c\n", now / 1000.0f, a ? 'H' : 'L', b ? 'H' : 'L');
  }
}
#endif

void safetyTask(void*) {
  beat();
  Wire.begin(kSdaPin, kSclPin, kI2cHz);
  Wire.setTimeOut(kWireTimeoutMs);
  sensorsUp = bringUp();
#if SAFETY_DIAG
  diagPrintBringUp("boot");
#endif
  if (!sensorsUp) powerLost("(none at boot)");
  lastReadMs[0] = lastReadMs[1] = millis();
  lastDieMs = 0;
  bool warningWasOn = true;
  for (;;) {
    const uint32_t t0 = micros();
    beat();
    if (stalled) {
      stalled = false;
      nStall = nStall + 1;
      haltMotors();
      Serial.printf("[safety] stall guard fired (an I2C call blocked > %lu ms): motors were forced off\n",
                    (unsigned long)kStallMs);
    }
    dieTick();
    if (!sensorsUp) {
      if (millis() - lastRetryMs >= kRetryMs) {
        lastRetryMs = millis();
        tryRecover();
      }
    } else {
      sensorsStep();
    }
    // Home: the sensors are still read (health, instant return to warning) but the reflex is
    // dropped before it reaches the motors. HAPTIC commands (SOS, phone) still play.
    const bool warningOn = obstacleWarningOn();
    if (!warningOn) duty[0] = duty[1] = 0;
    if (warningOn != warningWasOn) {
      warningWasOn = warningOn;
      Serial.printf("[safety] obstacle warning %s\n", warningOn ? "ON" : "OFF (Home mode)");
    }
    applyMotors(millis());
    const uint32_t us = micros() - t0;
    if (us > sCycleMaxUs) sCycleMaxUs = us;
#if SAFETY_DIAG
    if (us > dCycleLifeMaxUs) dCycleLifeMaxUs = us;
#endif
    vTaskDelay(pdMS_TO_TICKS(kSafetyPeriodMs));
  }
}

// Samples the buttons every kButtonPeriodMs. No I2C here (see kButtonTaskPrio).
void buttonTask(void*) {
  for (;;) {
    pollButtons();
#if BTN_DIAG
    btnDiagTick();
#endif
    vTaskDelay(pdMS_TO_TICKS(kButtonPeriodMs));
  }
}

// Forces both motors off if the safety task stops beating (e.g. one blocked I2C call).
void guardTask(void*) {
  for (;;) {
    if (millis() - beatMs > kStallMs && !stalled) {
      stalled = true;
      for (int i = 0; i < 2; i++) ledcWrite(kLedc[i], 0);
    }
    vTaskDelay(pdMS_TO_TICKS(kGuardPeriodMs));
  }
}

// ============================================================================================
// Network side (loop task)
// ============================================================================================
int8_t stationRssi() {
  wifi_sta_list_t list;
  if (esp_wifi_ap_get_sta_list(&list) != ESP_OK || list.num == 0) return 0;
  return list.sta[0].rssi;
}

// Logs the first sent message of each type as hex (header only; no credentials ever travel here).
void logOnce(const uint8_t* d, size_t n) {
  static uint32_t seen = 0;
  const uint8_t type = d[0];
  if (type > 31 || (seen & (1u << type))) return;
  seen |= 1u << type;
  char hex[3 * 24 + 1];
  const size_t m = n < 24 ? n : 24;
  for (size_t i = 0; i < m; i++) snprintf(hex + 3 * i, 4, "%02X ", d[i]);
  Serial.printf("[tx] type 0x%02X len=%u first bytes: %s\n", type, (unsigned)n, hex);
}

bool sendMsg(const uint8_t* data, size_t len) {
  if (client < 0 || !handshaken) return false;
  logOnce(data, len);
  return ws.sendBIN(client, const_cast<uint8_t*>(data), len);
}

void sendHello() {
  uint8_t b[5 + sizeof(kFirmware)];
  b[0] = kTHello; b[1] = kProto; b[2] = kMinCompat; put16(b + 3, kCaps);
  const size_t n = strlen(kFirmware);
  memcpy(b + 5, kFirmware, n);
  logOnce(b, 5 + n);
  ws.sendBIN(client, b, 5 + n);
}

uint8_t effectiveMode() { return userMode; }

void sendModeState(uint8_t cause) {
  const uint8_t b[5] = {kTModeState, userMode, 0, effectiveMode(), cause};
  sendMsg(b, sizeof b);
}

// WARMING throttles only when thermal::kWarmingThrottles is true (off since 2026-12-08).
bool warmingThrottles() { return thermal::kWarmingThrottles && therm.level == thermal::kWarming; }
uint8_t effFps() { return warmingThrottles() ? min<uint8_t>(streamFps, thermal::kWarmingFps) : streamFps; }
uint8_t effQuality() {
  return warmingThrottles() ? (uint8_t)min(63, streamQuality + thermal::kWarmingQualityAdd) : streamQuality;
}
bool streamActive() {
  return handshaken && effectiveMode() == 2 && !streamPaused && cameraOn && therm.level < thermal::kHot;
}

void sendStreamState() {
  const uint8_t b[4] = {kTStreamState, (uint8_t)streamActive(), effFps(), effQuality()};
  sendMsg(b, sizeof b);
}

// flags: bit3 cameraReady, bit4 tofLeftOk, bit5 tofRightOk ("Ok" = the sensor answered I2C recently).
uint8_t statusFlags() {
  uint8_t f = cameraOn ? 0x08 : 0x00;
  const uint32_t now = millis();
  for (int i = 0; i < 2; i++) {
    const bool ok = sensorsUp && now - sensorAnswerMs[i] <= kStaleMs;
    if (ok) f |= kSideOfTof[i] == kLeft ? 0x10 : 0x20;
  }
  return f;
}

void sendStatus() {
  uint8_t b[10];
  b[0] = kTStatus; b[1] = 255; b[2] = statusFlags(); b[3] = (uint8_t)stationRssi();
  put16(b + 4, 0); put16(b + 6, (uint16_t)framesDropped);
  b[8] = tempSamples == 0 ? 0x80 : (uint8_t)(int8_t)constrain(chipTempC, -127, 127);
  b[9] = (uint8_t)therm.level;
  sendMsg(b, sizeof b);
}

// TOF per spec: [0x02][side][status][mm lo][mm hi][deviceMs x4] = 9 bytes. status 1/2 => mm 0xFFFF.
void tofSendTick() {
  const uint32_t now = millis();
  if (!handshaken || !obstacleWarningOn() || now - lastTofSend < kTofSendMs) return;
  lastTofSend = now;
  for (int i = 0; i < 2; i++) {
    TofSample s;
    portENTER_CRITICAL(&mux);
    s = sample[i];
    portEXIT_CRITICAL(&mux);
    uint8_t status = s.status;
    uint16_t mm = s.mm;
    if (!sensorsUp || now - s.atMs > kStaleMs) { status = kTofInvalid; }
    if (status != kTofValid) mm = kNoDistance;
    uint8_t b[9] = {kTTof, kSideOfTof[i], status};
    put16(b + 3, mm);
    put32(b + 5, now);
    if (sendMsg(b, sizeof b)) nTofSent++;
  }
}

void cycleMode() {
  userMode = (userMode + 1) % 3;
  sendModeState(2);  // cause 2 = button
  sendStreamState();
  nextStreamAt = millis();
  Serial.printf("[mode] triple press: user mode=%u\n", userMode);
}

void applyHaptic(uint8_t side, uint8_t pattern, uint8_t intensity, uint16_t durationMs);

void sosOutcomeHaptic(uint8_t outcome) {
  const uint8_t pattern = outcome == 0 ? 3 : outcome == 1 ? 1 : 2;
  const uint16_t ms = outcome == 0 ? kSosAckPlacedMs : outcome == 1 ? kSosAckAwaitMs : kSosAckFailedMs;
  applyHaptic(2, pattern, 255, ms);
}

void sosGiveUp(const char* why) {
  Serial.printf("[sos] gave up: %s -> failed haptic, nothing pending\n", why);
  sosActive = false;
  sosOutcomeHaptic(2);
}

void sosStart(uint32_t holdAtMs) {
#if SEND_SOS_EVENT
  if (sosActive) { Serial.println("[sos] already active, hold ignored"); return; }
  sosActive = true;
  sosSentOnce = false;
  sosAttempt = 0;
  sosHoldAtMs = millis();
  sosLastTxMs = 0;
  sosAfterSleep = radioAsleep || wokeNoPhoneYet;
  sosPulseAtMs = sosHoldAtMs - kSosWaitPulseEveryMs;  // first pulse at once if no phone is there
  (void)holdAtMs;
  Serial.printf("[sos] %lu ms hold complete: SOS started\n", (unsigned long)kHoldMs);
#else
  (void)holdAtMs;
  Serial.println("[sos] SOS_EVENT NOT sent (built with SEND_SOS_EVENT=0)");
#endif
}

void sosOnAck(uint8_t outcome, bool simulated) {
  if (!sosActive) { Serial.println("[sos] SOS_ACK with no SOS pending: ignored"); return; }
  nSosAck++;
  Serial.printf("[sos] SOS_ACK outcome=%u%s after %u attempt(s): stop repeating\n", outcome,
                simulated ? " (SIMULATED by serial command)" : "", sosAttempt);
  sosActive = false;
  sosOutcomeHaptic(outcome > 2 ? 2 : outcome);
}

// Repeats SOS_EVENT every 1 s on the live connection; budget 10 per connection; cap 60 s.
void sosTick() {
  if (!sosActive) return;
  const uint32_t now = millis();
  if (now - sosHoldAtMs >= (sosAfterSleep ? kSosWokeCapMs : kSosCapMs)) { sosGiveUp("cap from the hold"); return; }
  if (!handshaken) {
    // Q6: no phone at hold completion: wait up to 5 s (60 s after a sleep); after a drop it stays
    // pending to the cap.
    if (!sosSentOnce && now - sosHoldAtMs >= (sosAfterSleep ? kSosWokeWaitMs : kSosNoPhoneWaitMs)) {
      sosGiveUp(sosAfterSleep ? "no phone within 60 s after sleep" : "no phone within 5 s");
      return;
    }
    if (now - sosPulseAtMs >= kSosWaitPulseEveryMs) {
      sosPulseAtMs = now;
      applyHaptic(2, kPatternSosWait, 255, kSosWaitPulseMs);
    }
    return;
  }
  if (sosAttempt == 0 || now - sosLastTxMs >= kSosRetryMs) {
    if (sosAttempt >= kSosMaxAttempts) { sosGiveUp("10 attempts without SOS_ACK"); return; }
    sosAttempt++;
    sosLastTxMs = now;
    uint8_t b[6] = {kTSos, sosAttempt};
    put32(b + 2, now);
    if (sendMsg(b, sizeof b)) { sosSentOnce = true; nSosTx++; }
    Serial.printf("[sos] SOS_EVENT attempt %u sent\n", sosAttempt);
  }
}

// Drains the button queue: debounced events from the safety task become BUTTON_EVENT.
void buttonTick() {
  BtnEvt e;
  while (xQueueReceive(btnQueue, &e, 0) == pdTRUE) {
    const uint8_t side = kSideOfButton[e.button];
    if (e.gesture == kGestureHold) {
      Serial.printf("[button] button %u held %lu ms -> SOS (spec has no BUTTON_EVENT gesture for a hold)\n",
                    e.button + 1, (unsigned long)kHoldMs);
      sosStart(e.atMs);
      continue;
    }
    Serial.printf("[button] button %u (%s) gesture=%s\n", e.button + 1, side == kLeft ? "left?" : "right?",
                  e.gesture == 0 ? "single" : e.gesture == 1 ? "double" : "triple");
    uint8_t b[7] = {kTButton, side, e.gesture};
    put32(b + 3, e.atMs);
    if (sendMsg(b, sizeof b)) nBtnSent++;
    if (e.gesture == 2) cycleMode();  // spec: triple cycles the user mode (Home, Saver, Full)
  }
}

void applyHaptic(uint8_t side, uint8_t pattern, uint8_t intensity, uint16_t durationMs) {
  const uint32_t now = millis();
  portENTER_CRITICAL(&mux);
  for (int i = 0; i < 2; i++) {
    if (side == 2 || kSideOfMotor[i] == side) haptic[i] = {true, pattern, intensity, durationMs, now};
  }
  portEXIT_CRITICAL(&mux);
}

void clearHaptic() {
  portENTER_CRITICAL(&mux);
  haptic[0].active = haptic[1].active = false;
  portEXIT_CRITICAL(&mux);
}

void applyFlip(bool hmirror, bool vflip) {
  sensor_t* s = esp_camera_sensor_get();
  if (!s) return;
  s->set_hmirror(s, hmirror ? 1 : 0);
  s->set_vflip(s, vflip ? 1 : 0);
  curHMirror = hmirror;
  curVFlip = vflip;
  Serial.printf("[cam] flip hmirror=%d vflip=%d\n", hmirror ? 1 : 0, vflip ? 1 : 0);
}

bool initCamera() {
  camera_config_t c = {};
  c.ledc_channel = LEDC_CHANNEL_0; c.ledc_timer = LEDC_TIMER_0;
  c.pin_d0 = 15; c.pin_d1 = 17; c.pin_d2 = 18; c.pin_d3 = 16;
  c.pin_d4 = 14; c.pin_d5 = 12; c.pin_d6 = 11; c.pin_d7 = 48;
  c.pin_xclk = 10; c.pin_pclk = 13; c.pin_vsync = 38; c.pin_href = 47;
  c.pin_sccb_sda = 40; c.pin_sccb_scl = 39; c.sccb_i2c_port = 1;
  c.pin_pwdn = -1; c.pin_reset = -1;
  c.xclk_freq_hz = 20000000;
  c.pixel_format = PIXFORMAT_JPEG;
  c.frame_size = FRAMESIZE_UXGA;  // sizes the PSRAM JPEG buffers; the sensor drops to VGA below
  c.jpeg_quality = kQualityDefault;
  c.fb_count = 2; c.fb_location = CAMERA_FB_IN_PSRAM; c.grab_mode = CAMERA_GRAB_LATEST;
  if (esp_camera_init(&c) != ESP_OK) return false;
  sensor_t* s = esp_camera_sensor_get();
  Serial.printf("[cam] sensor pid=0x%04X\n", s->id.PID);
  s->set_framesize(s, FRAMESIZE_VGA);
  if (curHMirror || curVFlip) applyFlip(curHMirror, curVFlip);
  curSize = FRAMESIZE_VGA; curW = 640; curH = 480; curQuality = kQualityDefault;
  cameraOn = true;
  return true;
}

void cameraOff() {
  if (!cameraOn) return;
  esp_camera_deinit();
  cameraOn = false;
}

void setSize(uint8_t res) {
  // CAPTURE_REQUEST codes: 0 QVGA, 1 VGA, 2 SVGA, 3 UXGA (3 is a proposal, text reading only).
  const framesize_t fs = res == 0   ? FRAMESIZE_QVGA
                         : res == 2 ? FRAMESIZE_SVGA
                         : res == 3 ? FRAMESIZE_UXGA
                                    : FRAMESIZE_VGA;
  curW = resolution[fs].width;
  curH = resolution[fs].height;
  if (fs != curSize) {
    sensor_t* s = esp_camera_sensor_get();
    s->set_framesize(s, fs);
    curSize = fs;
  }
}

void setQuality(int q) {
  if (q != curQuality) {
    sensor_t* s = esp_camera_sensor_get();
    s->set_quality(s, q);
    curQuality = q;
  }
}

camera_fb_t* grab(int discard) {
  for (int i = 0; i < discard; i++) {
    camera_fb_t* f = esp_camera_fb_get();
    if (f) esp_camera_fb_return(f);
  }
  for (int attempt = 0; attempt < 4; attempt++) {
    camera_fb_t* f = esp_camera_fb_get();
    if (!f) return nullptr;
    if (f->width == curW && f->height == curH) return f;
    esp_camera_fb_return(f);
  }
  return nullptr;
}

// FRAME carries the real ToF distances in the header (mm, 0xFFFF = no reading).
void currentTofForFrame(uint16_t& leftMm, uint16_t& rightMm) {
  leftMm = rightMm = kNoDistance;
  if (!obstacleWarningOn()) return;  // Home: no reading in the header
  const uint32_t now = millis();
  for (int i = 0; i < 2; i++) {
    TofSample s;
    portENTER_CRITICAL(&mux);
    s = sample[i];
    portEXIT_CRITICAL(&mux);
    const uint16_t mm = (sensorsUp && s.status == kTofValid && now - s.atMs <= kStaleMs) ? s.mm : kNoDistance;
    (kSideOfTof[i] == kLeft ? leftMm : rightMm) = mm;
  }
}

bool sendFrame(camera_fb_t* f, uint8_t reason, uint16_t requestId) {
  if (21 + f->len > kTxBytes) return false;
  uint16_t l, r;
  currentTofForFrame(l, r);
  tx[0] = kTFrame;
  put32(tx + 1, seq++); put32(tx + 5, millis());
  put16(tx + 9, l); put16(tx + 11, r);
  put16(tx + 13, f->width); put16(tx + 15, f->height);
  tx[17] = reason; tx[18] = 0; put16(tx + 19, requestId);
  memcpy(tx + 21, f->buf, f->len);
  return sendMsg(tx, 21 + f->len);
}

void onCapture(uint8_t res, uint16_t requestId) {
  if (requestId == 0 || res > 3) { nCaptureFail++; Serial.println("[cap] invalid request ignored"); return; }
  if (!cameraOn) { nCaptureFail++; Serial.println("[cap] camera off (thermal), no reply"); return; }
  setSize(res);
  setQuality(kQualityDefault);
  const uint32_t t0 = millis();
  camera_fb_t* f = grab(kDiscardOnCapture);
  if (!f) {
    nCaptureFail++;
    Serial.println("[cap] camera failure, no reply");
    if (res == 3) setSize(1);
    return;
  }
  const uint32_t t1 = millis();
  const bool ok = sendFrame(f, 2, requestId);
  Serial.printf("[cap] %ux%u bytes=%u grab_ms=%lu send_ms=%lu die=%.1f ok=%d\n", (unsigned)f->width,
                (unsigned)f->height, (unsigned)f->len, (unsigned long)(t1 - t0),
                (unsigned long)(millis() - t1), (float)dieC, ok ? 1 : 0);
  esp_camera_fb_return(f);
  if (ok) nCapture++; else nCaptureFail++;
  // Without a stream nothing else would take the sensor back from UXGA.
  if (res == 3) setSize(1);
}

void streamTick() {
  if (!streamActive() || (int32_t)(millis() - nextStreamAt) < 0) return;
  const uint32_t period = 1000 / effFps();
  const uint32_t now = millis();
  nextStreamAt += period;
  if ((int32_t)(now - nextStreamAt) > (int32_t)period) {
    framesDropped += (now - nextStreamAt) / period;
    nextStreamAt = now + period;
  }
  setSize(1);
  setQuality(effQuality());
  camera_fb_t* f = grab(0);
  if (!f) { framesDropped++; return; }
  if (sendFrame(f, 1, 0)) nStream++; else framesDropped++;
  esp_camera_fb_return(f);
}

void handleMessage(const uint8_t* d, size_t n) {
  if (n == 0) { nUnknown++; return; }
  if (!handshaken) {
    if (d[0] != kTHelloAck) return;
    if (n < 4) { nUnknown++; return; }
    const bool compatible = d[1] >= kMinCompat && kProto >= d[2];
    if (d[3] == 1 || !compatible) {
      Serial.printf("[ws] handshake rejected (status=%u compatible=%d) -> close 4001\n", d[3], compatible);
      ws.closeWith(client, kCloseMismatch);
      return;
    }
    handshaken = true;
    wokeNoPhoneYet = false;
    Serial.printf("[ws] handshake ok after %lu ms\n", (unsigned long)(millis() - connectedAt));
    sendModeState(everConnected ? 4 : 0);
    everConnected = true;
    sendStatus(); lastStatus = millis();
    sendStreamState();
    nextStreamAt = millis();
    lastTofSend = 0;
    sosAttempt = 0;  // Q6/Q10: a pending SOS restarts at attempt 1 with a new budget
    return;
  }
  switch (d[0]) {
    case kTHelloAck: break;
    case kTCapture:
      if (n < 4) { nUnknown++; break; }
      onCapture(d[1], get16(d + 2));
      break;
    case kTFrameDone:
      if (n < 5) { nUnknown++; break; }
      nFrameDone++;
      break;
    case kTModeSet:
      if (n < 2) { nUnknown++; break; }
      if (d[1] > 2) { sendModeState(4); break; }
      userMode = d[1];
      sendModeState(1);
      sendStreamState();
      nextStreamAt = millis();
      Serial.printf("[mode] user mode=%u\n", userMode);
      break;
    case kTStreamCtl:
      if (n < 4) { nUnknown++; break; }
      streamPaused = d[1] != 0;
      streamFps = constrain(d[2], 1, 15);
      streamQuality = constrain(d[3], 0, 63);
      sendStreamState();
      nextStreamAt = millis();
      Serial.printf("[stream] paused=%d fps=%u q=%u\n", streamPaused, streamFps, streamQuality);
      break;
    case kTHaptic:
      if (n < 6) { nUnknown++; break; }
      nHaptic++;
      applyHaptic(d[1], d[2], d[3], get16(d + 4));
      Serial.printf("[haptic] side=%u pattern=%u intensity=%u dur=%u ms (reflex stays authoritative)\n", d[1], d[2],
                    d[3], get16(d + 4));
      break;
    case kTSosAck:
      if (n < 2) { nUnknown++; break; }
      sosOnAck(d[1], false);  // ignored when no SOS is pending (Q22)
      break;
    default:
      nUnknown++;
  }
}

void onEvent(uint8_t num, WStype_t type, uint8_t* payload, size_t length) {
  switch (type) {
    case WStype_CONNECTED: {
      if (strcmp((const char*)payload, "/ws") != 0) {
        Serial.println("[ws] wrong path, closing");
        ws.closeWith(num, kCloseNormal);
        return;
      }
      if (client >= 0 && client != (int8_t)num) {
        Serial.println("[ws] new client replaces the old one");
        ws.closeWith(client, kCloseNormal);
      }
      client = num; handshaken = false;
      connectedAt = lastRx = lastPing = millis();
      Serial.printf("[ws] client connected rssi=%d dBm\n", stationRssi());
      sendHello();
      break;
    }
    case WStype_DISCONNECTED:
      if (client == (int8_t)num) {
        Serial.printf("[ws] client disconnected after %lu ms (handshake %s)\n",
                      (unsigned long)(millis() - connectedAt), handshaken ? "was ok" : "not done");
        client = -1; handshaken = false;
        clearHaptic();  // spec §5: HAPTIC commands are dropped when the connection ends
      }
      break;
    case WStype_BIN:
      if (client == (int8_t)num) { lastRx = millis(); handleMessage(payload, length); }
      break;
    case WStype_TEXT:
      if (client == (int8_t)num) { lastRx = millis(); nUnknown++; }
      break;
    case WStype_PING:
    case WStype_PONG:
      if (client == (int8_t)num) lastRx = millis();
      break;
    default: break;
  }
}

void housekeeping() {
  const uint32_t now = millis();
  if (client >= 0) {
    if (!handshaken && now - connectedAt > kHelloAckTimeoutMs) {
      Serial.println("[ws] no HELLO_ACK within 3 s, closing");
      ws.closeWith(client, kCloseNormal);
    } else if (now - lastRx > kIdleMs) {
      Serial.println("[ws] 12 s silence, closing 1001");
      ws.closeWith(client, kCloseGoingAway);
    } else {
      if (now - lastPing >= kPingMs) { lastPing = now; ws.sendPing(client); }
      if (handshaken && now - lastStatus >= kStatusMs) { lastStatus = now; sendStatus(); }
    }
  }
  if (now - lastStat >= kStatMs) {
    lastStat = now;
    Serial.printf("[T] die=%.1fC\n", (double)dieC);
    Serial.printf("[stat] lvl=%u up=%lus heap=%u psram=%u client=%d mode=%u cap=%lu capfail=%lu stream=%lu "
                  "dropped=%lu framedone=%lu haptic=%lu unknown=%lu tofTx=%lu btnTx=%lu sosTx=%lu sosAck=%lu | loopMax=%.1fms "
                  "safetyCycleMax=%.1fms stalls=%lu i2cErr=%lu tripped=%d sensorsUp=%d ap=%d\n",
                  (unsigned)therm.level, (unsigned long)(now / 1000), ESP.getFreeHeap(), ESP.getFreePsram(),
                  handshaken ? 1 : 0, userMode, (unsigned long)nCapture, (unsigned long)nCaptureFail,
                  (unsigned long)nStream, (unsigned long)framesDropped, (unsigned long)nFrameDone,
                  (unsigned long)nHaptic, (unsigned long)nUnknown, (unsigned long)nTofSent,
                  (unsigned long)nBtnSent, (unsigned long)nSosTx, (unsigned long)nSosAck, loopMaxUs / 1000.0f, sCycleMaxUs / 1000.0f, (unsigned long)nStall,
                  (unsigned long)nI2cErr, tripped ? 1 : 0, sensorsUp ? 1 : 0, apUp ? 1 : 0);
    loopMaxUs = 0;
    sCycleMaxUs = 0;
  }
}

void serialTick() {
  static char line[24];
  static size_t n = 0;
  while (Serial.available()) {
    const char c = (char)Serial.read();
    if (c == '\r' || c == '\n') {
      line[n] = 0;
      if (strncmp(line, "sosack ", 7) == 0) {
        sosOnAck((uint8_t)atoi(line + 7), true);  // bench hook: simulates SOS_ACK without a phone
      } else if (strcmp(line, "sos") == 0) {
        sosStart(millis());  // bench hook: starts an SOS as if a hold (kHoldMs) completed
#if SAFETY_DIAG
      } else if (strcmp(line, "cyc") == 0) {
        diagPrintCycle();  // bench: safety cycle and per-call I2C maxima
#endif
      } else if (strncmp(line, "flip ", 5) == 0) {
        const char* arg = line + 5;
        if (strcmp(arg, "none") == 0) applyFlip(false, false);
        else if (strcmp(arg, "h") == 0) applyFlip(true, false);
        else if (strcmp(arg, "v") == 0) applyFlip(false, true);
        else if (strcmp(arg, "hv") == 0) applyFlip(true, true);
        else Serial.println("[cmd] usage: flip none|h|v|hv");
      }
      n = 0;
    } else if (n < sizeof line - 1) {
      line[n++] = c;
    }
  }
}

const char* levelName(uint8_t l) {
  return l == thermal::kWarming ? "WARMING" : l == thermal::kHot ? "HOT" : l == thermal::kCritical ? "CRITICAL" : "NORMAL";
}

// 1 Hz: take the published die temperature (the safety task is the only reader of the sensor),
// median of the last 3, run the state machine, apply the level's action.
void thermalTick() {
  static uint32_t lastUsed = 0;
  const uint32_t now = millis();
  const uint32_t at = dieAtMs;
  if (at == 0 || at == lastUsed) return;
  lastUsed = at;

  const int t = (int)lroundf(dieC);
  if (tempSamples == 0) { tempHist[0] = tempHist[1] = tempHist[2] = t; }
  else { tempHist[0] = tempHist[1]; tempHist[1] = tempHist[2]; tempHist[2] = t; }
  if (tempSamples < 255) tempSamples++;
  chipTempC = thermal::median3(tempHist[0], tempHist[1], tempHist[2]);

  const thermal::State next = thermal::step(therm, chipTempC, now);
  const bool changed = next.level != therm.level;
  const thermal::Level before = therm.level;
  therm = next;
  if (changed) {
    Serial.printf("[thermal] %s -> %s at %dC\n", levelName(before), levelName(therm.level), chipTempC);
    if (thermal::cameraOffAt(therm.level)) cameraOff();  // protection mode (HOT and CRITICAL)
    nextStreamAt = millis();
  }
  // Left protection mode, or woken from Offline-Reflex: camera back.
  if (!cameraOn && radio.radioOn && !thermal::cameraOffAt(therm.level)) {
    if (!initCamera()) Serial.println("[cam] re-init failed, retrying");
  }
  if (changed) {
    sendStreamState();
    sendStatus(); lastStatus = millis();
  }
}

}  // namespace

void setup() {
  // Motors off before anything else can fail or restart.
  for (int i = 0; i < 2; i++) {
    pinMode(kMotorPin[i], OUTPUT);
    digitalWrite(kMotorPin[i], LOW);
    ledcSetup(kLedc[i], kPwmHz, kPwmBits);
    ledcAttachPin(kMotorPin[i], kLedc[i]);
    ledcWrite(kLedc[i], 0);
    pinMode(kButtonPin[i], INPUT_PULLUP);
  }
  Serial.begin(115200);
  delay(2500);
  Serial.println("==== GLASSES V2 BRIDGE ====");
  Serial.printf("[boot] heap=%u psram=%u\n", ESP.getFreeHeap(), ESP.getFreePsram());
  Serial.printf("[mode] boot user mode=%u\n", userMode);

  btnQueue = xQueueCreate(16, sizeof(BtnEvt));
  beatMs = millis();
  xTaskCreatePinnedToCore(guardTask, "guard", 2048, nullptr, 6, nullptr, 1);
  xTaskCreatePinnedToCore(safetyTask, "safety", 6144, nullptr, 5, nullptr, 1);
  xTaskCreatePinnedToCore(buttonTask, "buttons", 3072, nullptr, kButtonTaskPrio, nullptr, 1);

  tx = (uint8_t*)ps_malloc(kTxBytes);
  if (!tx || !initCamera()) {
    Serial.println("[boot] camera or tx buffer FAILED (ToF, motors and buttons keep running)");
    return;
  }
  const char* pass = BENCH_AP_PASSWORD;
  if (strlen(pass) < 8 || strcmp(pass, "CHANGE_ME_BENCH") == 0) {
    Serial.println("[boot] bench_secrets.h still has the placeholder password; AP not started");
    return;
  }
  uint8_t mac[6];
  esp_read_mac(mac, ESP_MAC_WIFI_SOFTAP);
  snprintf(ssid, sizeof ssid, "EyeCon-%02X%02X", mac[4], mac[5]);  // upper-case hex (§1, D11)

  WiFi.onEvent([](arduino_event_id_t, arduino_event_info_t) { apJoined = true; }, ARDUINO_EVENT_WIFI_AP_STACONNECTED);
  WiFi.onEvent([](arduino_event_id_t, arduino_event_info_t) { apLeft = true; }, ARDUINO_EVENT_WIFI_AP_STADISCONNECTED);
  WiFi.mode(WIFI_AP);
  if (!WiFi.softAP(ssid, pass, kChannel, 0, 1)) {
    Serial.println("[boot] softAP FAILED");
    return;
  }
  ws.begin();
  ws.onEvent(onEvent);
  apConfigured = apUp = true;
  offline::reset(radio, millis());  // the 2 minutes also count from boot
  // The SSID is deliberately not printed.
  Serial.printf("[ap] AP hazir channel=%u max_clients=1 port=%u path=/ws\n", kChannel, kPort);
}

// About once a second: what the distance-mode decision saw, for calibrating tof_mode.h.
// rs = VL53L1X range status (0 = valid); d is meaningful only when rs = 0.
void tofCalTick() {
  static uint32_t last = 0;
  const uint32_t now = millis();
  if (now - last < kTofCalMs || !sensorsUp) return;
  last = now;
  TofCal c[2];
  portENTER_CRITICAL(&mux);
  c[0] = cal[0];
  c[1] = cal[1];
  portEXIT_CRITICAL(&mux);
  char line[2][128];
  for (int i = 0; i < 2; i++) {
    snprintf(line[i], sizeof(line[i]), "%c mode=%c%s amb=%.2fMcps spads=%.0f ambSpad=%.1fkcps d=%umm rs=%u sw=%u gap=%ums i2c=%ums",
             sideName(i), c[i].mode == tofmode::kShort ? 'S' : 'M', c[i].probing ? "(probe)" : "", c[i].ambientMcps,
             c[i].spads, c[i].ambientPerSpad, c[i].mm, c[i].rangeStatus, c[i].switches, c[i].gapMs, c[i].i2cMs);
  }
  Serial.printf("[tofcal] %s | %s\n", line[0], line[1]);
}

// Offline-Reflex. Only the SoftAP, the WebSocket server and the camera are switched; the safety
// and button tasks never notice.
bool startAp() {
  WiFi.mode(WIFI_AP);
  if (!WiFi.softAP(ssid, BENCH_AP_PASSWORD, kChannel, 0, 1)) return false;
  ws.begin();
  return true;
}

void offlineTick() {
  if (!apConfigured) return;
  static uint32_t lastPress = 0, lastTry = 0, lastPoll = 0;
  static bool station = false;
  const uint32_t now = millis();
  if (now - lastPoll >= 200) {
    lastPoll = now;
    station = apUp && WiFi.softAPgetStationNum() > 0;
  }
  const uint32_t presses = nPress;
  const bool pressed = presses != lastPress;
  lastPress = presses;

  const offline::Action a = offline::step(radio, station || client >= 0, sosActive || buttonHeld, pressed, now);
  if (a == offline::kTurnOff) {
    radioAsleep = true;
    ws.close();
    WiFi.softAPdisconnect(true);
    WiFi.mode(WIFI_OFF);
    apUp = station = false;
    cameraOff();
    applyHaptic(2, 0, kRadioHapticLevel, 150);  // one pulse
    Serial.printf("[offline] no client for %lu s: SoftAP and camera off (warnings unchanged)\n",
                  (unsigned long)(offline::kIdleOffMs / 1000));
  } else if (a == offline::kTurnOn) {
    radioAsleep = false;
    wokeNoPhoneYet = true;
    lastTry = now - 2000;  // start the AP below, right now
  }
  if (radio.radioOn && !apUp && now - lastTry >= 2000) {
    lastTry = now;
    apUp = startAp();
    if (apUp) applyHaptic(2, 1, kRadioHapticLevel, 280);  // two pulses
    Serial.println(apUp ? "[offline] woken: SoftAP on" : "[offline] SoftAP start FAILED, retrying");
  }
}

void loop() {
  static uint32_t lastUs = 0;
  const uint32_t us = micros();
  if (lastUs != 0 && us - lastUs > loopMaxUs) loopMaxUs = us - lastUs;
  lastUs = us;

  offlineTick();
  if (apUp) ws.loop();
  if (apJoined) { apJoined = false; Serial.printf("[wifi] station joined rssi=%d dBm\n", stationRssi()); }
  if (apLeft) { apLeft = false; Serial.println("[wifi] station left"); }
  streamTick();
  tofSendTick();
  tofCalTick();
  buttonTick();
  sosTick();
  housekeeping();
  serialTick();
  thermalTick();
}
