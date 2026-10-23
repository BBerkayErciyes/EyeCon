#include "protocol.h"

#include <string.h>

namespace proto {
namespace {

inline void putU16(uint8_t* p, uint16_t v) {
  p[0] = static_cast<uint8_t>(v & 0xFF);
  p[1] = static_cast<uint8_t>(v >> 8);
}

inline void putU32(uint8_t* p, uint32_t v) {
  for (int i = 0; i < 4; i++) p[i] = static_cast<uint8_t>((v >> (8 * i)) & 0xFF);
}

inline uint16_t getU16(const uint8_t* p) {
  return static_cast<uint16_t>(p[0] | (p[1] << 8));
}

inline uint32_t getU32(const uint8_t* p) {
  return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) |
         (static_cast<uint32_t>(p[2]) << 16) | (static_cast<uint32_t>(p[3]) << 24);
}

}  // namespace

size_t encodeHello(uint8_t* out, size_t capacity, const char* firmware) {
  const size_t textLength = strlen(firmware);
  const size_t total = 2 + textLength;

  if (capacity < total) return 0;

  out[0] = kTypeHello;
  out[1] = kVersion;
  memcpy(out + 2, firmware, textLength);

  return total;
}

size_t encodeTof(uint8_t* out, size_t capacity, Side side, RangeStatus status,
                 uint16_t distanceMm, uint32_t deviceMs) {
  if (capacity < kTofLength) return 0;

  out[0] = kTypeTof;
  out[1] = side;
  out[2] = status;
  putU16(out + 3, distanceMm);
  putU32(out + 5, deviceMs);

  return kTofLength;
}

size_t encodeFrameHeader(uint8_t* out, size_t capacity, uint32_t sequence,
                         uint32_t deviceMs, uint16_t tofLeftMm,
                         uint16_t tofRightMm, uint16_t width, uint16_t height) {
  if (capacity < kFrameHeaderLength) return 0;

  out[0] = kTypeFrame;
  putU32(out + 1, sequence);
  putU32(out + 5, deviceMs);
  putU16(out + 9, tofLeftMm);
  putU16(out + 11, tofRightMm);
  putU16(out + 13, width);
  putU16(out + 15, height);

  return kFrameHeaderLength;
}

size_t encodeStatus(uint8_t* out, size_t capacity, uint8_t batteryPercent,
                    int8_t rssiDbm) {
  if (capacity < kStatusLength) return 0;

  out[0] = kTypeStatus;
  out[1] = batteryPercent;
  out[2] = static_cast<uint8_t>(rssiDbm);

  return kStatusLength;
}

bool decode(const uint8_t* data, size_t length, Message& out) {
  if (length == 0) return false;

  switch (data[0]) {
    case kTypeHaptic:
      if (length < 6 || data[1] > kBoth || data[2] > kContinuous) return false;

      out.type = Incoming::kHaptic;
      out.haptic.side = static_cast<Side>(data[1]);
      out.haptic.pattern = data[2];
      out.haptic.intensity = data[3];
      out.haptic.durationMs = getU16(data + 4);
      return true;

    case kTypeCaptureRequest:
      if (length < 2 || data[1] > kSvga) return false;

      out.type = Incoming::kCaptureRequest;
      out.resolution = data[1];
      return true;

    case kTypeFrameDone:
      if (length < 5) return false;

      out.type = Incoming::kFrameDone;
      out.frameSequence = getU32(data + 1);
      return true;

    default:
      return false;
  }
}

}  // namespace proto
