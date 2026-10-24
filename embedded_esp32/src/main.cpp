// EyeCon gözlük firmware'i (Seeed XIAO ESP32-S3 Sense).
//
// İki görev:
//  - Güvenlik görevi (CPU1, öncelik 3, 10 ms): iki VL53L1X'i okur, yakın engel
//    refleksini hesaplar ve motorları sürer. Task WDT'ye kayıtlıdır; 1 sn
//    takılırsa cihaz resetlenir. Ağa ve kameraya hiç dokunmaz.
//  - loop() (CPU1, öncelik 1): Wi-Fi/WebSocket ve kamera. Kütüphaneler burada
//    saniyelerce bloklayabilir; güvenlik görevi bundan etkilenmez.
//
// Akış:
//  - Her ölçüm telefona TOF olarak gider (loop, en son ölçümü gönderir).
//  - En yakın mesafe kTriggerMm altındaysa JPEG kare gönderilir (aynı anda tek
//    kare uçuşta; telefonun FRAME_DONE'ı veya zaman aşımı beklenir).
//  - Mesafe kReflexMm altındaysa telefonu beklemeden o taraftaki motor titrer.
//    Wi-Fi kopsa veya takılsa bile kullanıcı korumasız kalmaz; telefonun HAPTIC
//    komutları bu uyarıyı bastıramaz.
//  - Telefondan gelen HAPTIC komutları güvenlik görevine kuyrukla iletilir.
//
// Görevler arası paylaşım yalnızca iki yoldandır: `latest` (spinlock ile) ve
// `hapticQueue`. TofSensors ve Haptics yalnızca güvenlik görevine aittir.
//
// Not: Arduino-ESP32 2.x C++11 modunda derler; varsayılan üye başlatıcılı
// struct'lara süslü parantezle atama yapılmaz. Global `link` adı POSIX
// `link()` ile çakıştığından bağlantı nesnesi `phone` olarak adlandırıldı.

#include <Arduino.h>
#include <WiFi.h>
#include <esp_task_wdt.h>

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
  uint32_t sequence;  // her yeni ölçümde artar; loop gönderilmemişi buradan bilir
};

struct HapticRequest {
  bool stop;  // true: telefon komutlarını durdur (bağlantı koptu)
  proto::HapticCommand command;
};

// --- Güvenlik görevine ait ---
TofSensors tof;
Haptics haptics;
bool reflexActive[2] = {false, false};

// --- Görevler arası paylaşılan ---
portMUX_TYPE stateLock = portMUX_INITIALIZER_UNLOCKED;
SideState latest[2] = {};
QueueHandle_t hapticQueue = nullptr;

// --- loop()'a ait ---
Link phone;
uint32_t sentSequence[2] = {0, 0};

bool cameraReady = false;
uint32_t frameSequence = 0;
uint32_t lastFrameAtMs = 0;
bool frameInFlight = false;
uint32_t inFlightSequence = 0;
uint32_t inFlightSinceMs = 0;

int8_t pendingCapture = -1;  // -1: istek yok, aksi halde proto::Resolution
uint32_t lastStatusAtMs = 0;

// Kareyi başlıkla birleştirmek için yeniden kullanılan tampon (yalnızca PSRAM;
// dahili RAM'e düşmek Wi-Fi yığınını aç bırakır).
uint8_t* frameBuffer = nullptr;
size_t frameBufferCapacity = 0;

uint16_t freshDistance(const SideState& state, uint32_t now) {
  const bool fresh = state.seen && now - state.atMs <= cfg::kReadingMaxAgeMs;

  return fresh && state.status == proto::kValid ? state.distanceMm
                                                 : proto::kNoDistance;
}

void snapshot(SideState out[2]) {
  portENTER_CRITICAL(&stateLock);
  out[proto::kLeft] = latest[proto::kLeft];
  out[proto::kRight] = latest[proto::kRight];
  portEXIT_CRITICAL(&stateLock);
}

// ===================== Güvenlik görevi =====================

void updateReflex(proto::Side side, const SideState& state, uint32_t now) {
  const uint16_t distance = freshDistance(state, now);
  const uint16_t threshold =
      reflexActive[side] ? cfg::kReflexReleaseMm : cfg::kReflexMm;
  const bool close = distance != proto::kNoDistance && distance < threshold;

  reflexActive[side] = close;
  haptics.setReflex(side, close);
}

void pollSensors() {
  for (const proto::Side side : proto::kAllSides) {
    TofReading reading;

    if (!tof.poll(side, reading)) continue;

    const uint32_t now = millis();

    portENTER_CRITICAL(&stateLock);
    latest[side].seen = true;
    latest[side].status = reading.status;
    latest[side].distanceMm = reading.distanceMm;
    latest[side].atMs = now;
    ++latest[side].sequence;
    portEXIT_CRITICAL(&stateLock);
  }
}

void drainHapticRequests() {
  HapticRequest request;

  while (xQueueReceive(hapticQueue, &request, 0) == pdTRUE) {
    if (request.stop) {
      haptics.stopAll();
    } else {
      haptics.play(request.command.side, request.command.pattern,
                   request.command.intensity, request.command.durationMs);
    }
  }
}

