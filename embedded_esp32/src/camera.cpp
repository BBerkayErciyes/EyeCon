#include "camera.h"

#include "config.h"

namespace cam {
namespace {

// Seeed XIAO ESP32-S3 Sense kamera pinleri.
constexpr int kPinXclk = 10;
constexpr int kPinSiod = 40;
constexpr int kPinSioc = 39;
constexpr int kPinY9 = 48;
constexpr int kPinY8 = 11;
constexpr int kPinY7 = 12;
constexpr int kPinY6 = 14;
constexpr int kPinY5 = 16;
constexpr int kPinY4 = 18;
constexpr int kPinY3 = 17;
constexpr int kPinY2 = 15;
constexpr int kPinVsync = 38;
constexpr int kPinHref = 47;
constexpr int kPinPclk = 13;

constexpr int kFrameBufferCount = 2;

// Sensöre son istenen boyut; `grab()` bundan farklı kareleri atar.
framesize_t expected = FRAMESIZE_SVGA;

framesize_t toFramesize(proto::Resolution resolution) {
  switch (resolution) {
    case proto::kQvga:
      return FRAMESIZE_QVGA;
    case proto::kSvga:
      return FRAMESIZE_SVGA;
    case proto::kVga:
    default:
      return FRAMESIZE_VGA;
  }
}

}  // namespace

bool begin() {
  camera_config_t config = {};

  config.ledc_channel = LEDC_CHANNEL_0;
  config.ledc_timer = LEDC_TIMER_0;
  config.pin_d0 = kPinY2;
  config.pin_d1 = kPinY3;
  config.pin_d2 = kPinY4;
  config.pin_d3 = kPinY5;
  config.pin_d4 = kPinY6;
  config.pin_d5 = kPinY7;
  config.pin_d6 = kPinY8;
  config.pin_d7 = kPinY9;
  config.pin_xclk = kPinXclk;
  config.pin_pclk = kPinPclk;
  config.pin_vsync = kPinVsync;
  config.pin_href = kPinHref;
  config.pin_sccb_sda = kPinSiod;
  config.pin_sccb_scl = kPinSioc;
  // ToF sensörleri I2C0'ı (Wire) kullanır; kamera SCCB'si I2C1'e alınır.
  config.sccb_i2c_port = 1;
  config.pin_pwdn = -1;
  config.pin_reset = -1;
  config.xclk_freq_hz = 20000000;
  config.pixel_format = PIXFORMAT_JPEG;
  // JPEG tamponları başlatmadaki boyuta göre ayrılır: en büyük desteklenen
  // çözünürlükle (SVGA) başla, ardından varsayılan VGA'ya in. Aksi halde
  // sonradan istenen SVGA kareler tampona sığmaz.
  config.frame_size = FRAMESIZE_SVGA;
  config.jpeg_quality = cfg::kJpegQuality;
  config.fb_count = kFrameBufferCount;
  config.fb_location = CAMERA_FB_IN_PSRAM;
  config.grab_mode = CAMERA_GRAB_LATEST;

  const esp_err_t error = esp_camera_init(&config);

  if (error != ESP_OK) {
    Serial.printf("[cam] baslatilamadi: 0x%x\n", error);
    return false;
  }

  if (!setResolution(proto::kVga)) {
    Serial.println("[cam] VGA'ya gecilemedi");
    return false;
  }

  return true;
}

camera_fb_t* grab() {
  const resolution_info_t& want = resolution[expected];

  // Boyut değişiminden önce çekilmiş kareler kuyruktaysa (fb_count kadar)
  // atılır. Yalnızca gerçekten bayat kare varsa ek kare beklenir.
  for (int attempt = 0; attempt <= kFrameBufferCount; attempt++) {
    camera_fb_t* frame = esp_camera_fb_get();

    if (frame == nullptr) return nullptr;
    if (frame->width == want.width && frame->height == want.height) return frame;

    esp_camera_fb_return(frame);
  }

  Serial.println("[cam] istenen boyutta kare alinamadi");
  return nullptr;
}

bool setResolution(proto::Resolution resolution) {
  const framesize_t framesize = toFramesize(resolution);

  if (framesize == expected) return true;

  sensor_t* sensor = esp_camera_sensor_get();

  if (sensor == nullptr) return false;
  if (sensor->set_framesize(sensor, framesize) != 0) return false;

  expected = framesize;

  return true;
}

void restoreDefault() { setResolution(proto::kVga); }

}  // namespace cam
