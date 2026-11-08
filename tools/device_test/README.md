# device_test: run the device-mode phone test without typing commands

Drives the real app on a USB-connected Android phone against the ESP32 mock and checks the ToF
announcements. Needs the `[TTS]` and `[POLICY]` debug log lines (debug builds only).

## Prerequisites
- `adb` on PATH, phone authorized (`adb devices`). Xiaomi/MIUI: Developer options -> "USB debugging
  (Security settings)" must be on, or `adb shell input tap` is refused. The scripts here never tap.
- `flutter`, `dart`, `python` on PATH. Camera permission granted (`adb shell pm grant com.example.mobile_app android.permission.CAMERA`).
- Start the assistant once by hand (Başlat); the app restores the running state on later launches.

## Run (all commands from the repo root, same shell, `export OUT=out`)
1. Mock:   `python tools/device_test/mockwrap.py streaming &`  (log: `$OUT/mock.log`, commands: append to `$OUT/cmd.txt`)
2. Phone reaches the PC mock through USB: `adb reverse tcp:8765 tcp:8765`
3. App:    `cd mobile_app && flutter run -d <id> --dart-define=EYECON_ENV=device --dart-define=EYECON_NET=none --dart-define=EYECON_DEVICE_URI=ws://127.0.0.1:8765/ws > ../$OUT/app_device.log 2>&1`
   (wait for "Gözlük bağlandı" in the log)
4. Test:   `python tools/device_test/harness.py tools/device_test/seq_d.py`
   The harness sends each command, then waits until no new `[TTS]` line for 3 s (event-based sync) and prints the
   `[TTS]`, `[POLICY]` and `[REPORTER]` lines. Compare with `docs/tof_announcement_expectations.md`.
5. Helpers: `tools/device_test/ui.sh` (UI text + bounds), `tools/device_test/shot.sh <name>` (screenshot).
6. Cleanup: send `quit` to the mock (`echo quit >> $OUT/cmd.txt`), stop flutter (`q`), `adb reverse --remove-all`.

Notes: do not read `[TTS]` timing off fixed sleeps: one utterance takes 2-3 s and two sides are spoken one
after the other. "Silent" checks must happen less than 10 s after the last announcement of that side.
