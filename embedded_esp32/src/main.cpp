// EyeCon gözlük firmware'i (Seeed XIAO ESP32-S3 Sense).
//
// Akış:
//  - İki VL53L1X (sol/sağ) sürekli ölçer; her ölçüm telefona TOF olarak gider.
//  - En yakın mesafe kTriggerMm altındaysa JPEG kare gönderilir (aynı anda tek
//    kare uçuşta; telefonun FRAME_DONE'ı veya zaman aşımı beklenir).
//  - Mesafe kReflexMm altındaysa telefonu beklemeden o taraftaki motor titrer.
//    Wi-Fi kopsa bile kullanıcı korumasız kalmaz; telefonun HAPTIC komutları
//    bu uyarıyı bastıramaz.
//  - Telefondan gelen HAPTIC / CAPTURE_REQUEST / FRAME_DONE işlenir.
//
// Not: Arduino-ESP32 2.x C++11 modunda derler; varsayılan üye başlatıcılı
// struct'lara süslü parantezle atama yapılmaz. Global `link` adı POSIX
// `link()` ile çakıştığından bağlantı nesnesi `phone` olarak adlandırıldı.

#include <Arduino.h>
#include <WiFi.h>

#include "camera.h"
#include "config.h"
#include "haptics.h"
#include "link.h"
#include "protocol.h"
#include "tof_sensors.h"

namespace {

struct SideState {
  bool seen;
  proto::RangeStatus status;
  uint16_t distanceMm;
  uint32_t atMs;
};

TofSensors tof;
Haptics haptics;
Link phone;

SideState latest[2] = {};
bool reflexActive[2] = {false, false};

bool cameraReady = false;
uint32_t frameSequence = 0;
uint32_t lastFrameAtMs = 0;
bool frameInFlight = false;
uint32_t inFlightSequence = 0;
uint32_t inFlightSinceMs = 0;

int8_t pendingCapture = -1;  // -1: istek yok, aksi halde proto::Resolution
uint32_t lastStatusAtMs = 0;

// Kareyi başlıkla birleştirmek için yeniden kullanılan tampon (PSRAM).
uint8_t* frameBuffer = nullptr;
size_t frameBufferCapacity = 0;

uint16_t freshDistance(const SideState& state, uint32_t now) {
  const bool fresh = state.seen && now - state.atMs <= cfg::kReadingMaxAgeMs;

  return fresh && state.status == proto::kValid ? state.distanceMm
                                                 : proto::kNoDistance;
}

uint16_t nearestDistance(uint32_t now) {
  const uint16_t left = freshDistance(latest[proto::kLeft], now);
  const uint16_t right = freshDistance(latest[proto::kRight], now);

  return left < right ? left : right;
}

bool ensureFrameBuffer(size_t needed) {
  if (needed <= frameBufferCapacity) return true;

  uint8_t* grown = static_cast<uint8_t*>(ps_malloc(needed));

  if (grown == nullptr) grown = static_cast<uint8_t*>(malloc(needed));
  if (grown == nullptr) return false;

  free(frameBuffer);
  frameBuffer = grown;
  frameBufferCapacity = needed;

  return true;
}

void sendTof(proto::Side side, const TofReading& reading) {
  uint8_t message[proto::kTofLength];
  const size_t size = proto::encodeTof(message, sizeof(message), side,
                                       reading.status, reading.distanceMm,
                                       millis());

  phone.sendBinary(message, size);
}

void updateReflex(proto::Side side, uint32_t now) {
  const uint16_t distance = freshDistance(latest[side], now);
  const uint16_t threshold =
      reflexActive[side] ? cfg::kReflexReleaseMm : cfg::kReflexMm;
  const bool close = distance != proto::kNoDistance && distance < threshold;

  reflexActive[side] = close;
  haptics.setReflex(side, close);
}

// Her loop turunda çalışır (yalnızca yeni ölçümde değil): okuma bayatlarsa
// veya sensör düşerse refleks takılı kalmaz.
void updateReflexes() {
  const uint32_t now = millis();

  for (const proto::Side side : proto::kAllSides) updateReflex(side, now);
}

void pollSensors() {
  for (const proto::Side side : proto::kAllSides) {
    TofReading reading;

    if (!tof.poll(side, reading)) continue;

    const uint32_t now = millis();

    latest[side].seen = true;
    latest[side].status = reading.status;
    latest[side].distanceMm = reading.distanceMm;
    latest[side].atMs = now;

    sendTof(side, reading);
  }
}

bool sendFrame(camera_fb_t* frame) {
  const size_t total = proto::kFrameHeaderLength + frame->len;

  if (!ensureFrameBuffer(total)) {
    Serial.println("[cam] kare tamponu ayrilamadi");
    return false;
  }

  const uint32_t now = millis();

  ++frameSequence;
  proto::encodeFrameHeader(frameBuffer, frameBufferCapacity, frameSequence, now,
                           freshDistance(latest[proto::kLeft], now),
                           freshDistance(latest[proto::kRight], now),
                           frame->width, frame->height);
  memcpy(frameBuffer + proto::kFrameHeaderLength, frame->buf, frame->len);

  if (!phone.sendBinary(frameBuffer, total)) return false;

  frameInFlight = true;
  inFlightSequence = frameSequence;
  inFlightSinceMs = now;
  lastFrameAtMs = now;

  return true;
}

void captureAndSend() {
  camera_fb_t* frame = cam::grab();

  if (frame == nullptr) {
    Serial.println("[cam] kare alinamadi");
    return;
  }

  sendFrame(frame);
  esp_camera_fb_return(frame);
}

void maybeSendTriggeredFrame() {
  if (!cameraReady || !phone.connected()) return;

  const uint32_t now = millis();

  if (frameInFlight && now - inFlightSinceMs >= cfg::kFrameAckTimeoutMs) {
    frameInFlight = false;  // onay gelmedi; devam et
  }

  if (frameInFlight) return;
  if (frameSequence > 0 && now - lastFrameAtMs < cfg::kFrameMinIntervalMs) return;
  if (nearestDistance(now) >= cfg::kTriggerMm) return;

  captureAndSend();
}

void handleCaptureRequest() {
  if (pendingCapture < 0) return;

  const proto::Resolution resolution =
      static_cast<proto::Resolution>(pendingCapture);
  pendingCapture = -1;

  if (!cameraReady || !phone.connected()) return;

  if (cam::setResolution(resolution)) {
    captureAndSend();
    cam::restoreDefault();
  }
}

void sendStatus() {
  const uint32_t now = millis();

  if (now - lastStatusAtMs < cfg::kStatusIntervalMs || !phone.connected()) {
    return;
  }

  lastStatusAtMs = now;

  uint8_t message[proto::kStatusLength];
  const size_t size = proto::encodeStatus(
      message, sizeof(message), cfg::kBatteryUnknown,
      static_cast<int8_t>(WiFi.RSSI()));

  phone.sendBinary(message, size);
}

}  // namespace

