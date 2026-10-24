#pragma once

#include <Arduino.h>
#include <VL53L1X.h>

#include "protocol.h"

struct TofReading {
  proto::RangeStatus status;
  uint16_t distanceMm;  // geçerli değilse proto::kNoDistance
};

/// Aynı I2C hattında iki VL53L1X. Açılışta XSHUT ile sırayla uyandırılıp
/// farklı adreslere taşınırlar (sol 0x30, sağ 0x31).
/// `begin()` dışındaki tüm çağrılar yalnızca güvenlik görevinden yapılır.
class TofSensors {
 public:
  /// En az bir sensör hazırsa true. Başarısız olanlar `maintain()` ile
  /// periyodik olarak yeniden denenir.
  bool begin();

  /// Taraf için yeni bir ölçüm varsa true döner ve `out`u doldurur.
  bool poll(proto::Side side, TofReading& out);

  bool isReady(proto::Side side) const { return ready_[side]; }

  /// Hazır olmayan (hiç başlamamış veya çalışırken düşmüş) sensörleri
  /// yeniden başlatmayı dener.
  void maintain();

 private:
  VL53L1X sensors_[2];
  bool ready_[2] = {false, false};
  uint32_t lastDataMs_[2] = {0, 0};
  uint32_t lastAttemptMs_ = 0;
  uint8_t nextRetry_ = 0;

  bool initSensor(proto::Side side);
  /// I2C hatası veya veri kesilmesinde: sensörü XSHUT ile kapatır,
  /// `maintain()` yeniden başlatır.
  void markLost(proto::Side side, const char* reason);
  static proto::RangeStatus mapStatus(VL53L1X::RangeStatus status);
};
