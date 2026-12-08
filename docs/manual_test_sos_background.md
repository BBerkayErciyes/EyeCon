# Manual test: SOS with the screen off (Android)

Goal: with the screen off and the phone in a pocket, a 3-second hold on a glasses button starts a call to the
emergency contact, without anyone touching the phone.

What makes this work (so you know what is being tested):

| Piece | Where |
|---|---|
| Foreground service (`connectedDevice`, ongoing notification, partial wake lock) keeps the process and CPU alive | `EyeconForegroundService.kt`, started on **Başlat**, stopped on **Durdur** |
| Link, `ModeController`, button and SOS handling keep running in the Dart isolate | `AssistantController`, `ButtonActionController`, `SosController` |
| The call is placed natively with `TelecomManager.placeCall` (needs `CALL_PHONE`), no Activity required | `EmergencyCaller.kt` |
| Permissions are explained out loud before the system dialog | `BackgroundPermissionCoordinator` |

## Requirements

- Android 10 or newer (Android 13+ also shows a notification permission dialog). A real phone with a SIM that can place calls.
- A debug or release build installed (`flutter run --release`).
- A second phone (or a number you can watch) as the emergency contact.
- Optional: USB debugging for the `adb` checks at the end.

## One-time setup

1. Open **Ayarlar** (gear icon). Enter a name and the second phone's number, tap **Kaydet ve doğrula**, confirm the dialog.
   - Android asks for the phone permission now. Choose **Allow**.
2. In the phone's system settings, set EyeCon's battery usage to **Unrestricted** (or "Don't optimise"). Manufacturers
   with aggressive task killers (Xiaomi, Huawei, Oppo, Samsung "sleeping apps") also need "autostart / run in background"
   enabled. Without this the service can be killed regardless of the foreground notification.

## Test A: available today (mock sensors, no glasses needed)

Uses the `SOS (20 sn sonra, ekran kapalı testi)` scenario, which delivers a SOS event 20 seconds after Başlat.

1. Run with
   `flutter run --release --dart-define=EYECON_ENV=mock --dart-define=EYECON_REAL_CALL=true`
   (the second define makes the mock environment place a real call instead of recording it).
2. In the Developer panel, pick **SOS (20 sn sonra, ekran kapalı testi)**.
3. Tap **Başlat**.
   - Expected, spoken: the notification-permission explanation (first run on Android 13+), then the system dialog; tap **Allow**.
   - Expected: a persistent notification "EyeCon çalışıyor" appears. "Asistan hazır." is spoken.
4. Press the power button to turn the screen off and put the phone in your pocket. Wait.
5. After about 20 seconds:
   - **Expected:** the phone places a call to the emergency contact; the second phone rings. The screen may turn on for the call.
6. Hang up. Unlock, tap **Durdur**. The notification disappears.

Note: without `EYECON_REAL_CALL=true` the mock environment records the number instead of calling. Everything else in
Test A (service, screen-off timers, event delivery) is real either way.

## Test B: with the glasses (needs the v2 transport, not implemented yet)

1. Run with `EYECON_ENV=device`, pair as described in the device docs, tap **Başlat**, confirm the connection is announced.
2. Screen off, phone in the pocket, glasses on.
3. Hold a glasses button for 3 seconds.
   - **Expected:** the glasses play the SOS feedback haptic; within a few seconds the contact's phone rings.
4. Repeat with the app swiped away from the recents screen (see "Known limits": this is expected to fail today).

## Pass / fail checklist

| # | Check | Pass |
|---|---|---|
| 1 | Spoken explanation precedes the notification permission dialog (first run, Android 13+) | |
| 2 | Persistent notification visible after Başlat, gone after Durdur | |
| 3 | Spoken explanation precedes the phone permission dialog (only if the permission is missing and a contact is saved) | |
| 4 | Screen off for 60 s: the app still reacts (Test A: the SOS arrives on time, ±2 s) | |
| 5 | Call starts with the screen off and no touch | |
| 6 | Deny the phone permission: the dialer opens with the number (works only while the app is visible; with the screen off nothing is dialled and the failure is announced) | |
| 7 | Durdur stops the service (`adb shell dumpsys activity services com.example.mobile_app` shows no `EyeconForegroundService`) | |

## Diagnosing a failure

```
adb logcat -s Telecom:V ActivityManager:I
adb shell dumpsys activity services com.example.mobile_app
adb shell dumpsys telecom | findstr /i "call"
adb shell dumpsys deviceidle | findstr /i eyecon
```

- No notification after Başlat: notification permission denied (Android 13+) or the service start was refused; the app announces nothing
  in that case, check logcat for `ForegroundServiceStartNotAllowedException`.
- Service present but the event never arrives: the OEM froze the app; revisit battery settings.
- `placeCall` throws `SecurityException`: `CALL_PHONE` was revoked; the native code falls back to the dialer.

## Known limits

- **Swiping the app out of recents** destroys the Flutter engine with the Activity. The foreground service keeps the process, but
  the Dart side is gone, so SOS handling stops until the app is opened again. A cached `FlutterEngine` owned by the service would
  fix this; it is not done yet.
- **Phone camera mode** (`EYECON_ENV=phone`) cannot capture frames while the screen is off on Android 11+ (a `camera` foreground
  service type would be needed). Glasses mode is unaffected because frames come from the glasses.
- The partial wake lock keeps the CPU awake for the whole session; it costs battery. Measure it during the field test.
- iOS has no equivalent: the app is suspended in the background (risk R2 in `architecture_plan.md`), and the call always needs
  the user's confirmation.