void setup() {
  Serial.begin(115200);
  delay(300);
  Serial.printf("\n[eyecon] %s\n", cfg::kFirmwareVersion);

  haptics.begin();

  if (!tof.begin()) {
    Serial.println("[eyecon] UYARI: hicbir ToF sensoru baslatilamadi");
  }

  cameraReady = cam::begin();

  phone.onHaptic = [](const proto::HapticCommand& command) {
    haptics.play(command.side, command.pattern, command.intensity,
                 command.durationMs);
  };
  phone.onCaptureRequest = [](proto::Resolution resolution) {
    pendingCapture = static_cast<int8_t>(resolution);
  };
  phone.onFrameDone = [](uint32_t sequence) {
    if (frameInFlight && sequence == inFlightSequence) frameInFlight = false;
  };
  phone.onConnectionChanged = [](bool connected) {
    // Yeni bağlantıda eski uçuştaki kare artık anlamsız.
    frameInFlight = false;

    // Telefon komutlarını durdur ki motor takılı kalmasın (refleks sürer).
    // Wi-Fi kopması da Link::stopSocket üzerinden buraya düşer.
    if (!connected) haptics.stopAll();
    Serial.printf("[eyecon] telefon baglantisi: %s\n",
                  connected ? "var" : "yok");
  };

  phone.begin();
}

void loop() {
  phone.loop();
  pollSensors();
  updateReflexes();
  haptics.update();
  maybeSendTriggeredFrame();
  handleCaptureRequest();
  sendStatus();
  tof.maintain();

  delay(1);  // Wi-Fi ve diğer görevlere zaman bırak
}
