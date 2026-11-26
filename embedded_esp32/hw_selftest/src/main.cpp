// EyeCon ESP32-S3 Sense bring-up self-test. Serial output only.
// No Wi-Fi, no ToF, no motors. Pins copied from ../../src/camera.cpp (v1).
#include <Arduino.h>
#include <Wire.h>
#include <algorithm>
#include "esp_camera.h"

namespace {

constexpr int kPinI2cSda = 5;  // D4 (ToF bus in the v1 firmware)
constexpr int kPinI2cScl = 6;  // D5
constexpr int kPinSiod = 40;   // camera SCCB
constexpr int kPinSioc = 39;
constexpr int kFramesPerSize = 20;
constexpr int kDiscard = 3;  // stale frames dropped after a size change
constexpr int kQuality = 12;

void scanBus(TwoWire& bus, const char* name, int sda, int scl) {
  bus.begin(sda, scl, 100000);
  Serial.printf("[i2c] %s sda=%d scl=%d found:", name, sda, scl);
  int count = 0;
  for (uint8_t addr = 1; addr < 127; addr++) {
    bus.beginTransmission(addr);
    if (bus.endTransmission() == 0) {
      Serial.printf(" 0x%02X", addr);
      count++;
    }
  }
  Serial.printf("%s\n", count == 0 ? " (none)" : "");
  bus.end();
}

void memLine(const char* tag) {
  Serial.printf("[mem] %s heap_free=%u heap_total=%u psram_free=%u psram_total=%u\n",
                tag, ESP.getFreeHeap(), ESP.getHeapSize(), ESP.getFreePsram(),
                ESP.getPsramSize());
}

bool cameraInit() {
  camera_config_t c = {};
  c.ledc_channel = LEDC_CHANNEL_0;
  c.ledc_timer = LEDC_TIMER_0;
  c.pin_d0 = 15; c.pin_d1 = 17; c.pin_d2 = 18; c.pin_d3 = 16;
  c.pin_d4 = 14; c.pin_d5 = 12; c.pin_d6 = 11; c.pin_d7 = 48;
  c.pin_xclk = 10; c.pin_pclk = 13; c.pin_vsync = 38; c.pin_href = 47;
  c.pin_sccb_sda = kPinSiod; c.pin_sccb_scl = kPinSioc;
  c.sccb_i2c_port = 1;
  c.pin_pwdn = -1; c.pin_reset = -1;
  c.xclk_freq_hz = 20000000;
  c.pixel_format = PIXFORMAT_JPEG;
  c.frame_size = FRAMESIZE_SVGA;
  c.jpeg_quality = kQuality;
  c.fb_count = 2;
  c.fb_location = CAMERA_FB_IN_PSRAM;
  c.grab_mode = CAMERA_GRAB_LATEST;
  const esp_err_t e = esp_camera_init(&c);
  if (e != ESP_OK) {
    Serial.printf("[cam] init FAILED 0x%x\n", e);
    return false;
  }
  return true;
}

void benchSize(const char* name, framesize_t fs, int w, int h) {
  sensor_t* s = esp_camera_sensor_get();
  s->set_framesize(s, fs);
  s->set_quality(s, kQuality);
  uint32_t ms[kFramesPerSize];
  uint32_t bytes[kFramesPerSize];
  int ok = 0, wrong = 0, fail = 0;

  for (int i = 0; i < kDiscard; i++) {
    camera_fb_t* f = esp_camera_fb_get();
    if (f) esp_camera_fb_return(f);
  }
  for (int i = 0; i < kFramesPerSize; i++) {
    const uint32_t t0 = micros();
    camera_fb_t* f = esp_camera_fb_get();
    const uint32_t dt = micros() - t0;
    if (!f) { fail++; continue; }
    if (f->width != w || f->height != h) wrong++;
    ms[ok] = dt;
    bytes[ok] = f->len;
    ok++;
    esp_camera_fb_return(f);
  }
  if (ok == 0) {
    Serial.printf("[frame] %s no frames (fail=%d)\n", name, fail);
    return;
  }
  std::sort(ms, ms + ok);
  std::sort(bytes, bytes + ok);
  Serial.printf(
      "[frame] %s %dx%d n=%d fail=%d wrongsize=%d time_ms min=%.1f med=%.1f max=%.1f"
      " bytes min=%u med=%u max=%u\n",
      name, w, h, ok, fail, wrong, ms[0] / 1000.0, ms[ok / 2] / 1000.0,
      ms[ok - 1] / 1000.0, bytes[0], bytes[ok / 2], bytes[ok - 1]);
}

void runOnce() {
  Serial.println("==== HW-SELFTEST BEGIN ====");
  Serial.printf("[chip] model=%s rev=%d cores=%d cpu_mhz=%u\n", ESP.getChipModel(),
                ESP.getChipRevision(), ESP.getChipCores(), ESP.getCpuFreqMHz());
  Serial.printf("[chip] flash_bytes=%u psram_bytes=%u sdk=%s\n", ESP.getFlashChipSize(),
                ESP.getPsramSize(), ESP.getSdkVersion());
  Serial.printf("[temp] before=%.1f C\n", temperatureRead());
  memLine("start");

  scanBus(Wire, "Wire(ToF bus)", kPinI2cSda, kPinI2cScl);
  scanBus(Wire1, "Wire1(camera SCCB, before init, no XCLK)", kPinSiod, kPinSioc);

  if (cameraInit()) {
    sensor_t* s = esp_camera_sensor_get();
    Serial.printf("[cam] detected pid=0x%04X (OV2640=0x2642) midh=0x%02X midl=0x%02X\n",
                  s->id.PID, s->id.MIDH, s->id.MIDL);
    memLine("after_cam_init");
    benchSize("QVGA", FRAMESIZE_QVGA, 320, 240);
    benchSize("VGA", FRAMESIZE_VGA, 640, 480);
    benchSize("SVGA", FRAMESIZE_SVGA, 800, 600);
    esp_camera_deinit();
  }
  memLine("end");
  Serial.printf("[temp] after=%.1f C\n", temperatureRead());
  Serial.println("==== HW-SELFTEST END ====");
}

}  // namespace

void setup() {
  Serial.begin(115200);
  delay(3000);
}

void loop() {
  runOnce();
  delay(10000);
}
