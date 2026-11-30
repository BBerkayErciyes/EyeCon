// EyeCon protocol v2 SoftAP BENCH firmware (docs/device_protocol_v2.md).
//
// Scope: ESP32-S3 Sense with camera + antenna only. The glasses open their own
// Wi-Fi network (SoftAP) and run the WebSocket server (:8765 /ws); the phone
// or a PC joins and connects. NOT implemented on purpose: ToF, haptics/motors,
// SOS, battery, flash persistence, Saver-mode triggers, and the v1 reflex.
//
// TEMPORARY: the BOOT button (GPIO0) stands in for the real side buttons and
// sends one BUTTON_EVENT (button 0, single press) per press. Real buttons,
// double/triple gestures and the 5 s SOS hold are not part of this bench.
//
// Wire format: binary, [type:1][payload], little-endian, header sizes per §2.
// The AP password comes from bench_secrets.h (git-ignored) and is never printed.
#include <Arduino.h>
#include <WiFi.h>
#include <WebSocketsServer.h>
#include <esp_camera.h>
#include <esp_mac.h>
#include <esp_wifi.h>

#include "thermal_policy.h"

#if __has_include("bench_secrets.h")
#include "bench_secrets.h"
#else
#error "Copy src/bench_secrets.example.h to src/bench_secrets.h and set your own bench password."
#endif

