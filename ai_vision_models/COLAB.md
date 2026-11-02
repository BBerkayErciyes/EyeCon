# LiteRT (.tflite) varyantlarını Google Colab'da üretme

Neden Colab: Ultralytics'in TFLite/LiteRT dışa aktarımı yalnızca Linux x86 / macOS'ta çalışır ("LiteRT export only supported on Linux x86 and
macOS"); bu Windows makinede çalışmaz. Colab ücretsiz CPU çalışma zamanı yeterlidir (GPU gerekmez).

Bu belge güncel Colab ortamı içindir: **Python 3.13, Ultralytics 8.4.183**. Bu sürümde `format='tflite'` kullanımdan kalkmıştır ve
otomatik olarak **LiteRT** dışa aktarımına yönlendirilir; betik bu yüzden doğrudan `format='litert'` kullanır
(argümanlar da değişti: `int8=True` yerine `quantize=8`).

> **Durum:** `colab_export.py` bu PC'de çalıştırılamaz (Linux gerekir). Hata yalıtımı, özet, ön denetim ve yedek seçimi birim testleriyle
> sınandı (`cd ai_vision_models && python -m unittest discover -s tests`); **gerçek LiteRT dışa aktarımı, kalibrasyon ve FP16 dönüşümü
> henüz Colab'da denenmedi.** İlk gerçek çalıştırmada çıkan hata mesajlarını (çıktının "BAŞARISIZ" bölümü) olduğu gibi iletin.

## Adımlar

1. <https://colab.research.google.com> -> **Yeni not defteri** (Runtime: varsayılan CPU).
2. **Kurulum hücresi — tam olarak bu:**
   ```
   !pip install -q ultralytics==8.4.183 "litert-torch>=0.9.0" "ai-edge-litert>=2.1.4"
   ```
   (İsteğe bağlı, ONNX yedek yolu için aynı hücreye ya da hemen ardından ayrı bir hücreye, **yeniden başlatmadan önce**:
   `!pip install -q onnx onnxslim onnxruntime onnxconverter-common` ve `--onnx2tf` kullanacaksanız `onnx2tf tensorflow`.)
3. **ZORUNLU: menüden `Runtime -> Restart session`.** Kurulum hücresini yeniden çalıştırmayın.
   Neden: Ultralytics'in AutoUpdate'i eksik paketleri dışa aktarma *sırasında* kurar; bu, çalışan oturumda numpy/scipy sürümlerini
   değiştirir ve içe aktarma çakışmasına ("numpy.dtype size changed", "cannot import name ... from scipy" gibi) yol açar. Betik bu yüzden
   `YOLO_AUTOINSTALL=False` ayarlar ve paketler eksikse **hiçbir şey kurmadan** durup aynı yönergeyi yazar.
4. `ai_vision_models/scripts/colab_export.py` dosyasını Colab'a yükleyin (sol kenar çubuğu -> Dosyalar -> yükle) veya yeni bir hücrede
   `%%writefile colab_export.py` ile yapıştırın.
5. (İsteğe bağlı ama önerilir) iç mekân fotoğraflarınızı tek bir `indoor_photos.zip` yapıp yükleyin. Etiket gerekmez; yalnızca kalibrasyonda
   kullanılır. Telefondan çektiğiniz dik (portrait) fotoğraflar uygundur.
6. Çalıştırın (yaklaşık 15-40 dk; COCO val2017 ~780 MB iner):
   ```
   %run colab_export.py --indoor /content/indoor_photos.zip     # fotoğraflarla
   %run colab_export.py                                          # yalnızca COCO val alt kümesi
   ```
   Seçenekler: `--sizes n` (yalnızca nano), `--calib-count 500`, `--variants float32,int8` (varsayılan: `float32,fp16,int8,w8a32`),
   `--extra w8a16`, `--onnx2tf`, `--no-fallback`.
7. Sonda **hangi varyantların başarılı, hangilerinin başarısız olduğu** yazılır, örneğin:
   ```
   BAŞARILI (6): yolo26n_float32, yolo26n_int8, yolo26n_w8a32, yolo26s_float32, ...
   BAŞARISIZ (2): yolo26n_fp16, yolo26s_fp16
     - yolo26n_fp16: AttributeError: ...
   ```
   Her varyant ayrı bir `try/except` içindedir: biri başarısız olunca diğerleri üretilmeye devam eder. Zip ve `export_manifest.json`
   (durumlar, boyutlar, hata metinleri, kalibrasyon kaynağı, paket sürümleri) en az bir varyant başarılıysa yine yazılır.
8. İndirin:
   ```
   from google.colab import files
   files.download('/content/eyecon_models.zip')
   ```

## Üretilen varyantlar

| Dosya | Nasıl | Not |
|---|---|---|
| `yolo26{n,s}_float32.tflite` | `format='litert'`, `quantize=None` | Referans; INT8/FP16 bunun üzerine kurulur. |
| `yolo26{n,s}_int8.tflite` | `quantize=8`: statik INT8 (int8 ağırlık + int8 etkinleştirme), 300+ görüntü kalibrasyonu | **Skor sıkışması** burada beklenir (eski model: 0.69 / 0.88 ≈ 0.78). |
| `yolo26{n,s}_w8a32.tflite` | `quantize='w8a32'`: yalnızca ağırlık INT8, etkinleştirmeler FP32, **kalibrasyonsuz** | Skorlar sıkışmamalı; kalibrasyon kümesi hazırlanamazsa bile üretilir. |
| `yolo26{n,s}_fp16.tflite` | **Deneysel**: float32 dosya ai-edge-quantizer ile FP16 ağırlığa çevrilir | **Ultralytics 8.4.183 ayrı bir FP16 dosyası üretmez**; LiteRT FP32 modeli GPU delegate ile çalışma anında zaten FP16 çalıştırır. Bu dönüşüm yalnızca karşılaştırma için denenir; başarısız olursa "BAŞARISIZ" yazılır, bu bir engel değildir. |
| `yolo26{n,s}_w8a16.tflite` | `--extra w8a16`: int8 ağırlık + int16 etkinleştirme | İsteğe bağlı. |
| `export_manifest.json` | – | Durumlar, MB, hata metinleri, kalibrasyon özeti, paket sürümleri, `bus.jpg` üzerinde skor/oran. |

### INT8 / float skor oranı

Betik sonunda her başarılı `.tflite` için aynı örnek görüntüde (`bus.jpg`) en yüksek skoru ve float `.pt`'ye oranını yazar
(`manifest.top_score_bus_jpg`). Oran eski 0.78'e göre belirgin yükselmişse daha iyi kalibrasyon (ya da `w8a32`) sıkışmayı azaltmıştır;
`detection_policy.json` eşiklerini bu ölçeğe göre yeniden ayarlayın.

## ONNX yedek yolu

Bir boyutta **herhangi** bir LiteRT varyantı başarısız olursa, o boyut için ONNX dışa aktarımı denenir (kendi `try/except`leriyle):

- `yolo26{n,s}_fp32.onnx` (her zaman denenir), `_fp16.onnx` (`onnxconverter-common` kuruluysa), `_int8dyn.onnx` (dinamik INT8, `onnxruntime` kuruluysa).
- Bunlar **PC'de doğruluk karşılaştırması** içindir: `compare_models.py` `YOLO(path)` ile açar (onnxruntime gerekir). Telefondaki eklenti
  `.tflite` ister; ONNX dosyaları uygulamaya konmaz.
- `--onnx2tf` (ve `pip install onnx2tf tensorflow`) verilirse ONNX'ten `.tflite` üretmek de denenir (`yolo26{n,s}_onnx2tf_float32.tflite`;
  eski yol, yani telefondaki eklentinin tanıdığı çıktı düzenine en yakın olanı). Bu da Colab'da doğrulanmamıştır.

