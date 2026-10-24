#include "haptics.h"

#include "config.h"

namespace {

// Kamera XCLK'ı LEDC kanal 0 / zamanlayıcı 0'ı kullanır; çakışmamak için
// motorlar 4-5. kanallarda (zamanlayıcı 2).
constexpr uint8_t kLedcLeft = 4;
constexpr uint8_t kLedcRight = 5;
constexpr uint32_t kPwmFrequencyHz = 20000;  // duyulmaz
constexpr uint8_t kPwmResolutionBits = 8;

// Refleks her zaman tam güçte ve telefon desenlerinden ayırt edilebilir.
constexpr uint8_t kReflexPattern = proto::kRapid;
constexpr uint8_t kReflexDuty = 255;

}  // namespace

void Haptics::begin() {
  pinMode(cfg::kPinMotorSleep, OUTPUT);
  digitalWrite(cfg::kPinMotorSleep, HIGH);

  channels_[proto::kLeft] = {cfg::kPinMotorLeftIn1, cfg::kPinMotorLeftIn2,
                             kLedcLeft, false, false, 0, 0, 0, 0, 0, 0};
  channels_[proto::kRight] = {cfg::kPinMotorRightIn1, cfg::kPinMotorRightIn2,
                              kLedcRight, false, false, 0, 0, 0, 0, 0, 0};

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
  const uint32_t now = millis();

  for (const proto::Side target : proto::kAllSides) {
    if (side != proto::kBoth && side != target) continue;

    Channel& channel = channels_[target];

    channel.commandActive = durationMs > 0;
    channel.pattern = pattern;
    channel.intensity = intensity;
    channel.durationMs = durationMs;
    channel.commandStartedAt = now;

    apply(channel, now);
  }
}

void Haptics::setReflex(proto::Side side, bool active) {
  Channel& channel = channels_[side];

  if (channel.reflexActive == active) return;

  const uint32_t now = millis();

  channel.reflexActive = active;
  if (active) channel.reflexStartedAt = now;

  apply(channel, now);
}

void Haptics::stopAll() {
  const uint32_t now = millis();

  for (Channel& channel : channels_) {
    channel.commandActive = false;
    apply(channel, now);
  }
}

void Haptics::update() {
  const uint32_t now = millis();

  for (Channel& channel : channels_) apply(channel, now);
}

void Haptics::apply(Channel& channel, uint32_t now) {
  if (channel.commandActive &&
      now - channel.commandStartedAt >= channel.durationMs) {
    channel.commandActive = false;
  }

  uint8_t duty = 0;

  if (channel.reflexActive) {
    // Refleksin kapalı fazında da komut deseni araya girmez.
    if (patternIsOn(kReflexPattern, now - channel.reflexStartedAt)) {
      duty = kReflexDuty;
    }
  } else if (channel.commandActive &&
             patternIsOn(channel.pattern, now - channel.commandStartedAt)) {
    duty = channel.intensity;
  }

  if (duty == channel.duty) return;

  channel.duty = duty;
  ledcWrite(channel.ledc, duty);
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
