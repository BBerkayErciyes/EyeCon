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
- [ ] **SKT okuma** (gerçek ambalaj; tarih cümlesi okuma bittikten SONRA gelir, okumayı kesmez; günlükte `[EXPIRY] sonuç=... sınıf=... süre=...`, tarih/metin YOK) - etiketli SKT ("SKT 12.05.2027" ya da "Son Kullanma Tarihi"): "Okunan son kullanma tarihi ... Okuma hatası olabilir; etiketi kontrol edin." (`sonuç=expiry`). Geçmiş bir tarihte "Okunan tarih geçmiş görünüyor." (`pastDue`).
- [ ] Üretim + SKT birlikte (ÜRETİM / MFG / PRD ve SKT / EXP aynı yüzde): söylenen tarih SKT olmalı, üretim tarihi asla SKT diye söylenmemeli.
- [ ] Tek etiketsiz tarih (anahtar kelime yok): "Bir tarih okundu, ama son kullanma tarihi olduğu belli değil." (`sonuç=unknown`); iki etiketsiz tarihte "Birden fazla tarih okundu..." (`ambiguous`).
- [ ] Ay/yıl biçimleri ("05/27", "05.2027", "MAY 2027"): ayın son günü kabul edilir (cümlede gün söylenmez); aynı ayın içindeki tarih "geçmiş" denmemeli.
- [ ] Buruşuk ve parlak yüzey: OCR yanlış okuyabilir (basamak karışması, kayan harf). Sonuç yanlışsa not edin; cümle her zaman "etiketi kontrol edin" demeli ve hiçbir durumda "güvenli" / "sorun yok" gibi güvence vermemeli.

## 4. Models, variants and resolution (`[BENCH]`)
- [ ] Build with the four variants in `mobile_app/assets/models/variants/` (`yolo26n_int8`, `yolo26n_w8a32`, `yolo26s_int8`, `yolo26s_w8a32`).
      Developer panel -> "Model dosyası (varyant)" lists exactly those files with their sizes (and "Profil varsayılanı (variants/yolo26n_w8a32)" first).
- [ ] **Profiles by power mode** (docs `vision_evaluation.md` section 7): "Otomatik (güç moduna göre)" is on by default. Start the assistant in Home or Full:
      `[DETECT] model:` shows `variants/yolo26n_w8a32 (profil balanced [otomatik: mod=...]`. Stop, switch to Saver, Start: `variants/yolo26n_int8 (profil fast ...`.
      Low battery override (< 15 %) at Start: `fast` as well. While running, cycle the mode with the triple press: the model must NOT change until the next Start.
- [ ] Turn "Otomatik" off, pick "Doğru (yolo26s w8a32, elle)", Start: `profil accurate [elle]`; check dropped frames (`atlanan`/`framesOverwritten` in `[METRICS]`) at ~400 ms.
      Turn "Otomatik" on again: accurate is released (never chosen by a mode).
- [ ] **File identity** (after the loader fix, docs §6.6): run **Benchmark: model** for the default and for `variants/yolo26n_int8`. Each prints
      `[MODEL] yüklendi: ...` and `[BENCH] model: asset=... sha256=...`. The two `sha256` values must differ
      (`34dd4c3b...` default, `e49c16c7...` variant) and the files under `.../eyecon_models/` must have different names.
- [ ] **Tüm modeller (model)** forward, then again with **Ters sıra** on: compare the `özet` rows. A file that is slower only when it runs late
      points to thermal throttling, not to the model. Note the `t+Ns` of the slow rows.
- [ ] **Aynı kareyi tüm modellerle karşılaştır** on a scene with a known false positive (e.g. the microwave): read the `[COMPARE] tablo:` rows and
      the `yalnızca bazı modellerde:` line to see which models invent it.
- [ ] **Model ölçümü** (developer panel, assistant stopped): keep scene, distance and light fixed; phone on the charger and cold (not just after a long run).
      Tap **Kare yakala** (the frame stays in memory, only `WxH` is shown), then **Ölç**: 4 variants forward, then reversed (3 warm-up + 15 timed each).
      The first measurement after app start is thrown away: run **Ölç** twice and keep the second table (cold start inflates the first variant).
      A variant that is slower only in one round points to warm-up/thermal, not to the model. Note false detections (microwave, person) in the `sınıflar` column.
      **Panoya kopyala** and paste the Markdown table into the Trello card; `[MODEL-BENCH]` lines carry only variant names, round and numbers.
- [ ] For each variant: select it, run **Benchmark: model** (assistant stopped). Check `varyant=variants/<name>` matches the selection and `giriş=640x640`.
      Paste the `[BENCH] özet:` rows into the table in `docs/vision_evaluation.md` §6.2 (header once from `özet-başlık`).
- [ ] **Benchmark: kamera** with `Orta`, then `Yüksek`, for the default and for one `s` variant: compare `yakalama`, `çıkarım`, `kare=WxH`, top conf.
- [ ] A variant loads in the live assistant: select `yolo26s_int8`, Başlat; the log shows `[DETECT] model: variants/yolo26s_int8 (dosya: assets/models/variants/...`
      and boxes are in the right place (the files are layout-compatible by test, not yet by phone). Select "Profil varsayılanı" to go back.
- [ ] Confidence scale (optional): switch **Güven ölçeğini uygula** on for an INT8 file; `[DETECT]` lines show `ölçek=1.15`/`1.08`; the same scene
      should reach about the same `>=medium`/`>=high` counts as `w8a32`. It is off after every app start.
- [ ] Fill the tables in `docs/vision_evaluation.md` §6. The default stays `fast` / `Orta` / scale off until you decide.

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