namespace {

// --- Protocol constants (v2) ---
constexpr uint8_t kProto = 2, kMinCompat = 2;
constexpr uint16_t kCaps = 0x01 | 0x10;  // bit0 camera, bit4 buttons
constexpr char kFirmware[] = "eyecon-v2-softap-bench-0.1";
constexpr uint8_t kTHello = 0x01, kTFrame = 0x03, kTStatus = 0x04, kTModeState = 0x05,
                  kTButton = 0x06, kTStreamState = 0x08;
constexpr uint8_t kTHelloAck = 0x80, kTHaptic = 0x81, kTCapture = 0x82, kTFrameDone = 0x83,
                  kTModeSet = 0x84, kTStreamCtl = 0x85;
constexpr uint16_t kCloseNormal = 1000, kCloseGoingAway = 1001, kCloseMismatch = 4001;

// --- Network ---
constexpr uint16_t kPort = 8765;
constexpr uint8_t kChannel = 6;
constexpr uint32_t kHelloAckTimeoutMs = 3000;
constexpr uint32_t kPingMs = 5000;
constexpr uint32_t kIdleMs = 12000;
constexpr uint32_t kStatusMs = 5000;
constexpr uint32_t kStatMs = 5000;  // 5 s so the thermal experiment CSV has 5 s rows

// --- Thermal experiment (build flags, see platformio.ini) ---
// STREAM_MAX_FPS: compile-time cap on the stream rate. 15 = the protocol clamp = no extra cap.
// THERMAL_CUTOFF=1: the old HOT/CRITICAL/WARMING actions are NOT applied (lvl is still computed and
// reported); instead the stream and camera stop at >= 75 C and resume after <= 65 C for 30 s.
#ifndef STREAM_MAX_FPS
#define STREAM_MAX_FPS 15
#endif
#ifndef THERMAL_CUTOFF
#define THERMAL_CUTOFF 0
#endif
constexpr int kCutoffStopC = 75;
constexpr int kCutoffResumeC = 65;
constexpr uint32_t kCutoffResumeHoldMs = 30000;

// --- Camera ---
// Sensor-level orientation, chosen at build time (-DCAM_HMIRROR=1 / -DCAM_VFLIP=1).
// Both default to 0 = no flip, the behaviour before this option existed. The bench
// serial command "flip none|h|v|hv" changes it at run time (RAM only, not persisted).
#ifndef CAM_HMIRROR
#define CAM_HMIRROR 0
#endif
#ifndef CAM_VFLIP
#define CAM_VFLIP 0
#endif
constexpr int kQualityDefault = 12;
constexpr int kDiscardOnCapture = 3;
constexpr size_t kTxBytes = 21 + 160 * 1024;
constexpr int kPinButton = 0;  // BOOT (temporary stand-in button)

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

// Session state (one client at a time).
int8_t client = -1;
bool handshaken = false;
bool everConnected = false;
uint32_t connectedAt = 0, lastRx = 0, lastPing = 0, lastStatus = 0, lastStat = 0;

// Glasses state (RAM only).
uint8_t userMode = 0;  // 0 Home, 1 Saver, 2 Full (boot default Home: no flash persistence here)
uint8_t streamFps = 10, streamQuality = kQualityDefault;
bool streamPaused = false;
uint32_t seq = 0, nextStreamAt = 0, framesDropped = 0;

// Counters for the serial summary.
uint32_t nCapture = 0, nCaptureFail = 0, nStream = 0, nFrameDone = 0, nHaptic = 0, nUnknown = 0;

// Camera state.
framesize_t curSize = FRAMESIZE_VGA;
int curQuality = kQualityDefault;
uint16_t curW = 640, curH = 480;

// Thermal state (docs/device_protocol_v2.md "STATUS temperature extension", PROPOSAL).
thermal::State therm = {thermal::kNormal, 0};
int tempHist[3] = {0, 0, 0};
uint8_t tempSamples = 0;
int chipTempC = 0;        // median of the last 3 one-second samples (0 until the first sample)
bool cameraOn = false;
bool streamStopped = false;      // THERMAL_CUTOFF: stream + camera stopped by the hard cutoff
uint32_t cutoffBelowSince = 0;   // THERMAL_CUTOFF: when the temperature first stayed <= resume level
uint8_t fpsLast = 0;             // frames sent in the last ~1 s
uint32_t nStreamSnap = 0;
bool curHMirror = CAM_HMIRROR != 0, curVFlip = CAM_VFLIP != 0;

volatile bool apJoined = false, apLeft = false;

void put16(uint8_t* p, uint16_t v) { p[0] = v; p[1] = v >> 8; }
void put32(uint8_t* p, uint32_t v) { put16(p, v); put16(p + 2, v >> 16); }
uint16_t get16(const uint8_t* p) { return p[0] | (p[1] << 8); }

int8_t stationRssi() {
  wifi_sta_list_t list;
  if (esp_wifi_ap_get_sta_list(&list) != ESP_OK || list.num == 0) return 0;
  return list.sta[0].rssi;
}

bool sendMsg(const uint8_t* data, size_t len) {
  if (client < 0 || !handshaken) return false;
  return ws.sendBIN(client, const_cast<uint8_t*>(data), len);
}

void sendHello() {
  uint8_t b[5 + sizeof(kFirmware)];
  b[0] = kTHello; b[1] = kProto; b[2] = kMinCompat; put16(b + 3, kCaps);
  const size_t n = strlen(kFirmware);
  memcpy(b + 5, kFirmware, n);
  ws.sendBIN(client, b, 5 + n);  // HELLO is the only message allowed before HELLO_ACK
}

uint8_t effectiveMode() { return userMode; }  // no battery/low-power overrides on this bench

void sendModeState(uint8_t cause) {
  const uint8_t b[5] = {kTModeState, userMode, 0 /*override none*/, effectiveMode(), cause};
  sendMsg(b, sizeof b);
}

// Rates really used: WARMING caps the stream at 5 fps and lowers the JPEG quality.
uint8_t effFps() {
  const uint8_t f = (!THERMAL_CUTOFF && therm.level == thermal::kWarming) ? min<uint8_t>(streamFps, thermal::kWarmingFps)
                                                                           : streamFps;
  return min<uint8_t>(f, STREAM_MAX_FPS);
}
uint8_t effQuality() {
  return (!THERMAL_CUTOFF && therm.level == thermal::kWarming) ? (uint8_t)min(63, streamQuality + thermal::kWarmingQualityAdd)
                                          : streamQuality;
}

// HOT and CRITICAL stop the continuous stream (CAPTURE_REQUEST still works in HOT).
bool streamActive() {
  return handshaken && effectiveMode() == 2 && !streamPaused && cameraOn &&
         (THERMAL_CUTOFF ? !streamStopped : therm.level < thermal::kHot);
}

void sendStreamState() {
  const uint8_t b[4] = {kTStreamState, (uint8_t)streamActive(), effFps(), effQuality()};
  sendMsg(b, sizeof b);
}

uint8_t statusFlags() { return cameraOn ? 0x08 : 0x00; }  // bit3 cameraReady; no ToF, no battery

// STATUS = the 8 v2 bytes + PROPOSED extension: [8] i8 chipTempC (0x80 = unknown),
// [9] u8 thermal level (0 normal, 1 warming, 2 hot, 3 critical). Old decoders ignore [8..].
void sendStatus() {
  uint8_t b[10];
  b[0] = kTStatus; b[1] = 255; b[2] = statusFlags(); b[3] = (uint8_t)stationRssi();
  put16(b + 4, 0); put16(b + 6, (uint16_t)framesDropped);
  b[8] = tempSamples == 0 ? 0x80 : (uint8_t)(int8_t)constrain(chipTempC, -127, 127);
  b[9] = (uint8_t)therm.level;
  sendMsg(b, sizeof b);
}

void sendButton() {
  uint8_t b[7] = {kTButton, 0, 0};
  put32(b + 3, millis());
  sendMsg(b, sizeof b);
}

// Sets the sensor-level mirror/flip. Affects every following frame.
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
  c.frame_size = FRAMESIZE_SVGA;  // buffers sized for SVGA, then switch (same as v1)
  c.jpeg_quality = kQualityDefault;
  c.fb_count = 2; c.fb_location = CAMERA_FB_IN_PSRAM; c.grab_mode = CAMERA_GRAB_LATEST;
  if (esp_camera_init(&c) != ESP_OK) return false;
  sensor_t* s = esp_camera_sensor_get();
  Serial.printf("[cam] sensor pid=0x%04X\n", s->id.PID);
  s->set_framesize(s, FRAMESIZE_VGA);
  // Re-init after a CRITICAL standby keeps the orientation chosen at run time.
  if (curHMirror || curVFlip) applyFlip(curHMirror, curVFlip);  // 0/0: sensor untouched
  curSize = FRAMESIZE_VGA; curW = 640; curH = 480; curQuality = kQualityDefault;
  cameraOn = true;
  return true;
}

