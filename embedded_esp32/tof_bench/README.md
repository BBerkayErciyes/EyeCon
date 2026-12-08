# tof_bench — ToF bring-up and raw distance

Scans the I2C bus once at boot (identifies a VL53L1X / VL53L0X at 0x29), then reads raw
VL53L1X distance (Pololu `VL53L1X` 1.3.1, Medium mode, 33 ms budget, ~20 readings/s,
I2C 100 kHz; see note below). On init failure or a 500 ms read timeout it prints `ERR <reason>` and
retries init every 2 s. No Wi-Fi, camera or secrets.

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

`pio run` compiles and links, but exits 1 at the `firmware.bin` packing step
(SCons `TypeError: unsupported operand type(s) for +: '_Null' and 'str'`). `v2_softap_bench`
packs fine with the same venv; the only difference is that its `platformio.ini` sets
flash/partition options this one lacks. That is an UNVERIFIED guess. Workaround: build the
image with esptool and flash it by hand (run from `embedded_esp32/tof_bench`, port COM5):

```
pio run                      # compiles and links; ignore the final packing error
../../.venv/Scripts/python.exe ~/.platformio/packages/tool-esptoolpy/esptool.py --chip esp32s3 elf2image --flash_mode qio --flash_freq 80m --flash_size 8MB --elf-sha256-offset 0xb0 -o .pio/build/tof_bench/firmware.bin .pio/build/tof_bench/firmware.elf
../../.venv/Scripts/python.exe ~/.platformio/packages/tool-esptoolpy/esptool.py --chip esp32s3 --port COM5 --baud 460800 write_flash --flash_mode qio --flash_freq 80m --flash_size 8MB 0x0 .pio/build/tof_bench/bootloader.bin 0x8000 .pio/build/tof_bench/partitions.bin 0xe000 ~/.platformio/packages/framework-arduinoespressif32/tools/partitions/boot_app0.bin 0x10000 .pio/build/tof_bench/firmware.bin
pio device monitor -b 115200
```

If the board does not enter download mode by itself, hold BOOT while plugging in USB.

## Expected output

At boot (once):
```
Scan 0x08..0x77:
  found 0x29
  0x29 model regs: L1X[0x010F]=0xEACC L0X[0xC0]=0xFB -> VL53L1X
```
Then ~20 lines per second:
```
mm=312 status=range valid sigRate=3.10 ambient=0.05
```

- VL53L1X: register 0x010F (16-bit address) reads 0xEACC.
- VL53L0X: register 0xC0 reads 0xEE.
- Otherwise `unknown`; `no devices` means check wiring/power.

## I2C clock

The sketch runs at 100 kHz (`kI2cClockHz` in `src/main.cpp`). At 400 kHz the boot scan
still found the sensor, but reads failed with `i2cRead returned Error -1` and every
`init()` retry failed. That was on the unsoldered breadboard setup; the cause (wiring,
pull-ups or the sensor) is unverified. At 100 kHz reads work.

## Test procedure

Flat, matte target (white paper on a wall), sensor facing it squarely. Note a few
`mm` / `status` / `sigRate` lines at each step:

1. 5 cm
2. 30 cm
3. 1 m
4. 2 m
5. Nothing in front (open space, nothing within ~4 m): one reading.

## Live viewer

`../../.venv/Scripts/python.exe live_view.py` (optional `--port COM5`) shows the latest
distance, a 0-3000 mm bar and min/max/avg of the last 20 valid readings. Ctrl+C exits.
Close any serial monitor first; only one program can hold COM5.
