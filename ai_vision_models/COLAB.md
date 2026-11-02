# TFLite varyantlarını Google Colab'da üretme

Neden Colab: Ultralytics TFLite dışa aktarımı yalnızca Linux x86 / macOS'ta çalışır ("LiteRT export only supported on Linux x86 and macOS");
bu Windows makinede çalışmaz. Colab ücretsiz CPU çalışma zamanı yeterlidir (GPU gerekmez).

Üretilenler (`yolo26n` ve `yolo26s` için): `*_float32.tflite`, `*_float16.tflite`, `*_int8.tflite`, boyutları ve kalibrasyon kaynağını
içeren `export_manifest.json`, hepsi tek bir zip içinde.

## Adımlar

1. <https://colab.research.google.com> -> **Yeni not defteri** (Runtime: varsayılan CPU).
2. Kurulum hücresi (yerelde kullanılan sürümle aynı):
   ```
   !pip install -q ultralytics==8.4.183 tensorflow onnx2tf
   ```
   Hata olursa runtime'ı yeniden başlatıp hücreyi tekrar çalıştırın.
3. `ai_vision_models/scripts/colab_export.py` dosyasını Colab'a yükleyin (sol kenar çubuğu -> Dosyalar -> yükle) veya hücreye yapıştırıp
   `%%writefile colab_export.py` ile kaydedin.
4. (İsteğe bağlı ama önerilir) iç mekân fotoğraflarınızı tek bir `indoor_photos.zip` yapıp aynı şekilde yükleyin. Etiket gerekmez;
   yalnızca kalibrasyonda kullanılır. Kamera ile telefondan çektiğiniz dik (portrait) fotoğraflar uygundur.
5. Çalıştırın (yaklaşık 15-30 dk; COCO val2017 ~780 MB iner):
   ```
   %run colab_export.py --indoor /content/indoor_photos.zip     # fotoğraflarla
   %run colab_export.py                                          # yalnızca COCO val alt kümesi
   ```
   Seçenekler: `--calib-count 500` (varsayılan 300), `--sizes n` (yalnızca nano).
   Çıktıda her dosyanın boyutu ve kalibrasyon özeti (`coco_val2017_first_n`, `indoor_photos`, `total_images`) yazılır.
   Betik `total_images < 300` ise uyarır.
6. Sonda **INT8/float skor oranı** yazdırılır, örneğin:
   `yolo26n: float 0.88  fp16 0.88  int8 0.8x  oran 0.9x   (eski ... 0.69/0.88 = 0.78)`.
   Oran 0.78'e göre belirgin yükseldiyse daha iyi kalibrasyon skor sıkışmasını azaltmıştır; eşikleri
   (`detection_policy.json`) yeni oranla yeniden ayarlayın. Aynı sayılar `export_manifest.json` içindedir.
7. İndirin:
   ```
   from google.colab import files
   files.download('/content/eyecon_models.zip')
   ```

## Dosyaları nereye koyun

Dosyalar **git'e girmez** (`.gitignore`).

| Amaç | Kopyalanacak yer |
|---|---|
| Telefonda denemek (profil `fast`/`balanced`) | `mobile_app/assets/models/variants/` — adlar aynen: `yolo26n_int8.tflite`, `yolo26s_int8.tflite`, `yolo26n_float16.tflite`, `yolo26s_float16.tflite`, ... |
| PC karşılaştırması (`scripts/compare_models.py`) | `ai_vision_models/weights/variants/` |

Uygulamadaki varsayılan model değişmez: `assets/models/yolo26n_int8.tflite`. `variants/` klasörü boşsa uygulama yine derlenir;
seçilen profilin dosyası yoksa model yüklenemez ve uygulama bunu "Görüntü analiz modeli yüklenemedi" olarak bildirir
(profil `fast` ile geri dönülür).

Kalibrasyon kaynağını (`export_manifest.json`) dosyalarla birlikte saklayın; sonuçları karşılaştırırken hangi kalibrasyonun
kullanıldığı bilinmelidir.
