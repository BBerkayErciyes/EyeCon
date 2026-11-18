# Test kapsam raporu

Ölçüm: `flutter test --coverage` (`mobile_app`, commit `30b68d3`, 2026-11-18, 2191 test), özet `tools/coverage_summary.py` ile. Yalnız **satır** kapsamıdır (dal kapsamı yok).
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
| presentation | 28 | 2175 | 2093 | 96.2 |
| app | 24 | 742 | 679 | 91.5 |
| application | 47 | 2696 | 2612 | 96.9 |
| domain | 45 | 1345 | 1294 | 96.2 |
| data | 54 | 2236 | 1925 | 86.1 |
| other | 1 | 20 | 20 | 100.0 |
| **Toplam** | 199 | 9214 | 8623 | **93.6** |

### Güvenlik kritik dosyalar (aynı ölçüm, 2026-11-18)
| Dosya | Satır | Kapsanan | Kapsam % | Kapsanmayan satırlar |
|---|---:|---:|---:|---|
| `application/assistant/connection_announcer.dart` | 55 | 55 | 100.0 | - |
| `application/buttons/button_action_controller.dart` | 29 | 29 | 100.0 | - |
| `application/pipeline/obstacle_pipeline.dart` | 104 | 103 | 99.0 | 139 |
| `application/sos/sos_controller.dart` | 99 | 99 | 100.0 | - |
| `application/speech/announcement_queue.dart` | 93 | 93 | 100.0 | - |
| `data/device/websocket_client_link.dart` | 243 | 241 | 99.2 | 266, 274 |
| `domain/services/mode_controller.dart` | 122 | 121 | 99.2 | 193 |
| `domain/services/sensor_fusion_evaluator.dart` | 117 | 113 | 96.6 | 148, 177-178, 201 |
| `domain/services/spatial_haptic_decider.dart` | 25 | 25 | 100.0 | - |

Bu ölçümden sonra eklenen testler (hedefli koşuda doğrulandı, tam paket ölçümü yeniden yapılmadı) şu satırları çalıştırır: `mode_controller.dart:193`, `sensor_fusion_evaluator.dart:177-178, 201`, `websocket_client_link.dart:266, 274` (6 satır). Kalan: `sensor_fusion_evaluator.dart:148` (`_boundaryOf(none)`, yalnız önceki seviye `none` değilken çağrılır: ulaşılamaz savunma kodu) ve `obstacle_pipeline.dart:139` (`_onFrame` içinde durdurulmuş kontrolü; abonelik iptal edildiği için genel API ile tetiklenemiyor). Bu rapor yalnız satır kapsamıdır: satırın çalışması her dalın denendiği anlamına gelmez.

## Test sayıları
- `flutter test --test-randomize-ordering-seed random` (mobile_app, 2026-11-18, seed 2954484103): **1882** test, hepsi yeşil (156 test dosyası). Önceki **1377** değeri yanlıştı. Aşağıdaki dosya grubu sayıları `test(` / `testWidgets(` bildirimleridir; döngüyle üretilen testler (yerleşim matrisi, kılavuz testleri) çalışırken çoğalır, bu yüzden toplam bildirimden büyüktür.
- Katman bazında yaklaşık (bildirim sayısı, `test(`/`testWidgets(` ile başlayan satırlar, 2026-11-18): presentation 296, application 572, domain 201, data 377, app 46, core 2, integration_sim (gerçek WebSocket adaptörü ↔ simülatör) 21; toplam 1515 bildirim. Bildirimler çalışırken 1882 teste çoğalır (döngüyle üretilen testler).
- Simülatör (`tools/mock_esp32`, `dart test`): **190** test, ayrı çalışır ve bu kapsam ölçümüne girmez.

## En düşük kapsamlı 10 dosya (en az 20 satırlı, 2026-11-18)

| Dosya | Satır | Kapsanan | Kapsam % |
|---|---:|---:|---:|
| `lib/data/ocr/mlkit_text_reader.dart` | 36 | 0 | 0.0 |
| `lib/data/ocr/mlkit_barcode_reader.dart` | 26 | 0 | 0.0 |
| `lib/data/vision/vision_model_manager.dart` | 82 | 31 | 37.8 |
| `lib/app/providers/bench_providers.dart` | 30 | 17 | 56.7 |
| `lib/data/phone/phone_camera_adapter.dart` | 145 | 100 | 69.0 |
| `lib/domain/entities/persistence.dart` | 59 | 41 | 69.5 |
| `lib/presentation/widgets/live_vision_panel.dart` | 50 | 35 | 70.0 |
| `lib/app/providers/phone_providers.dart` | 23 | 17 | 73.9 |
| `lib/data/phone/emergency_call_adapters.dart` | 25 | 19 | 76.0 |
| `lib/application/diagnostics/product_lookup_self_test.dart` | 36 | 28 | 77.8 |

## Yorum ve sınırlar
- lcov 199 dosya içeriyor; `lib/` altındaki bazı dosyalar raporda yok, çünkü hiç yüklenmemiş ya da yürütülebilir satırı yok: `lib/main.dart`, `app/app_version.dart`, `application/diagnostics/scan_observers.dart` ve soyut port dosyaları (`domain/ports/*.dart`, `domain/entities/direction.dart`). Kapsam yüzdesi bu dosyaları içermez.
- En düşük üç dosya platform eklentisine bağlıdır ve birim testte çalıştırılamaz: ML Kit okuyucular (`data/ocr/mlkit_*.dart`, %0) ve model yöneticisi (`data/vision/vision_model_manager.dart`, %37,8). Bunların gerçek doğrulaması telefonda yapılır (**doğrulanmadı**).
- Kapsam bir doğruluk ölçüsü değildir; satırın çalıştığını söyler, davranışın doğru olduğunu söylemez.
- Kotlin (`mobile_app/android`) ve `tools/` Python betikleri bu ölçüme girmez.
