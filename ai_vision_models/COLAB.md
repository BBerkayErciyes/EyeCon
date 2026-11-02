# LiteRT (.tflite) varyantlarını Google Colab'da üretme

Neden Colab: Ultralytics'in LiteRT dışa aktarımı yalnızca Linux x86 / macOS'ta çalışır ("LiteRT export only supported on Linux x86 and
macOS"); bu Windows makinede çalışmaz.

Güncel Colab ortamı: **Python 3.13, Ultralytics 8.4.183, litert_torch 0.10.0**. Bu sürümde `format='tflite'` kullanımdan kalkmıştır ve
**LiteRT** dışa aktarımına yönlendirilir; betik doğrudan `format='litert'` kullanır.

## Gerçekte ne yazılıyor (kaynak + gerçek çalıştırma + belge)

Ultralytics `exporter.py` / `utils/export/litert.py` ve <https://docs.ultralytics.com/integrations/litert> okundu:

| Konu | Gerçek |
|---|---|
| Çıktı yolu | `model.export()` dosyayı **ağırlık dosyasının yanına** yazar ve yolunu **döner**: `quantize=None` → `/content/yolo26n.tflite` (FP32, 9.5 MB), `8` → `yolo26n_int8.tflite`, `'w8a16'` → `yolo26n_w8a16.tflite`, `'w8a32'` → `yolo26n_w8a32.tflite`. `yolo26n_saved_model/yolo26n_float32.tflite` **eski onnx2tf yoluydu, artık yok** (eski betiğin "yolo26n_float32.tflite yok. Üretilenler: []" hatasının nedeni). Betik artık sabit yol kullanmaz: dönen yolu kullanır, yoksa beklenen adı arar, bulamazsa klasördeki gerçek `.tflite` dosyalarını hata mesajına yazar. |
| Desteklenen argümanlar | `format`, `imgsz`, `quantize`, `batch`, `data`, `fraction`, `device`. **`quantize`, `half`/`int8` yerine geçer** (`8`, `'w8a16'`, `'w8a32'`, `32`/boş). `nms` belgelenmemiştir ama kaynakta vardır (aşağıya bakın). |
| FP16 | **Ayrı bir FP16 dosyası üretilmez** ("LiteRT does not require a separate FP16 export"; FP32 model GPU delegate ile çalışma anında FP16 çalışır). **Tuzak:** `half=True` → `quantize=16`; litert_torch bunu FP32 olarak, FP32 ile **aynı adla** (`yolo26n.tflite`) yazar ve float32 dosyasının üzerine yazar. Betik `half`/`quantize=16`'yı hiç kullanmaz. |
| INT8 kalibrasyonu | `quantize=8` / `'w8a16'` için `data=<dataset yaml>` kullanılır (`val` bölümü, `build_yolo_dataset`), `fraction` kadarı (oran ya da görüntü sayısı). `data` verilmezse görev için küçük varsayılan küme. **Özel kalibrasyon verisi desteklenir.** Uygulamadaki mevcut modelin metadata'sı `args: {data: coco8.yaml, quantize: 8}` der: yani **8 görüntülük** kalibrasyon (skor tavanı 0.69'un olası nedeni). |
| Etiketsiz kalibrasyon klasörü | Betiğin kurduğu etiketsiz `images/val` klasörü Ultralytics'in aynı yükleyicisiyle bu PC'de denendi: çalışır (yalnızca "No labels found" uyarıları, 640×640 uint8 tensörler). |

> **Durum:** `colab_export.py` bu PC'de çalıştırılamaz. Yol çözümleme, anında yeniden adlandırma, hata yalıtımı, özet tablosu, ön denetim,
> eklenti uyumluluk kuralları ve uygulamadaki gerçek modelin `ai_edge_litert` ile incelenmesi birim testleriyle sınandı
> (`cd ai_vision_models && python -m unittest discover -s tests`, 40 test). **Gerçek LiteRT dışa aktarımı, kalibrasyon ve FP16 dönüşümü
> henüz Colab'da bu betikle denenmedi.**

## Adımlar

