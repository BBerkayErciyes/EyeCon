#include "haptics.h"

#include "config.h"

namespace {

// Kamera XCLK'ı LEDC kanal 0 / zamanlayıcı 0'ı kullanır; çakışmamak için
// motorlar 4-5. kanallarda (zamanlayıcı 2).
constexpr uint8_t kLedcLeft = 4;
constexpr uint8_t kLedcRight = 5;
constexpr uint32_t kPwmFrequencyHz = 20000;  // duyulmaz
constexpr uint8_t kPwmResolutionBits = 8;

}  // namespace

void Haptics::begin() {
  pinMode(cfg::kPinMotorSleep, OUTPUT);
  digitalWrite(cfg::kPinMotorSleep, HIGH);

  channels_[proto::kLeft] = {cfg::kPinMotorLeftIn1, cfg::kPinMotorLeftIn2,
                             kLedcLeft, false, false, 0, 0, 0, 0};
  channels_[proto::kRight] = {cfg::kPinMotorRightIn1, cfg::kPinMotorRightIn2,
                              kLedcRight, false, false, 0, 0, 0, 0};

  for (Channel& channel : channels_) {
    pinMode(channel.pinIn2, OUTPUT);
    digitalWrite(channel.pinIn2, LOW);

    ledcSetup(channel.ledc, kPwmFrequencyHz, kPwmResolutionBits);
    ledcAttachPin(channel.pinIn1, channel.ledc);
    ledcWrite(channel.ledc, 0);
  }
}

void Haptics::play(proto::Side side, uint8_t pattern, uint8_t intensity,
                   uint16_t durationMs) {
  if (side != proto::kRight) start(channels_[proto::kLeft], pattern, intensity, durationMs);
  if (side != proto::kLeft) start(channels_[proto::kRight], pattern, intensity, durationMs);
}

void Haptics::playIfIdle(proto::Side side, uint8_t pattern, uint8_t intensity,
                         uint16_t durationMs) {
  if (side != proto::kRight && !channels_[proto::kLeft].active) {
    start(channels_[proto::kLeft], pattern, intensity, durationMs);
  }

  if (side != proto::kLeft && !channels_[proto::kRight].active) {
    start(channels_[proto::kRight], pattern, intensity, durationMs);
  }
}

void Haptics::stopAll() {
  for (Channel& channel : channels_) stop(channel);
}

void Haptics::update() {
  const uint32_t now = millis();

  for (Channel& channel : channels_) {
    if (!channel.active) continue;

    const uint32_t elapsed = now - channel.startedAt;

    if (elapsed >= channel.durationMs) {
      stop(channel);
      continue;
    }

    const bool on = patternIsOn(channel.pattern, elapsed);

    if (on != channel.outputOn) write(channel, on);
  }
}

void Haptics::start(Channel& channel, uint8_t pattern, uint8_t intensity,
                    uint16_t durationMs) {
  channel.active = durationMs > 0;
  channel.pattern = pattern;
  channel.intensity = intensity;
  channel.durationMs = durationMs;
  channel.startedAt = millis();

  write(channel, channel.active && patternIsOn(pattern, 0));
}

void Haptics::stop(Channel& channel) {
  channel.active = false;
  write(channel, false);
}

void Haptics::write(Channel& channel, bool on) {
  channel.outputOn = on;
  ledcWrite(channel.ledc, on ? channel.intensity : 0);
}

// Desen zaman çizelgeleri (ms):
//   pulse        : 0-150 açık
//   doublePulse  : 0-100 açık, 100-180 kapalı, 180-280 açık
//   rapid        : 120 ms periyot, ilk 60 ms açık
//   continuous   : süre boyunca açık
bool Haptics::patternIsOn(uint8_t pattern, uint32_t elapsedMs) {
  switch (pattern) {
    case proto::kPulse:
      return elapsedMs < 150;
    case proto::kDoublePulse:
      return elapsedMs < 100 || (elapsedMs >= 180 && elapsedMs < 280);
    case proto::kRapid:
      return (elapsedMs % 120) < 60;
    case proto::kContinuous:
      return true;
    default:
      return false;
  }
}
