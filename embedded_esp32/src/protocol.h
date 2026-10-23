#pragma once

#include <stddef.h>
#include <stdint.h>

// ESP32 <-> telefon ikili protokolü (docs/device_protocol.md). Little-endian.
// Bu dosya Arduino'ya bağımlı değildir.
namespace proto {

constexpr uint8_t kVersion = 1;

constexpr uint8_t kTypeHello = 0x01;
constexpr uint8_t kTypeTof = 0x02;
constexpr uint8_t kTypeFrame = 0x03;
constexpr uint8_t kTypeStatus = 0x04;

constexpr uint8_t kTypeHaptic = 0x81;
constexpr uint8_t kTypeCaptureRequest = 0x82;
constexpr uint8_t kTypeFrameDone = 0x83;

/// Mesafe alanlarında "okuma yok".
constexpr uint16_t kNoDistance = 0xFFFF;

constexpr size_t kTofLength = 9;
constexpr size_t kFrameHeaderLength = 17;
constexpr size_t kStatusLength = 3;

/// 0 sol, 1 sağ (ToF); haptic komutunda 2 = iki motor.
enum Side : uint8_t { kLeft = 0, kRight = 1, kBoth = 2 };

/// Sensör taraması için (C++11 uyumlu aralık döngüsü).
constexpr Side kAllSides[2] = {kLeft, kRight};

enum RangeStatus : uint8_t { kValid = 0, kOutOfRange = 1, kInvalid = 2 };

enum Pattern : uint8_t { kPulse = 0, kDoublePulse = 1, kRapid = 2, kContinuous = 3 };

enum Resolution : uint8_t { kQvga = 0, kVga = 1, kSvga = 2 };

struct HapticCommand {
  Side side;
  uint8_t pattern;
  uint8_t intensity;
  uint16_t durationMs;
};

enum class Incoming : uint8_t { kHaptic, kCaptureRequest, kFrameDone };

struct Message {
  Incoming type;
  HapticCommand haptic;
  uint8_t resolution;
  uint32_t frameSequence;
};

// Kodlayıcılar yazılan bayt sayısını döner; tampon yetersizse 0.
size_t encodeHello(uint8_t* out, size_t capacity, const char* firmware);
size_t encodeTof(uint8_t* out, size_t capacity, Side side, RangeStatus status,
                 uint16_t distanceMm, uint32_t deviceMs);
size_t encodeFrameHeader(uint8_t* out, size_t capacity, uint32_t sequence,
                         uint32_t deviceMs, uint16_t tofLeftMm,
                         uint16_t tofRightMm, uint16_t width, uint16_t height);
size_t encodeStatus(uint8_t* out, size_t capacity, uint8_t batteryPercent,
                    int8_t rssiDbm);

/// Telefondan gelen mesajı çözer; bozuk veya bilinmeyen mesajda false.
bool decode(const uint8_t* data, size_t length, Message& out);

}  // namespace proto
