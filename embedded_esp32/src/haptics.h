#pragma once

#include <Arduino.h>

#include "protocol.h"

/// Sol/sağ titreşim motorları (DRV8833). Engellemeyen durum makinesi.
/// İş parçacığı güvenli DEĞİLDİR: `begin()` dışındaki tüm çağrılar yalnızca
/// güvenlik görevinden yapılır (telefon komutları oraya kuyrukla iletilir).
///
/// Her motorda iki katman vardır:
///  - refleks: ToF yakın engel uyarısı; açıkken çıkışı TAMAMEN o belirler.
///  - komut: telefondan gelen HAPTIC deseni; yalnızca refleks kapalıyken
///    duyulur. Refleks sürerken gelen komut saklanır, refleks bitince
///    (süresi dolmadıysa) devam eder.
class Haptics {
 public:
  void begin();

  /// Telefon komutu: o taraftaki komut desenini yenisiyle değiştirir.
  /// Refleksi asla bastıramaz.
  void play(proto::Side side, uint8_t pattern, uint8_t intensity,
            uint16_t durationMs);

  /// Yakın engel uyarısını açar/kapatır (en yüksek öncelik).
  void setReflex(proto::Side side, bool active);

  /// Telefon komutlarını durdurur (bağlantı kopunca). Refleks etkilenmez;
  /// Wi-Fi yokken de engel uyarısı çalışmaya devam eder.
  void stopAll();

  void update();

 private:
  struct Channel {
    int pinIn1;
    int pinIn2;
    uint8_t ledc;
    bool commandActive;
    bool reflexActive;
    uint8_t pattern;
    uint8_t intensity;
    uint16_t durationMs;
    uint32_t commandStartedAt;
    uint32_t reflexStartedAt;
    uint8_t duty;
  };

  Channel channels_[2] = {};

  void apply(Channel& channel, uint32_t now);

  static bool patternIsOn(uint8_t pattern, uint32_t elapsedMs);
};