void safetyTask(void*) {
  // Arduino çekirdeği TWDT'yi 5 sn ile başlatır; süreyi kısalt (panik = reset)
  // ve bu görevi izlemeye al.
  esp_task_wdt_init(cfg::kWdtTimeoutS, true);
  esp_task_wdt_add(nullptr);

  TickType_t wakeAt = xTaskGetTickCount();

  for (;;) {
    pollSensors();

    // Her turda (yalnızca yeni ölçümde değil): okuma bayatlarsa veya sensör
    // düşerse refleks takılı kalmaz.
    const uint32_t now = millis();
    SideState states[2];

    snapshot(states);

    for (const proto::Side side : proto::kAllSides) {
      updateReflex(side, states[side], now);
    }

    drainHapticRequests();
    haptics.update();
    tof.maintain();

    esp_task_wdt_reset();
    vTaskDelayUntil(&wakeAt, pdMS_TO_TICKS(cfg::kSafetyPeriodMs));
  }
}

// Güvenlik görevini asla bekletmez: kuyruk doluysa istek düşer.
void requestHaptic(const HapticRequest& request) {
  xQueueSend(hapticQueue, &request, 0);
}

// ===================== loop() tarafı =====================

uint16_t nearestDistance(const SideState states[2], uint32_t now) {
  const uint16_t left = freshDistance(states[proto::kLeft], now);
  const uint16_t right = freshDistance(states[proto::kRight], now);

  return left < right ? left : right;
}

bool ensureFrameBuffer(size_t needed) {
  if (needed <= frameBufferCapacity) return true;

  const size_t capacity = needed > cfg::kFrameBufferBytes ? needed
                                                         : cfg::kFrameBufferBytes;
  uint8_t* grown = static_cast<uint8_t*>(ps_malloc(capacity));

  if (grown == nullptr) return false;

  free(frameBuffer);
  frameBuffer = grown;
  frameBufferCapacity = capacity;

  return true;
}

// Bekleyen en son ölçümleri gönderir. loop bloklandıysa ara ölçümler atlanır;
// telefon için yalnızca en güncel olanın anlamı vardır.
void sendPendingTof(const SideState states[2]) {
  for (const proto::Side side : proto::kAllSides) {
    const SideState& state = states[side];

    if (!state.seen || state.sequence == sentSequence[side]) continue;

    sentSequence[side] = state.sequence;

    uint8_t message[proto::kTofLength];
    const size_t size = proto::encodeTof(message, sizeof(message), side,
                                         state.status, state.distanceMm,
                                         state.atMs);

    phone.sendBinary(message, size);
  }
}

bool sendFrame(camera_fb_t* frame) {
  const size_t total = proto::kFrameHeaderLength + frame->len;

  if (!ensureFrameBuffer(total)) {
    Serial.println("[cam] kare tamponu ayrilamadi");
    return false;
  }

  const uint32_t now = millis();
  SideState states[2];

  snapshot(states);

  ++frameSequence;
  proto::encodeFrameHeader(frameBuffer, frameBufferCapacity, frameSequence, now,
                           freshDistance(states[proto::kLeft], now),
                           freshDistance(states[proto::kRight], now),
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

void maybeSendTriggeredFrame(const SideState states[2]) {
  if (!cameraReady || !phone.connected()) return;

  const uint32_t now = millis();

  if (frameInFlight && now - inFlightSinceMs >= cfg::kFrameAckTimeoutMs) {
    frameInFlight = false;  // onay gelmedi; devam et
  }

  if (frameInFlight) return;
  if (frameSequence > 0 && now - lastFrameAtMs < cfg::kFrameMinIntervalMs) return;
  if (nearestDistance(states, now) >= cfg::kTriggerMm) return;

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

  // Görev başlamadan önce: bundan sonra ToF ve motorlara yalnızca güvenlik
  // görevi dokunur.
  haptics.begin();

  if (!tof.begin()) {
    Serial.println("[eyecon] UYARI: hicbir ToF sensoru baslatilamadi");
  }

  hapticQueue = xQueueCreate(cfg::kHapticQueueLength, sizeof(HapticRequest));

  if (hapticQueue == nullptr ||
      xTaskCreatePinnedToCore(safetyTask, "safety", cfg::kSafetyTaskStack,
                              nullptr, cfg::kSafetyTaskPriority, nullptr,
                              cfg::kSafetyTaskCore) != pdPASS) {
    // Güvenlik görevi olmadan cihaz kullanılamaz; yeniden dene.
    Serial.println("[eyecon] HATA: guvenlik gorevi baslatilamadi, reset");
    delay(100);
    ESP.restart();
  }

  cameraReady = cam::begin();

  if (cameraReady && !ensureFrameBuffer(cfg::kFrameBufferBytes)) {
    Serial.println("[cam] UYARI: kare tamponu PSRAM'de ayrilamadi");
  }

  phone.onHaptic = [](const proto::HapticCommand& command) {
    HapticRequest request;
    request.stop = false;
    request.command = command;
    requestHaptic(request);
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
    if (!connected) {
      HapticRequest request = {};
      request.stop = true;
      requestHaptic(request);
    }

    Serial.printf("[eyecon] telefon baglantisi: %s\n",
                  connected ? "var" : "yok");
  };

  phone.begin();
}

void loop() {
  phone.loop();

  SideState states[2];

  snapshot(states);
  sendPendingTof(states);
  maybeSendTriggeredFrame(states);
  handleCaptureRequest();
  sendStatus();

  delay(1);  // Wi-Fi ve diğer görevlere zaman bırak
}
