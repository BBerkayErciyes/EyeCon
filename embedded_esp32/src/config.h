#pragma once

#include <Arduino.h>

// Wi-Fi bilgileri secrets.h içindedir (git'te izlenmez). Örnek: secrets.example.h
#if __has_include("secrets.h")
#include "secrets.h"
#else
#error "src/secrets.h yok: secrets.example.h dosyasını secrets.h olarak kopyalayıp doldurun."
#endif

namespace cfg {

constexpr char kFirmwareVersion[] = "eyecon-fw-0.1.0";

// --- Ağ: telefon hotspot açar ve WebSocket sunucusudur; adres = ağ geçidi ---
constexpr uint16_t kServerPort = 8765;
constexpr char kServerPath[] = "/ws";
constexpr uint32_t kWifiRetryMs = 5000;
constexpr uint32_t kWsReconnectMs = 2000;
constexpr uint32_t kWsPingMs = 15000;
constexpr uint32_t kWsPongTimeoutMs = 3000;
constexpr uint8_t kWsMissedPongs = 2;

// --- Pinler (XIAO ESP32-S3 Sense) ---
// Kamera (GPIO 10-18, 38-40, 47-48), PDM mikrofon (41-42) ve SD (21) pinlerine
// dokunulmaz. Kablolamanız farklıysa yalnızca bu bölümü değiştirin.
constexpr int kPinI2cSda = 5;         // D4
constexpr int kPinI2cScl = 6;         // D5
constexpr int kPinXshutLeft = 1;      // D0  (sol VL53L1X XSHUT)
constexpr int kPinXshutRight = 2;     // D1  (sağ VL53L1X XSHUT)
constexpr int kPinMotorLeftIn1 = 3;   // D2  (DRV8833 AIN1, PWM)
constexpr int kPinMotorLeftIn2 = 4;   // D3  (DRV8833 AIN2, LOW)
constexpr int kPinMotorRightIn1 = 7;  // D8  (DRV8833 BIN1, PWM)
constexpr int kPinMotorRightIn2 = 8;  // D9  (DRV8833 BIN2, LOW)
constexpr int kPinMotorSleep = 9;     // D10 (DRV8833 nSLEEP, HIGH = açık)

// --- VL53L1X ---
constexpr uint8_t kAddressLeft = 0x30;
constexpr uint8_t kAddressRight = 0x31;
constexpr uint32_t kTofTimingBudgetUs = 50000;  // ~20 Hz
constexpr uint32_t kTofPeriodMs = 50;
constexpr uint32_t kTofReinitMs = 1000;
constexpr uint32_t kTofStaleMs = 500;  // bu süre veri gelmezse sensör düşmüş sayılır

// --- Tetikleme ve güvenlik ---
constexpr uint16_t kTriggerMm = 2000;        // altında kare gönder
constexpr uint16_t kReflexMm = 500;          // altında telefonu beklemeden titret
constexpr uint16_t kReflexReleaseMm = 600;   // titremeyi bırakma eşiği (histerezis)
constexpr uint32_t kReadingMaxAgeMs = 300;   // bundan eski ToF okuması geçersiz
constexpr uint32_t kFrameMinIntervalMs = 600;
constexpr uint32_t kFrameAckTimeoutMs = 1000;

// --- Güvenlik görevi (ToF + refleks + motorlar) ---
// loop() (ağ + kamera, öncelik 1) saniyelerce bloklansa bile bu görev
// kendi periyodunda döner. Wi-Fi yığını CPU0'da olduğundan CPU1'e sabitlenir.
constexpr uint32_t kSafetyPeriodMs = 10;
constexpr UBaseType_t kSafetyTaskPriority = 3;
constexpr uint32_t kSafetyTaskStack = 4096;
constexpr BaseType_t kSafetyTaskCore = 1;
constexpr uint32_t kWdtTimeoutS = 1;   // görev bu süre takılırsa cihaz resetlenir
constexpr UBaseType_t kHapticQueueLength = 8;

// --- Kamera ---
constexpr int kJpegQuality = 12;  // 0-63, düşük = daha iyi kalite
// SVGA JPEG tamponu (800x600/5) + başlık; açılışta PSRAM'de bir kez ayrılır.
constexpr size_t kFrameBufferBytes = 96 * 1024 + 64;

// --- Durum bildirimi ---
constexpr uint32_t kStatusIntervalMs = 5000;
constexpr uint8_t kBatteryUnknown = 255;

}  // namespace cfg
