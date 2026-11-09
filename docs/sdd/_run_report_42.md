# Prompt 42 çalışma raporu (katılımsız)

Davranış değişikliği yok; `lib/` altında kod değişikliği yok; mevcut test değişikliği yok (sıfır). Demo dalı / etiketi'ne dokunulmadı. Hiçbir aşama atlanmadı.

## Aşamalar
| Aşama | Durum | Commit |
|---|---|---|
| 1 Test düzeltmesi (`glasses_sim_liveness_characterization_test.dart`: yalnız kendi başlattığı rig durdurulur) | tamamlandı; 3 ardışık koşuda kararlı | `7883cad` |
| 2 SDD iddia doğrulaması → `09_sdd_claims_verification.md` | tamamlandı | `b48dca9` |
| 3 Sınıf gerçekleri → `10_class_facts.md` | tamamlandı | `75412d6` |
| 4 İzlenebilirlik → `11_traceability.md` (tüm 177 yol var olan dosyalara çözüldü) | tamamlandı | `ae34abd` |
| 5 Kapsam → `tools/coverage_summary.py`, `test_coverage_report.md` | tamamlandı (koşu ~3 dk) | `d251d82` |
| 6 LOC raporu | tamamlandı | `99800f3` |
| 7 Son kontrol | `flutter analyze` temiz; 1377 test yeşil | bu rapor |

## Aşama 2: YANLIŞ ve KISMEN bulgular (SDD'de düzeltilecek)
- **#1 YANLIŞ:** ToF ~66 ms değil. v1 ürün yazılımı 50 ms (`embedded_esp32/src/config.h:41-42`), protokol yan başına 100 ms; 66 ms SRS hedefi (15 Hz).
- **#5 YANLIŞ:** güven eşiği 0,5 değil (medium 0,40 / high 0,60: `detection_policy.dart:106-107`); "en fazla 3 nesne" yok (engel raporu başına 2: `obstacle_reporter.dart:47,92`; tanıma 5: `recognition_controller.dart:20`); sıra "en tehlikeli önce", en yakın değil (`obstacle_announcement_policy.dart:91-104`). Model: varsayılan yolo26n, `accurate` profil yolo26s (`model_profile.dart:4-6`).
- **#2 KISMEN:** 2,0 m doğru (`config.h:47`); 2,5 m yeniden silahlanma eşiği, titreşim durdurma değil; gözlükte refleks 0,5 m'de başlar / 0,6 m'de bırakılır (`config.h:48-49`); "200 ms" bulunamadı.
- **#3 KISMEN:** 3 sn bekleme burst bitiminden sonradır, "tanıma"ya bağlı değildir (`device_protocol_v2.md:92`).
- **#6 KISMEN:** eşleme doğru (+ üçlü basış = mod döngüsü); "300 ms çift-basış penceresi" depoda **doğrulanamadı**.
- **#9 KISMEN:** tekrar gözlük tarafında, bağlantı başına en çok 10; anonsta terim "onaylanmış".
- **#11 KISMEN:** barkod numarası yalnız RecognitionRecord'da; EventLog yalnız tür / biçim / uzunluk / sorgu sonucu.
- **#12 KISMEN:** üst üste binmez, ama yüksek öncelikli anons konuşanı keser; 4 sn tekrar bastırma.
- **#13 KISMEN:** "both" yalnız iki yan aynı seviyedeyse.
- **#14 KISMEN:** "Tekrar oku" son **kaydedilen** sonucun özetini söyler (son konuşulanı değil).
- **#15 KISMEN:** SSID `Device` tablosunda, parola Keystore'da (ayarlar tablosunda değil).
- **DOĞRU:** #4, #7, #8, #10.

## Aşama 3: sınıf adı / ilişki farkları
- Tablo adları ≠ sınıf adları: `RecognitionResult`→`RecognitionRecord`, `EventLog`→`EventLogEntry`, `Device`→`DeviceRecord`.
- `ModeController` var (domain); `ModeObserver` (uygulama) ve `ModePort` ayrı.
- **UserSettings tek satırlık genel ayardır** (`id = 1`); cihaza ait değildir. `UserSettings.active_device_id` sütunu şemada var (`app_database.dart:92`) ama FK değil ve kodda **hiç kullanılmıyor**.
- `EventLog.device_id` ve `RecognitionResult.device_id` şemada Device'a FK (`:118`, `:129`) ama depolar bu sütunları **yazmıyor**; değerleri hep NULL.
- SDD'de eksik olabilecek sınıflar: `WebSocketClientLink`, `DeviceSignalSource`, `AssistantController`, `ObstacleReporter`, `ProductLookupController` / `DetectorArbiter`.

## Aşama 4: izlenebilirlik boşlukları
- Testsiz UC yok; boşluklar testin türünde: ML Kit okuyucular (kapsam %0) ve model yöneticisi (~%9) ile gerçek çıkarım; `EmergencyCaller.kt` ve `NetworkJoiner.kt` için Kotlin testi yok (UC-02, UC-07); gerçek Wi-Fi kaybı simülatörde taklit edilemez.
- Ekransız: UC-06 ve «include» Capture and Send Image.
- UC-08'in testi iki dosyaya dağınık; `replay` anahtarı için ayrı test yok.
- `docs/sdd/` altında UC-06, UC-08 ve Ayarlar için ayrı akış sayfası yok.

## Aşama 5: kapsam
- **Toplam satır kapsamı: %93,2** (7225 yürütülebilir satırın 6734'ü). Katman: presentation 96,3; app 92,2; application 97,4; domain 95,4; data 86,0.
- En düşük 5 dosya: `data/ocr/mlkit_text_reader.dart` %0,0; `data/ocr/mlkit_barcode_reader.dart` %0,0; `data/vision/vision_model_manager.dart` %8,8; `app/providers/bench_providers.dart` %56,7; `data/phone/emergency_call_adapters.dart` %68,0.
- `coverage/` zaten `.gitignore`'da (`mobile_app/.gitignore:34`); commit'e girmedi. 13 `lib` dosyası lcov'da yok (soyut port dosyaları, `main.dart` vb.).

## Aşama 6: LOC (`scripts/count_loc.py`, 1377 test notu ile)
- Dart lib 16,06 KDSI (177 dosya); Dart test 23,84 KDSI (119); Kotlin 0,41; mock_esp32 6,05 (19); Python 2,42 (13); **toplam 48,79 KDSI**. (`tools/coverage_summary.py` betik kategorisinin dışında kaldı: `scripts`, `tools/model_eval`, `ai_vision_models` ölçülür.)

## Test sayısı ve değişiklikler
- `flutter test`: **1377** (önce 1377; bu görevde yeni test eklenmedi, yalnız bir testin kurulumu düzeltildi). Simülatör: 190 (`dart test`, `tools/mock_esp32`).
- Değiştirilen **mevcut** test: yok. Düzeltilen test dosyası: Prompt 41'de eklediğim `glasses_sim_liveness_characterization_test.dart` (Aşama 1'de istenen düzeltme).

## Dikkat çekenler
- `tools/mock_esp32` için `dart analyze` bir uyarı veriyor: `test/half_open_test.dart:6` kullanılmayan import (yukarı akıştan geliyor, dokunulmadı).
- Doğrulanamayanlar: titreşimin 200 ms içinde başlaması, gözlüğün 300 ms çift-basış penceresi, v2 ürün yazılımının ToF aralığı (hepsi firmware / donanım).
