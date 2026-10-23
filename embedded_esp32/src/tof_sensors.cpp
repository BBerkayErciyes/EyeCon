#include "tof_sensors.h"

#include <Wire.h>

#include "config.h"

namespace {

int xshutPin(proto::Side side) {
  return side == proto::kLeft ? cfg::kPinXshutLeft : cfg::kPinXshutRight;
}

uint8_t address(proto::Side side) {
  return side == proto::kLeft ? cfg::kAddressLeft : cfg::kAddressRight;
}

}  // namespace

bool TofSensors::begin() {
  // İkisi de kapalıyken başla; aksi halde varsayılan adreste çakışırlar.
  for (const proto::Side side : proto::kAllSides) {
    pinMode(xshutPin(side), OUTPUT);
    digitalWrite(xshutPin(side), LOW);
  }

  delay(10);

  Wire.begin(cfg::kPinI2cSda, cfg::kPinI2cScl);
  Wire.setClock(400000);

  for (const proto::Side side : proto::kAllSides) {
    ready_[side] = initSensor(side);
    Serial.printf("[tof] %s: %s\n", side == proto::kLeft ? "sol" : "sag",
                  ready_[side] ? "hazir" : "BASLATILAMADI");
  }

  lastAttemptMs_ = millis();

  return ready_[proto::kLeft] || ready_[proto::kRight];
}

bool TofSensors::initSensor(proto::Side side) {
  VL53L1X& sensor = sensors_[side];

  // Yalnızca bu sensörü uyandır; diğeri kendi adresinde kalır.
  digitalWrite(xshutPin(side), HIGH);
  delay(10);

  sensor.setBus(&Wire);
  sensor.setTimeout(100);

  if (!sensor.init()) {
    digitalWrite(xshutPin(side), LOW);
    return false;
  }

  sensor.setAddress(address(side));
  sensor.setDistanceMode(VL53L1X::Long);
  sensor.setMeasurementTimingBudget(cfg::kTofTimingBudgetUs);
  sensor.startContinuous(cfg::kTofPeriodMs);

  return true;
}

bool TofSensors::poll(proto::Side side, TofReading& out) {
  if (!ready_[side]) return false;

  VL53L1X& sensor = sensors_[side];

  if (!sensor.dataReady()) return false;

  sensor.read(false);

  out.status = mapStatus(sensor.ranging_data.range_status);
  out.distanceMm = out.status == proto::kValid ? sensor.ranging_data.range_mm
                                                : proto::kNoDistance;

  return true;
}

void TofSensors::maintain() {
  const uint32_t now = millis();

  if (now - lastAttemptMs_ < cfg::kTofReinitMs) return;

  lastAttemptMs_ = now;

  for (const proto::Side side : proto::kAllSides) {
    if (ready_[side]) continue;

    ready_[side] = initSensor(side);

    if (ready_[side]) {
      Serial.printf("[tof] %s sensor yeniden baslatildi\n",
                    side == proto::kLeft ? "sol" : "sag");
    }
  }
}

proto::RangeStatus TofSensors::mapStatus(VL53L1X::RangeStatus status) {
  switch (status) {
    case VL53L1X::RangeValid:
    case VL53L1X::RangeValidMinRangeClipped:
      return proto::kValid;

    case VL53L1X::SigmaFail:
    case VL53L1X::SignalFail:
    case VL53L1X::OutOfBoundsFail:
    case VL53L1X::WrapTargetFail:
      return proto::kOutOfRange;

    default:
      return proto::kInvalid;
  }
}
