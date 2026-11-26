# Gecikme (latency) raporu — 2026-11-26

## Cihaz ve ortam
- Telefon: Xiaomi M2003J15SC, Android 12 (SDK 31), SoC MT6769Z (platform mt6768), RAM 3 790 276 kB (~3,6 GB).
- Derleme modu: **profile** (`flutter build apk --profile`). Debug ölçümü geçersiz olduğu için kullanılmadı. Release'te Model ölçümü ekranının görünüp görünmediğine bakılmadı; ölçüm için profile yeterli görüldü.
- Bağlantı: **USB'ye bağlı, şarj olabilir** (kablosuz adb yok). `low_power=0`.
- Pil: başlangıç %75, 26,5 °C. Tur 1: %75, 29,3 → 29,3 °C. Tur 2: %76, 29,8 → 29,8 °C (adb'nin tam derece okuması; tur içi değişim görünmedi).
- Pil %50 üstünde, sıcaklık 35 °C altında: uyarı eşiği aşılmadı. Ancak telefon başlangıç sıcaklığına (26,5 °C) dönmedi, bkz. "Sınırlar".

## Testler
- `flutter analyze`: temiz, 0 uyarı.
- Birim testler: `flutter test --test-randomize-ordering-seed random`, seed **3259778453**, **2199 test geçti**, başarısız 0. Atlanan sayısı çıktıdan ayrıca doğrulanmadı.
- Cihaz entegrasyon testi: `integration_test/` yok → "cihaz entegrasyon testi yok". `integration_test` paketi pubspec'te olmadığı için (pubspec değiştirmek kapsam dışı) ölçüm `tool/bench_main.dart` ile yapıldı.
- Kilitlenme kontrolü: profile APK kuruldu, açıldı, 60 sn bekletildi; `FATAL EXCEPTION` = 0, uygulama süreci hâlâ çalışıyordu → **kilitlenme yok**. (`AndroidRuntime` satırları yalnız `monkey` başlatıcısının kendi D/I satırlarıydı.)

## Ölçüm yöntemi
`ModelBenchRunner` (lib/application/bench/model_bench_runner.dart): tek bellek içi kare, varyant başına 3 ısınma + 15 ölçüm, `result.timings.inference` süresi, sıra ileri sonra ters; median/p95 `LatencyStats` ile nearest-rank. Uygulamada kare kameradan gelir (2. kare).
Başsız koşu `tool/bench_main.dart` ile yapıldı: aynı `VisionModelManager` ve üretim `VisionConfig` (balanced profil eşikleri), kare olarak gömülü `assets/benchmark/bus_640x480.jpg`, aynı 3+15 düzeni, ham örnekler tutulup min/maks eklendi. Her koşuda yalnız **listeleme sırasında tek geçiş** yapıldı (ileri/ters değil). Tur 1 ve tur 2 iki ayrı uygulama başlatmasıdır. Kare kameradan değil gömülü örnektir; kamera yolu süresi dahil değil.

## Sonuçlar (ms, n=15, atlanan 0)
| varyant | profil | tur 1 median | tur 1 p95 | tur 2 median | tur 2 p95 | n |
|---|---|---|---|---|---|---|
| yolo26n_int8 | fast | 144,1 | 178,8 | 143,6 | 157,7 | 15+15 |
| yolo26n_w8a32 | balanced | 196,0 | 211,2 | 194,8 | 196,4 | 15+15 |
| yolo26s_int8 | yok | 322,5 | 332,0 | 324,4 | 347,2 | 15+15 |
| yolo26s_w8a32 | accurate | 413,5 | 419,5 | 417,4 | 424,2 | 15+15 |

Min / maks (ms): n_int8 139,7/178,8 ve 139,6/157,7; n_w8a32 190,9/211,2 ve 186,5/196,4; s_int8 316,2/332,0 ve 312,1/347,2; s_w8a32 405,6/419,5 ve 401,3/424,2 (tur 1 / tur 2).
Tur farkı (median): 0,3 %, 0,6 %, 0,6 %, 0,9 % → hepsi %15 altında, tutarsızlık işareti yok.

## A-01 karşılaştırması (hedef < 100 ms ve ≥ 10 kare/sn)
fps = 1000 / median (hesap koşuldu):
| varyant | 1000/tur 1 | 1000/tur 2 | < 100 ms | ≥ 10 fps |
|---|---|---|---|---|
| yolo26n_int8 | 6,94 | 6,96 | GEÇMEDİ | GEÇMEDİ |
| yolo26n_w8a32 | 5,10 | 5,13 | GEÇMEDİ | GEÇMEDİ |
| yolo26s_int8 | 3,10 | 3,08 | GEÇMEDİ | GEÇMEDİ |
| yolo26s_w8a32 | 2,42 | 2,40 | GEÇMEDİ | GEÇMEDİ |

Hiçbir varyant bu cihazda (Redmi Note 9 sınıfı, 3,6 GB RAM) A-01'i sağlamıyor. En hızlısı yolo26n_int8, hedefin yaklaşık 1,4 katı süre.

## Gözlemler
- Varyant sırası hızdan beklenen gibi: n_int8 < n_w8a32 < s_int8 < s_w8a32. s ailesi n'nin yaklaşık 2,1–2,2 katı.
- Ölçülen n_int8 (~144 ms) ve n_w8a32 (~195 ms) detection_policy.json notlarıyla (~145 / ~195 ms) uyumlu; accurate notu ~400 ms, ölçüm ~415 ms.
- Tur 1 yolo26n_int8 p95 (178,8) tur 2'ye (157,7) göre yüksek; n=15'te p95 fiilen maksimumdur, tek bir yavaş çıkarım. Ilk koşu etkisi olabilir ama bununla kanıtlanmadı.
- Delege/CPU geçişi ölçülmedi; hangi delegenin kullanıldığı bu koşuda doğrulanmadı.

## Sınırlar / yapılamayanlar
- Soğuma: 10 dk beklendi (608 sn); telefon 29,3 → 29,8 °C'de kaldı, hedefe (≤ 28,5 °C) inmedi. Turlar arası sıcaklık farkı zaten ~0,5 °C; yine de başlangıç değerine dönülmediği not edilir. Tur 1 öncesi başlangıç sıcaklığı da 26,5 → 29,3 °C'ye çıkmıştı (derleme yükü).
- Ters sıra turu yapılmadı (yalnız ileri); sıra etkisi ölçülmedi.
- Yalnız bu bir telefon modeli; gerçek kamera karesiyle uçtan uca gecikme ölçülmedi.
- Release derlemesinde geliştirici menüsü kontrol edilmedi.
- Ölçüm APK'sı aynı paket adıyla kurulduğundan sonrasında ana profile APK yeniden kuruldu (`adb install -r`, veri korunur).

yapılan commitler: (aşağıda eklendi)
değiştirilen lib dosyası: yok
