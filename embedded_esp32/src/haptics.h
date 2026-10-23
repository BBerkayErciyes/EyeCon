#pragma once

#include <Arduino.h>

#include "protocol.h"

/// Sol/sağ titreşim motorları (DRV8833). Engellemeyen durum makinesi:
/// `update()` her loop turunda çağrılmalıdır.
class Haptics {
 public:
  void begin();

  /// Çalan deseni yenisiyle değiştirir.
  void play(proto::Side side, uint8_t pattern, uint8_t intensity,
            uint16_t durationMs);

  /// Yalnızca ilgili motor boştaysa başlatır (refleks için; deseni sürekli
  /// baştan başlatmamak adına).
  void playIfIdle(proto::Side side, uint8_t pattern, uint8_t intensity,
                  uint16_t durationMs);

  void stopAll();

  void update();

 private:
  struct Channel {
    int pinIn1;
    int pinIn2;
    uint8_t ledc;
    bool active;
    bool outputOn;
    uint8_t pattern;
    uint8_t intensity;
    uint16_t durationMs;
    uint32_t startedAt;
  };

  Channel channels_[2] = {};

  void start(Channel& channel, uint8_t pattern, uint8_t intensity,
             uint16_t durationMs);
  void stop(Channel& channel);
  void write(Channel& channel, bool on);

  static bool patternIsOn(uint8_t pattern, uint32_t elapsedMs);
};
