# Test kapsam raporu

Ölçüm: `flutter test --coverage` (`mobile_app`, commit `7883cad` sonrası, 2026-11-09), özet `tools/coverage_summary.py` ile. Yalnız **satır** kapsamıdır (dal kapsamı yok).
`coverage/` klasörü git'e girmez (`mobile_app/.gitignore:34`, `/coverage/`).

## Nasıl çalıştırılır
```
cd mobile_app
flutter test --coverage                 # mobile_app/coverage/lcov.info (yaklaşık 2-3 dk)
cd ..
python tools/coverage_summary.py        # Markdown özet (yalnız standart kütüphane)
python tools/coverage_summary.py --out docs/coverage_tables.md --lowest 15
```
Betik katmanı `lib/` altındaki ilk dizinden alır: `presentation`, `app`, `application`, `domain`, `data`.

Tam paket rastgele sırayla da yeşil olmalıdır (`flutter test --test-randomize-ordering-seed random`). Yeni testler `ProviderContainer` yerine `mobile_app/test/support/test_container.dart` içindeki `makeContainer()` kullanır (`ProviderScope` testleri `...fakeTtsOverrides()` ekler): container `addTearDown` ile kapanır ve `ttsProvider` varsayılan olarak `FakeTts` olur. `test/flutter_test_config.dart` gerçek `flutter_tts` kanalına dokunan testi açık bir iletiyle düşürür; gerçek motor gerçekten gerekiyorsa test `allowRealTts()` çağırır.

## Katman bazında satır kapsamı
| Katman | Dosya | Çalıştırılabilir satır | Kapsanan | Kapsam % |
|---|---:|---:|---:|---:|
| presentation | 19 | 1494 | 1439 | 96.3 |
| app | 20 | 588 | 542 | 92.2 |
| application | 37 | 2026 | 1973 | 97.4 |
| domain | 39 | 1038 | 990 | 95.4 |
| data | 48 | 2059 | 1770 | 86.0 |
| other | 1 | 20 | 20 | 100.0 |
| **Toplam** | 164 | 7225 | 6734 | **93.2** |


## Test sayıları
- `flutter test --test-randomize-ordering-seed random` (mobile_app, 2026-11-18, seed 2954484103): **1882** test, hepsi yeşil (156 test dosyası). Önceki **1377** değeri yanlıştı. Aşağıdaki dosya grubu sayıları `test(` / `testWidgets(` bildirimleridir; döngüyle üretilen testler (yerleşim matrisi, kılavuz testleri) çalışırken çoğalır, bu yüzden toplam bildirimden büyüktür.
- Katman bazında yaklaşık (bildirim sayısı, `test(`/`testWidgets(` ile başlayan satırlar, 2026-11-18): presentation 296, application 572, domain 201, data 377, app 46, core 2, integration_sim (gerçek WebSocket adaptörü ↔ simülatör) 21; toplam 1515 bildirim. Bildirimler çalışırken 1882 teste çoğalır (döngüyle üretilen testler).
- **Not:** yukarıdaki **satır kapsamı tabloları ve en düşük kapsamlı dosyalar eskidir** (2026-11-09, commit `7883cad`); `--coverage` ile yeniden ölçülmedi. Test sayıları ve dağılım güncellendi, kapsam yüzdeleri güncellenmedi.
- Simülatör (`tools/mock_esp32`, `dart test`): **190** test, ayrı çalışır ve bu kapsam ölçümüne girmez.

## En düşük kapsamlı 10 dosya (en az 20 satırlı)

| Dosya | Satır | Kapsanan | Kapsam % |
|---|---:|---:|---:|
| `lib/data/ocr/mlkit_text_reader.dart` | 36 | 0 | 0.0 |
| `lib/data/ocr/mlkit_barcode_reader.dart` | 26 | 0 | 0.0 |
| `lib/data/vision/vision_model_manager.dart` | 68 | 6 | 8.8 |
| `lib/app/providers/bench_providers.dart` | 30 | 17 | 56.7 |
| `lib/data/phone/emergency_call_adapters.dart` | 25 | 17 | 68.0 |
| `lib/data/phone/phone_camera_adapter.dart` | 108 | 74 | 68.5 |
| `lib/domain/entities/persistence.dart` | 59 | 41 | 69.5 |
| `lib/presentation/widgets/live_vision_panel.dart` | 50 | 35 | 70.0 |
| `lib/application/speech/speech_activity.dart` | 28 | 22 | 78.6 |
| `lib/application/pipeline/detector_arbiter.dart` | 34 | 27 | 79.4 |

## Yorum ve sınırlar
- `lib/` altında 177 Dart dosyası var; lcov 164 dosya içeriyor. 13 dosya raporda yok, çünkü hiç yüklenmemiş ya da yürütülebilir satırı yok: `lib/main.dart`, `app/app_version.dart`, `application/diagnostics/scan_observers.dart` ve soyut port dosyaları (`domain/ports/*.dart`, `domain/entities/direction.dart`). Kapsam yüzdesi bu dosyaları içermez.
- En düşük üç dosya platform eklentisine bağlıdır ve birim testte çalıştırılamaz: ML Kit okuyucular (`data/ocr/mlkit_*.dart`, %0) ve model yöneticisi (`data/vision/vision_model_manager.dart`, ~%9). Bunların gerçek doğrulaması telefonda yapılır (**doğrulanmadı**).
- Kapsam bir doğruluk ölçüsü değildir; satırın çalıştığını söyler, davranışın doğru olduğunu söylemez.
- Kotlin (`mobile_app/android`) ve `tools/` Python betikleri bu ölçüme girmez.