## Telefon uyumluluğu (önemli)

Yeni LiteRT dışa aktarımı, eski (onnx2tf) dosyalardan **farklı bir çıktı düzeni** üretebilir: statik INT8'de uçtan uca (NMS'siz) başlık
kapatılır ve koordinatlar giriş boyutuna göre normalize edilir ("LiteRTBackend" bunu Ultralytics çalışma zamanında geri çevirir). Uygulamadaki
`ultralytics_yolo` Flutter eklentisi (0.6.16) bu düzeni tanımıyor olabilir: kutular yanlış yerde/boyutta çıkabilir ya da hiç tespit gelmeyebilir.
**Bu nedenle yeni dosyaları önce `Dengeli` profilde deneyin ve ekrandaki kutuları ve `[DETECT]` satırlarını kontrol edin; sorun varsa
varsayılan `Hızlı` profil (mevcut yolo26n INT8) değişmeden kalır.** Eklenti uyumsuzsa ONNX yedek yolundaki `--onnx2tf` çıktısı ya da PC
karşılaştırması için dosyalar yine kullanılabilir.

## Dosyaları nereye koyun

Dosyalar **git'e girmez** (`.gitignore`).

| Amaç | Kopyalanacak yer |
|---|---|
| Telefonda denemek (profil `balanced`) | `mobile_app/assets/models/variants/` — adlar aynen: `yolo26s_int8.tflite` (profil yolu `detection_policy.json` içindeki `modelProfiles.balanced.modelPath`); diğerleri (ör. `yolo26n_w8a32.tflite`) için o yolu değiştirin |
| PC karşılaştırması (`scripts/compare_models.py`) | `ai_vision_models/weights/variants/` |