1. <https://colab.research.google.com> -> **Yeni not defteri** (CPU yeterli).
2. **Kurulum hücresi — tam olarak bu:**
   ```
   !pip install -q ultralytics==8.4.183 "litert-torch>=0.9.0" "ai-edge-litert>=2.1.4"
   ```
   (İsteğe bağlı, ONNX yedek yolu için **yeniden başlatmadan önce**: `!pip install -q onnx onnxslim onnxruntime onnxconverter-common`;
   `--onnx2tf` için ayrıca `onnx2tf tensorflow`.)
3. **ZORUNLU: menüden `Runtime -> Restart session`**, sonra **kurulum hücresini yeniden çalıştırmadan** devam edin.
   Ultralytics'in AutoUpdate'i eksik paketleri dışa aktarma *sırasında* kurar; bu, numpy/scipy sürümlerini değiştirir ve içe aktarma
   çakışmasına yol açar. Betik bu yüzden `YOLO_AUTOINSTALL=False` ayarlar ve paket eksikse **hiçbir şey kurmadan** durup bu yönergeyi yazar.
4. `ai_vision_models/scripts/colab_export.py` dosyasını Colab'a yükleyin (ya da `%%writefile colab_export.py` ile yapıştırın).
5. (Önerilir) iç mekân fotoğraflarınızı `indoor_photos.zip` yapıp yükleyin; etiket gerekmez, yalnızca kalibrasyonda kullanılır.
6. Çalıştırın (~15-40 dk; COCO val2017 ~780 MB iner):
   ```
   %run colab_export.py --indoor /content/indoor_photos.zip
   %run colab_export.py                       # yalnızca COCO val alt kümesi
   ```
   Seçenekler: `--sizes n`, `--calib-count 500`, `--variants float32,int8`, `--extra w8a16`, `--onnx2tf`, `--no-fallback`.
7. Sonda **tek bir tablo** yazılır (örnek biçim):
   ```
   varyant               durum         MB  eklenti uyumu      skor  /fp32  /pt  uygulama modeliyle aynı düzen
   yolo26n_float32       OK          9.50  uyumlu-ham         0.88   1.00 1.00  evet
   yolo26n_int8          OK          2.93  uyumlu-ham         0.8x   0.9x 0.9x  evet
   yolo26n_float16       HATA           -  AttributeError: ...
   BAŞARILI (n): ...   BAŞARISIZ (n): ...
   ```
   Her varyant ayrı `try/except` içindedir: biri başarısız olunca diğerleri sürer. Dosyalar üretilir üretilmez `/content/eyecon_models/yolo26{n,s}_{float32|float16|int8|w8a32}.tflite`
   adına **taşınır**, böylece birbirinin üzerine yazılamaz. Zip ve `export_manifest.json` en az bir varyant başarılıysa yazılır.
8. İndirin: `from google.colab import files; files.download('/content/eyecon_models.zip')`

## Üretilen varyantlar

| Dosya | Nasıl | Not |
|---|---|---|
| `yolo26{n,s}_float32.tflite` | `quantize=None` | Referans (≈9.5 MB nano). Ham çıkış `[1,84,8400]`. |
| `yolo26{n,s}_int8.tflite` | `quantize=8`, `data=` 300+ görüntülük küme | Statik INT8 (int8 ağırlık + etkinleştirme), **FP32 giriş/çıkış korunur**. Uçtan uca başlık zorla kapatılır. |
| `yolo26{n,s}_w8a32.tflite` | `quantize='w8a32'` | Yalnızca ağırlık INT8, FP32 etkinleştirme, kalibrasyonsuz; skor sıkışması beklenmez. |
| `yolo26{n,s}_float16.tflite` | **Deneysel**: float32 dosyanın ağırlıkları ai-edge-quantizer ile FP16'ya çevrilir | Ultralytics üretmez; yazıldığı gibi doğrulanmadı, başarısız olursa tabloda HATA yazar. |
| `yolo26{n,s}_w8a16.tflite` | `--extra w8a16` | int8 ağırlık + int16 etkinleştirme (kalibrasyon gerekir). |

### Kalibrasyon kaynağı ve skor oranı