// CRITICAL: camera off (frees the sensor and its PSRAM frame buffers); AP and WebSocket stay up.
void cameraOff() {
  if (!cameraOn) return;
  esp_camera_deinit();
  cameraOn = false;
}

void setSize(uint8_t res) {  // 0 QVGA, 1 VGA, 2 SVGA
  const framesize_t fs = res == 0 ? FRAMESIZE_QVGA : res == 2 ? FRAMESIZE_SVGA : FRAMESIZE_VGA;
  curW = res == 0 ? 320 : res == 2 ? 800 : 640;
  curH = res == 0 ? 240 : res == 2 ? 600 : 480;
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

// Grabs the newest frame of the current size, dropping `discard` frames first.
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

bool sendFrame(camera_fb_t* f, uint8_t reason, uint16_t requestId) {
  if (21 + f->len > kTxBytes) return false;
  tx[0] = kTFrame;
  put32(tx + 1, seq++); put32(tx + 5, millis());
  put16(tx + 9, 0xFFFF); put16(tx + 11, 0xFFFF);  // no ToF
  put16(tx + 13, f->width); put16(tx + 15, f->height);
  tx[17] = reason; tx[18] = 0; put16(tx + 19, requestId);
  memcpy(tx + 21, f->buf, f->len);
  return sendMsg(tx, 21 + f->len);
}

void onCapture(uint8_t res, uint16_t requestId) {
  if (requestId == 0 || res > 2) {  // Q19: no reply for invalid arguments
    nCaptureFail++;
    Serial.println("[cap] invalid request ignored");
    return;
  }
  if (!cameraOn) {  // CRITICAL standby: no reply, like a camera failure
    nCaptureFail++;
    Serial.println("[cap] camera off (thermal), no reply");
    return;
  }
  setSize(res);
  setQuality(kQualityDefault);
  camera_fb_t* f = grab(kDiscardOnCapture);
  if (!f) { nCaptureFail++; Serial.println("[cap] camera failure, no reply"); return; }
  const bool ok = sendFrame(f, 2, requestId);
  esp_camera_fb_return(f);
  if (ok) nCapture++; else nCaptureFail++;
}

void streamTick() {
  if (!streamActive() || (int32_t)(millis() - nextStreamAt) < 0) return;
  const uint32_t period = 1000 / effFps();
  const uint32_t now = millis();
  nextStreamAt += period;
  if ((int32_t)(now - nextStreamAt) > (int32_t)period) {  // fell behind: count skipped slots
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
  if (n == 0) { nUnknown++; return; }  // Q18: ignore, never close
  if (!handshaken) {
    if (d[0] != kTHelloAck) return;  // only HELLO_ACK before the handshake completes
    if (n < 4) { nUnknown++; return; }
    const bool compatible = d[1] >= kMinCompat && kProto >= d[2];
    if (d[3] == 1 || !compatible) {
      Serial.printf("[ws] handshake rejected (status=%u compatible=%d) -> close 4001\n", d[3], compatible);
      ws.closeWith(client, kCloseMismatch);
      return;
    }
    handshaken = true;
    Serial.printf("[ws] handshake ok after %lu ms\n", (unsigned long)(millis() - connectedAt));
    sendModeState(everConnected ? 4 : 0);
    everConnected = true;
    sendStatus(); lastStatus = millis();
    sendStreamState();
    nextStreamAt = millis();
    return;
  }
  switch (d[0]) {
    case kTHelloAck: break;  // second HELLO_ACK ignored (Q22)
    case kTCapture:
      if (n < 4) { nUnknown++; break; }
      onCapture(d[1], get16(d + 2));
      break;
    case kTFrameDone:
      if (n < 5) { nUnknown++; break; }
      nFrameDone++;  // ignored in Full (Q23); no Saver ack pacing in this bench
      break;
    case kTModeSet:
      if (n < 2) { nUnknown++; break; }
      if (d[1] > 2) { sendModeState(4); break; }  // Q1
      userMode = d[1];
      sendModeState(1);
      sendStreamState();
      nextStreamAt = millis();
      Serial.printf("[mode] user mode=%u\n", userMode);
      break;
    case kTStreamCtl:
      if (n < 4) { nUnknown++; break; }
      streamPaused = d[1] != 0;
      streamFps = constrain(d[2], 1, 15);   // Q2: clamp, echo the values really used
      streamQuality = constrain(d[3], 0, 63);
      sendStreamState();
      nextStreamAt = millis();
      Serial.printf("[stream] paused=%d fps=%u q=%u\n", streamPaused, streamFps, streamQuality);
      break;
    case kTHaptic:
      nHaptic++;
      Serial.println("[haptic] haptic yok (no motors on this bench)");
      break;
    default:
      nUnknown++;  // unknown types are counted and ignored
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
      if (client >= 0 && client != (int8_t)num) {  // newest replaces oldest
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
      }
      break;
    case WStype_BIN:
      if (client == (int8_t)num) { lastRx = millis(); handleMessage(payload, length); }
      break;
    case WStype_TEXT:
      if (client == (int8_t)num) { lastRx = millis(); nUnknown++; }  // Q18: ignore
      break;
    case WStype_PING:
    case WStype_PONG:
      if (client == (int8_t)num) lastRx = millis();  // any frame resets the idle timer (Q9)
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
    Serial.printf("[stat] lvl=%u up=%lus heap=%u psram=%u temp=%.1fC client=%d mode=%u cap=%lu capfail=%lu "
                  "stream=%lu dropped=%lu framedone=%lu haptic=%lu unknown=%lu fps=%u stream_stopped=%d\n",
                  (unsigned)therm.level, (unsigned long)(now / 1000), ESP.getFreeHeap(), ESP.getFreePsram(), temperatureRead(),
                  handshaken ? 1 : 0, userMode, (unsigned long)nCapture, (unsigned long)nCaptureFail,
                  (unsigned long)nStream, (unsigned long)framesDropped, (unsigned long)nFrameDone,
                  (unsigned long)nHaptic, (unsigned long)nUnknown, (unsigned)fpsLast, streamStopped ? 1 : 0);
  }
}

void buttonTick() {  // TEMPORARY stand-in for the real buttons
  static bool last = true;
  static uint32_t changedAt = 0;
  const bool level = digitalRead(kPinButton);
  if (level != last && millis() - changedAt > 40) {
    changedAt = millis();
    last = level;
    if (!level) {
      Serial.println("[button] BOOT press (temporary stand-in button)");
      sendButton();
    }
  }
}

// Bench serial command: "flip none|h|v|hv". Reads only; never echoes anything else.
void serialTick() {
  static char line[24];
  static size_t n = 0;
  while (Serial.available()) {
    const char c = (char)Serial.read();
    if (c == '\r' || c == '\n') {
      line[n] = 0;
      if (strncmp(line, "flip ", 5) == 0) {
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

// 1 Hz: read the die sensor, take the median of the last 3 samples, run the state machine,
// apply the level's action and tell the phone at once when the level changes.
void thermalTick() {
  static uint32_t last = 0;
  const uint32_t now = millis();
  if (last != 0 && now - last < 1000) return;
  last = now ? now : 1;

  const int t = (int)lroundf(temperatureRead());
  if (tempSamples == 0) { tempHist[0] = tempHist[1] = tempHist[2] = t; }
  else { tempHist[0] = tempHist[1]; tempHist[1] = tempHist[2]; tempHist[2] = t; }
  if (tempSamples < 255) tempSamples++;
  chipTempC = thermal::median3(tempHist[0], tempHist[1], tempHist[2]);

  fpsLast = (uint8_t)min<uint32_t>(255, nStream - nStreamSnap);
  nStreamSnap = nStream;

  bool cutoffChanged = false;
  if (THERMAL_CUTOFF) {
    if (!streamStopped && chipTempC >= kCutoffStopC) {
      streamStopped = true;
      cutoffBelowSince = 0;
      cutoffChanged = true;
      cameraOff();
      Serial.printf("[cutoff] stream stopped at %dC\n", chipTempC);
    } else if (streamStopped) {
      if (chipTempC > kCutoffResumeC) {
        cutoffBelowSince = 0;
      } else if (cutoffBelowSince == 0) {
        cutoffBelowSince = now ? now : 1;
      } else if (now - cutoffBelowSince >= kCutoffResumeHoldMs) {
        streamStopped = false;
        cutoffBelowSince = 0;
        cutoffChanged = true;
        nextStreamAt = millis();
        Serial.printf("[cutoff] stream resumed at %dC\n", chipTempC);
      }
    }
  }

  const thermal::State next = thermal::step(therm, chipTempC, now);
  const bool changed = next.level != therm.level;
  const thermal::Level before = therm.level;
  therm = next;
  Serial.printf("[temp] %dC median level=%s\n", chipTempC, levelName(therm.level));
  if (changed) {
    Serial.printf("[thermal] %s -> %s at %dC\n", levelName(before), levelName(therm.level), chipTempC);
    if (!THERMAL_CUTOFF && therm.level == thermal::kCritical) cameraOff();
    nextStreamAt = millis();
  }
  // left CRITICAL (or the cutoff resumed): bring the camera back
  if (!cameraOn && (THERMAL_CUTOFF ? !streamStopped : therm.level != thermal::kCritical)) {
    if (!initCamera()) Serial.println("[thermal] camera re-init failed, retrying");
  }
  if (changed || cutoffChanged) {
    sendStreamState();
    sendStatus(); lastStatus = millis();
  }
}

}  // namespace

void setup() {
  Serial.begin(115200);
  delay(3000);
  Serial.println("==== V2 SOFTAP BENCH ====");
  Serial.printf("[boot] heap=%u psram=%u temp=%.1fC\n", ESP.getFreeHeap(), ESP.getFreePsram(),
                temperatureRead());
  pinMode(kPinButton, INPUT_PULLUP);

  tx = (uint8_t*)ps_malloc(kTxBytes);
  if (!tx || !initCamera()) {
    Serial.println("[boot] FAILED: camera or tx buffer");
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

  WiFi.onEvent([](arduino_event_id_t, arduino_event_info_t) { apJoined = true; },
               ARDUINO_EVENT_WIFI_AP_STACONNECTED);
  WiFi.onEvent([](arduino_event_id_t, arduino_event_info_t) { apLeft = true; },
               ARDUINO_EVENT_WIFI_AP_STADISCONNECTED);
  WiFi.mode(WIFI_AP);
  if (!WiFi.softAP(ssid, pass, kChannel, 0, 1)) {  // WPA2, fixed channel, max 1 client
    Serial.println("[boot] softAP FAILED");
    return;
  }
  ws.begin();
  ws.onEvent(onEvent);
  Serial.printf("[ap] AP hazir ssid=%s channel=%u max_clients=1 port=%u path=/ws\n", ssid, kChannel,
                kPort);
}

void loop() {
  ws.loop();
  if (apJoined) { apJoined = false; Serial.printf("[wifi] station joined rssi=%d dBm\n", stationRssi()); }
  if (apLeft) { apLeft = false; Serial.println("[wifi] station left"); }
  streamTick();
  housekeeping();
  buttonTick();
  serialTick();
  thermalTick();
}
