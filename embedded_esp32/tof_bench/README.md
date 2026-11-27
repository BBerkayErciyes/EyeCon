# tof_bench — ToF I2C bring-up

Minimal sketch: scans the I2C bus every 2 s and identifies a VL53L1X / VL53L0X at 0x29.
No Wi-Fi, camera or secrets.

## Wiring (XIAO ESP32S3 Sense)

| ToF module | XIAO pin        |
|------------|-----------------|
| VIN        | 3V3             |
| GND        | GND             |
| SDA        | D4 (GPIO5)      |
| SCL        | D5 (GPIO6)      |
| XSHUT      | not connected   |
| GPIO1      | not connected   |

## Build / flash

```
cd embedded_esp32/tof_bench
pio run                      # build
pio run -t upload            # flash
pio device monitor -b 115200 # serial monitor
```

## Expected output (every 2 s)

```
Scan 0x08..0x77:
  found 0x29
  0x29 model regs: L1X[0x010F]=0xEACC L0X[0xC0]=0x00 -> VL53L1X
```

- VL53L1X: register 0x010F (16-bit address) reads 0xEACC.
- VL53L0X: register 0xC0 reads 0xEE.
- Otherwise `unknown`; `no devices` means check wiring/power.