Kalibrasyon: COCO val2017'nin ilk 300 görüntüsü (`--calib-count`) + varsa iç mekân fotoğraflarınız; sayılar manifestte
(`calibration.coco_val2017_first_n`, `indoor_photos`, `total_images`). Betik 300'ün altında uyarır.

Skor oranı: her `.tflite` için `bus.jpg` üzerinde **`ai_edge_litert` ile** en yüksek skor (640 letterbox, RGB/255, NCHW) ölçülür; tabloda
`/fp32` (aynı boyutun float32 `.tflite`'ı) ve `/pt` (PyTorch float) oranları ve manifestte `ratio_vs_float32_tflite`, `ratio_vs_float_pt` yazar.
Eski model: 0.69 / 0.88 ≈ **0.78** (8 görüntülük kalibrasyon). Oran belirgin yükselirse 300+ görüntülük kalibrasyon işe yaramıştır.

## Telefon uyumluluğu: yeni dosyalar uygulamadaki eklentiyle uyumlu mu?

**Kısa yanıt: evet, varsayılan ayarlarla üretilen dosyalar uygulamadaki mevcut modelle aynı tensör düzenindedir; uyumsuzluk beklenmez.**
Bunun dayanağı (bu PC'de `ai_edge_litert` ve eklenti kaynağıyla ölçüldü):

| | Uygulamadaki mevcut `yolo26n_int8.tflite` (ölçüldü) | Yeni dışa aktarma (sizin çalıştırmanız + kaynak) |
|---|---|---|
| Giriş | `serving_default_args_0` `[1,3,640,640]` float32, niceleme yok (NCHW) | NCHW, litert-torch `args_0` |
| Çıkış | `[1,84,8400]` float32, niceleme yok | `(1, 84, 8400)` (sizin çalıştırmanızın çıktısı) |
| Koordinatlar | xywh **0..1 (normalize)** (ölçüm: 0.004–1.061) | aynı (`_NormalizeCoords`, uçtan uca olmayan başlık) |
| Metadata | `end2end: false`, `args: {data: coco8.yaml, quantize: 8}`, sürüm 8.4.183 | aynı kod yolu |

Yani mevcut model zaten bu LiteRT yolundan çıkmış (8.4.183, 8 görüntülük `coco8` kalibrasyonu) ve `[1,84,8400]` ham düzenini kullanıyor.

Eklenti (`ultralytics_yolo` 0.6.16, `LiteRtModel.kt` / `ObjectDetector.kt`) bu düzeni açıkça destekler:
- NCHW `[1,3,H,W]` (litert-torch, `args_0`) **ve** eski NHWC `[1,H,W,3]` girişleri.
- Çıkış `[1,F,N]`: `N < F ve N >= 6` ise uçtan uca satırlar `[x1,y1,x2,y2,conf,cls]` (ör. `[1,300,6]`); aksi halde ham `[1,4+nc,anchor]`
  (NMS eklentide, JNI). Sınıf sayısı `F-4`.
- Koordinatlar: en büyük değer ≤ 2 ise normalize, değilse piksel sayılır (`outputCoordinatesAreNormalized`), ikisi de kabul.
- **Giriş ve çıkış float32 olmalı**: eklenti INT8 çıkışı dequantize etmeden okur. LiteRT statik INT8 dışa aktarması FP32 giriş/çıkışı
  korur (mevcut modelde doğrulandı).

Betik her üretilen dosya için bunu otomatik denetler (`check_plugin_compat`) ve tabloda `uyumlu-ham` / `uyumlu-uctan-uca` / `UYUMSUZ` + neden yazar.

**Uçtan uca (NMS'siz) `[1,300,6]` düzeni gerekirse:** `nms=False` verilirse (`kaynakta: end2end = args.nms is False`) float32 modelde NMS'siz
başlık korunur ve çıkış `[1,300,6]` olur; eklenti bunu da destekler. Varsayılan `nms=None` ham `[1,84,8400]` verir (sizin gördüğünüz). Statik INT8 (`quantize=8`/`'w8a16'`)
uçtan uca başlığı **zorla kapatır** ("collapses the end2end class-index output"). Bu betik varsayılanı kullanır çünkü mevcut modelle aynıdır.

**Yine de doğrulanmadığı yerler:** (1) yeni dosyalar telefonda denenmedi; (2) eklentinin NMS/skor kodu (JNI) pakette derlenmiş gelir, kaynağı
yoktur, uyumluluk mevcut modelle aynı düzenden çıkarılmıştır; (3) `yolo26s` ve `float16` dosyalarının gerçek çıktıları henüz yok.
Bu yüzden önce `Dengeli` profilde deneyin ve kutuları ve `[DETECT]` satırlarını kontrol edin; varsayılan `Hızlı` profil değişmez.

## ONNX yedek yolu

Bir boyutta **herhangi** bir LiteRT varyantı başarısız olursa o boyut için ONNX denenir (her biri ayrı `try/except`):
`yolo26{n,s}_fp32.onnx` (her zaman), `_fp16.onnx` (`onnxconverter-common` kuruluysa), `_int8dyn.onnx` (`onnxruntime` kuruluysa).
Bunlar **PC doğruluk karşılaştırması** (`compare_models.py`, onnxruntime gerekir) içindir; telefondaki eklenti `.tflite` ister.
`--onnx2tf` (ve `pip install onnx2tf tensorflow`) ile ONNX'ten `.tflite` üretmek de denenir; bu da Colab'da doğrulanmamıştır.

## Dosyaları nereye koyun

Dosyalar **git'e girmez** (`.gitignore`).

| Amaç | Kopyalanacak yer |
|---|---|
| Telefonda denemek (`balanced` profil) | `mobile_app/assets/models/variants/` — `yolo26s_int8.tflite` (profil yolu `detection_policy.json` → `modelProfiles.balanced.modelPath`); başka dosya için o yolu değiştirin |
| PC karşılaştırması (`scripts/compare_models.py`) | `ai_vision_models/weights/variants/` (`yolo26{n,s}_{float32,float16,int8,w8a32}.tflite`) |

**Uygulamadaki profiller** (`mobile_app/assets/config/detection_policy.json`): `fast` = `variants/yolo26n_int8`, `balanced` (varsayılan) = `variants/yolo26n_w8a32`, `accurate` = `variants/yolo26s_w8a32` (yalnızca elle). Eski 8 görüntülük varsayılan `weights/yolo26n_int8.tflite` altında arşivlidir.

## Sorun giderme

| Belirti | Neden / çözüm |
|---|---|
| `yolo26n_float32.tflite yok. Üretilenler: []` | Eski betik. Yeni betik dönen yolu kullanır; hâlâ bulunamazsa hata mesajı `export()`'un döndürdüğü yolu ve klasördeki gerçek `.tflite` dosyalarını yazar, onu iletin. |
| `[DURDU] Gerekli paketler hazır değil` | Kurulum hücresi + **Restart session** yapılmadı (ya da yeniden başlatmadan sonra kurulum tekrar çalıştırıldı). Betik hiçbir şey kurmaz. |
| `numpy.dtype size changed` / scipy içe aktarma hatası | Paketler kurulduktan sonra oturum yeniden başlatılmadı. |
| `ai-edge-quantizer kurulu değil` uyarısı; `int8`/`w8a32`/`float16` HATA | Kurulum hücresine `"ai-edge-quantizer>=0.6.0"` ekleyin, kurun, **yeniden başlatın**. |
| `LiteRT export only supported on Linux x86 and macOS` | Betik Windows'ta çalıştırıldı; Colab kullanın. |
| `int8` için "kalibrasyon kümesi hazırlanamadı" | COCO val2017 indirilemedi. `w8a32` (kalibrasyonsuz) yine üretilir. |
| Tabloda `UYUMSUZ` | Nedeni satırın altında yazar (ör. int8 çıkış). Bu dosyayı uygulamaya koymayın. |
| Hiçbir varyant yok | Betik hata koduyla biter; "BAŞARISIZ" altındaki ilk hata metnini iletin. |

`export_manifest.json` (durumlar, MB, hata metinleri, tensör düzenleri, uyumluluk, skor oranları, kalibrasyon, paket sürümleri) dosyalarla birlikte
saklanmalıdır; sonuçlar karşılaştırılırken hangi kalibrasyon ve sürümün kullanıldığı bilinmelidir.
