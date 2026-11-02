# What must be checked on the phone

Everything below is implemented and unit/widget tested, but only a real device can confirm it. Use a **release** build on the Redmi Note 9
(`flutter run --release`) and `adb logcat -s flutter` (or a file copy of it) for the `[FRAME]`, `[OCR]`, `[BARCODE]` and `[BENCH]` lines.
Report anything that differs; a few log lines are enough.

## 1. Orientation (portrait)
- [ ] App stays portrait when the phone is rotated.
- [ ] `[FRAME]` lines: `dik=WxH` has **height > width**; note `exif=` and `döndürülen=` (either the plugin reports EXIF and we rotate, or
      `exif=-` and `döndürülen=0°`). Both are fine; sideways `dik=` is not.
- [ ] The live preview is upright and the boxes sit on the objects (left/right correct).
- [ ] Text and barcode reading work with the phone held upright.

## 2. Detection accuracy (needs `docs/vision_evaluation.md` §3)
- [ ] Boxes below 40 % are not drawn and drawn boxes show a percentage; the developer switch **Tüm tespitleri göster** draws the faint 20-40 % candidates (no percentage). `[DETECT]` lines show `ham` vs `overlay` counts and the thresholds.
- [ ] Point at a microwave/oven: no spoken "mikrodalga". If it is confident (>= 0.45) and stable you hear a generic **"engel"** with vibration.
- [ ] A person/chair at medium confidence is announced as **"muhtemelen ..."**; a clear one by name.
- [ ] A close object (< 0.5 m) is announced immediately (no 2-of-3 wait).
- [ ] Single press / **Tanı** does not read 0.2-0.3 junk ("Tanınan bir şey yok.").
- [ ] Take the ~20 photos, fill `ai_vision_models/photos/labels.csv`, run `compare_models.py` and set `classHighConfidence`.

## 3. Reading (text and barcode)
- [ ] Text: read top-to-bottom, left column before right column on a two-column page.
- [ ] Obstacle chatter is held while reading; a Danger warning still cuts in; after reading, obstacle announcements resume.
- [ ] Nothing to read -> "Metin bulunamadı."; a product barcode / QR code -> "Barkod: 8 6 9 ..." / "QR kod: ...".
- [ ] Logs: `[OCR] ... konuşuldu=true kesildi=false`, `[BARCODE] ...`.

## 4. Models and resolution (`[BENCH]`)
- [ ] Developer panel: **Benchmark: model** for `fast` (record `çıkarım` and `toplam` p50/p95, RSS).
- [ ] Export `yolo26s_int8.tflite` etc. with `ai_vision_models/COLAB.md`, copy to `mobile_app/assets/models/variants/`, rebuild, select
      `Dengeli`, benchmark again. If the file is missing the app says the vision model could not load; select `Hızlı` again.
- [ ] **Benchmark: kamera** with `Orta`, then `Yüksek`: compare `yakalama`, `çıkarım`, frame size and the quality line on the same scene.
- [ ] Fill the table in `docs/vision_evaluation.md` §6. Default stays `fast`/`Orta` until you decide.

## 5. First-run setup (onboarding)
- [ ] Fresh install (or Settings -> **Kurulumu yeniden çalıştır**): the explanation is spoken on every step.
- [ ] Camera and notification permission dialogs appear after "Devam"; denying camera is announced and does not block setup.
- [ ] Battery step opens the system "allow" dialog (or the battery-optimisation settings page). After allowing, setup says "Pil ayarı tamam."
- [ ] Glasses step saves SSID/passphrase (invalid values are explained); "Atla" skips it.
- [ ] After "Bitir" or "Kurulumu atla" the next app start goes straight to the home screen.
- [ ] With the app in the background and the screen off for a few minutes, the foreground service survives
      ([`manual_test_sos_background.md`](manual_test_sos_background.md)).

## 6. Home screen and settings
- [ ] "Son sonuç" shows the last object/text/barcode result; **Tekrar oku** repeats it.
- [ ] "Son etkinlikler" lists the latest events with times.
- [ ] TalkBack reads every card and big button sensibly (status card, last result, activity, buttons).
- [ ] Settings -> **Çalışma modu**: Ev/Tasarruf/Tam; a rejected choice is explained.

## 7. Glasses (only when firmware v2 exists)
- [ ] Join the SoftAP, HELLO/HELLO_ACK, `MODE_STATE`, STATUS shown in the status card (battery %, signal).
- [ ] Low battery (< 15 %) and critical (< 5 %) are spoken once each (hysteresis 18 % / 8 %).
- [ ] Single / double / triple press and the 5 s SOS hold behave as in `device_mode_e2e_test.dart`.
- [ ] Firmware v2, the S1 network spike and the SOS-on-hardware tests are still open (see `architecture_plan.md` §0).
