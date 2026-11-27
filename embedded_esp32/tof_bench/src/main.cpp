// ToF I2C bring-up: scan the bus every 2 s and identify a sensor at 0x29.
#include <Arduino.h>
#include <Wire.h>

static const int kSdaPin = 5;  // XIAO ESP32S3 D4
static const int kSclPin = 6;  // XIAO ESP32S3 D5
static const uint8_t kToFAddr = 0x29;

// Reads one byte from a VL53L0X-style 8-bit register. Returns -1 on error.
static int readReg8(uint8_t addr, uint8_t reg) {
  Wire.beginTransmission(addr);
  Wire.write(reg);
  if (Wire.endTransmission(false) != 0) return -1;
  if (Wire.requestFrom(addr, static_cast<uint8_t>(1)) != 1) return -1;
  return Wire.read();
}

// Reads a 16-bit value from a VL53L1X-style 16-bit register address. Returns -1 on error.
static int readReg16(uint8_t addr, uint16_t reg) {
  Wire.beginTransmission(addr);
  Wire.write(static_cast<uint8_t>(reg >> 8));
  Wire.write(static_cast<uint8_t>(reg & 0xFF));
  if (Wire.endTransmission(false) != 0) return -1;
  if (Wire.requestFrom(addr, static_cast<uint8_t>(2)) != 2) return -1;
  int hi = Wire.read();
  int lo = Wire.read();
  return (hi << 8) | lo;
}

static void identifyToF() {
  int l1 = readReg16(kToFAddr, 0x010F);
  int l0 = readReg8(kToFAddr, 0xC0);
  Serial.printf("  0x29 model regs: L1X[0x010F]=0x%04X L0X[0xC0]=0x%02X -> ",
                l1 < 0 ? 0 : l1, l0 < 0 ? 0 : l0);
  if (l1 == 0xEACC) {
    Serial.println("VL53L1X");
  } else if (l0 == 0xEE) {
    Serial.println("VL53L0X");
  } else {
    Serial.println("unknown");
  }
}

static void scanBus() {
  Serial.println("Scan 0x08..0x77:");
  int found = 0;
  bool toFFound = false;
  for (uint8_t addr = 0x08; addr <= 0x77; addr++) {
    Wire.beginTransmission(addr);
    if (Wire.endTransmission() == 0) {
      Serial.printf("  found 0x%02X\n", addr);
      found++;
      if (addr == kToFAddr) toFFound = true;
    }
  }
  if (found == 0) Serial.println("  no devices");
  if (toFFound) identifyToF();
}

void setup() {
  Serial.begin(115200);
  delay(1500);
  Wire.begin(kSdaPin, kSclPin, 100000);
  Serial.println("tof_bench: I2C bring-up (SDA=GPIO5, SCL=GPIO6, 100 kHz)");
}

void loop() {
  scanBus();
  delay(2000);
}