`compare_models.py` içindeki varyant adları `n_fp32`, `n_fp16`, `n_int8`, `s_*` eski adlandırmayla (`yolo26n_float32.tflite` vb.) tanımlıdır;
yeni `_w8a32` dosyalarını eklemek için o tablodaki yola ekleme yapın.

Uygulamadaki varsayılan model değişmez: `assets/models/yolo26n_int8.tflite`. `variants/` klasörü boşsa uygulama yine derlenir; seçilen
profilin dosyası yoksa model yüklenemez ve uygulama "Görüntü analiz modeli yüklenemedi" der (profil `Hızlı` ile geri dönülür).

## Sorun giderme

| Belirti | Neden / çözüm |
|---|---|
| `[DURDU] Gerekli paketler hazır değil` | Kurulum hücresini çalıştırıp **Restart session** yapmadınız (ya da yeniden başlatmadan sonra kurulum hücresini tekrar çalıştırdınız). Yönergeyi uygulayın. Betik hiçbir şey kurmaz. |
| `numpy/scipy içe aktarılamadı` / `numpy.dtype size changed` | Oturum paket kurulumundan sonra yeniden başlatılmadı. Runtime -> Restart session. |
| `ai-edge-quantizer kurulu değil` uyarısı; `int8`, `w8a32`, `fp16` başarısız | Kurulum hücresine `"ai-edge-quantizer>=0.6.0"` ekleyin, yeniden kurun, **yeniden başlatın**. |
| `LiteRT export only supported on Linux x86 and macOS` | Betiği Windows'ta çalıştırıyorsunuz; Colab/Linux kullanın. |
| `int8` için "kalibrasyon kümesi hazırlanamadı" | COCO val2017 indirilemedi (ağ/disk). `w8a32` (kalibrasyonsuz) yine üretilir; tekrar deneyin. |
| `onnx` yedek yolunda `No module named ...` | İsteğe bağlı ONNX paketlerini (adım 2'deki satır) yeniden başlatmadan önce kurmadınız. |
| Çıktıda hiçbir varyant yok | Betik hata koduyla biter; "BAŞARISIZ" altındaki ilk hata metnini iletin. |

Kalibrasyon kaynağını ve paket sürümlerini (`export_manifest.json`) dosyalarla birlikte saklayın; sonuçları karşılaştırırken hangi
kalibrasyonun ve sürümün kullanıldığı bilinmelidir.
