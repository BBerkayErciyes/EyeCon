# iOS derleme (Mac üzerinde)

Bu belge EyeCon'u bir Mac'ten iPhone'a kurmak içindir. Bu dalda (`berkay/ios-prep`) yalnızca hazırlık yapıldı;
aşağıdaki adımların hiçbiri henüz Mac'te denenmedi.

## Gereksinimler
- **Xcode 26** ve **macOS 26.6 veya üstü**. Test iPhone'u iOS 26.3 çalıştırıyor; bu sürümü destekleyen Xcode için
  güncel macOS gerekir.
- Uygulamanın en düşük iOS sürümü **15.5** (`IPHONEOS_DEPLOYMENT_TARGET`).
- Bundle ID: `com.berkay.eyecon`. Ücretsiz Apple ID ile aynı ID başka birinin hesabında kullanılıyorsa imzalama
  hata verir; o zaman benzersiz bir ID seç (aşağıya bak).

## Kurulum
1. Xcode'u App Store'dan kur, bir kez aç, lisansı kabul et, ardından:
   `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer` ve `sudo xcodebuild -runFirstLaunch`
2. Flutter SDK'yı kur (https://docs.flutter.dev/get-started/install/macos) ve `flutter doctor` çalıştır.
3. CocoaPods: `brew install cocoapods` (veya `sudo gem install cocoapods`).
4. Repoyu al ve dalı çek: `git checkout berkay/ios-prep`, sonra `cd mobile_app && flutter pub get`.
5. `cd ios && pod install` (ilk derlemede `flutter run` bunu kendisi de yapar).

## Ücretsiz Apple ID ile imzalama
1. `open mobile_app/ios/Runner.xcworkspace` (`.xcodeproj` DEĞİL, `.xcworkspace`).
2. Xcode: Xcode → Settings → Accounts → `+` ile Apple ID ekle.
3. Sol listeden **Runner** projesi → **TARGETS → Runner** → **Signing & Capabilities**.
4. "Automatically manage signing" açık olsun. **Team** olarak kişisel (Personal Team) hesabını seç.
5. **Bundle Identifier** benzersiz olmalı. Varsayılan `com.berkay.eyecon`; "already in use" hatası çıkarsa
   `com.berkay.eyecon.<birkaç-rastgele-harf>` gibi bir değer yaz. Bu değişikliği commit'leme.
6. iPhone'u kabloyla bağla, "Bu bilgisayara güven" de. iPhone'da Ayarlar → Gizlilik ve Güvenlik → **Geliştirici Modu**
   açık olmalı (iPhone yeniden başlar).
7. Ücretsiz hesapla kurulan uygulama **7 gün** sonra süresi dolar; yeniden kurman gerekir. Aynı anda en fazla 3 uygulama.

## Çalıştırma
```
cd mobile_app
flutter devices          # iPhone listede görünmeli
flutter run --release -d <iphone-id> \
  --dart-define=EYECON_ENV=device
```
**Dikkat, SOS gerçektir:** `EYECON_SOS_DRY_RUN` release derlemesinde **yok sayılır**. Release derlemesinde SOS, kayıtlı acil
kişi için gerçek arama ekranını açar; "Ara"ya basılırsa arama yapılır. SOS'u yalnız acil kişi olarak bir ekip üyesinin
kendi numarası kayıtlıyken dene. Aramasız deneme için `--release` yerine `--profile` kullan ve
`--dart-define=EYECON_SOS_DRY_RUN=true` ekle (bayrak yalnız debug ve profile derlemelerinde çalışır).

`EYECON_CONTACT` gerekiyorsa yalnız `--dart-define` ile ver, dosyaya yazma.

İlk kurulumda uygulama açılırken "Güvenilmeyen Geliştirici" uyarısı çıkabilir:
iPhone → Ayarlar → Genel → **VPN ve Cihaz Yönetimi** → Geliştirici Uygulaması altındaki Apple ID'ni seç → **Güven**.

## İzinler
- **Kamera**: ilk kullanımda sorulur (Info.plist `NSCameraUsageDescription`).
- **Yerel Ağ**: gözlüğe bağlanırken iOS "EyeCon yerel ağdaki cihazları bulmak ve bağlanmak istiyor" diye sorar
  (`NSLocalNetworkUsageDescription`). **İzin Ver** de. Yanlışlıkla reddedersen: Ayarlar → EyeCon → Yerel Ağ.
  Reddedilirse gözlük bağlantısı sessizce zaman aşımına uğrar.
- Mikrofon, konuşma tanıma ve konum anahtarları bilerek EKLENMEDİ.

## Gözlük Wi-Fi'ına bağlanma
Uygulama iOS'ta Wi-Fi'a kendisi bağlanamaz (`NEHotspotConfiguration` eklenmedi). Gözlüğü açtıktan sonra
iPhone → Ayarlar → Wi-Fi'dan gözlüğün ağına **elle** bağlan, sonra uygulamaya dön. İnternet yok uyarısı normaldir;
ağda kal.

**Auto-Join yetmeyebilir:** iPhone o sırada başka bir Wi-Fi'a bağlıysa, gözlük ağında Auto-Join açık olsa bile
iOS kendiliğinden geçiş yapmaz; gözlük ağını her seferinde Ayarlar → Wi-Fi'dan **elle** seç.

## CoreML modeli (baseline yolo26n)
iOS, `.tflite` kullanmaz; Core ML paketi gerekir. Model dosyası repoda YOK, her geliştirici kendi Mac'inde üretir.
```
pip install ultralytics coremltools
yolo export model=yolo26n.pt format=coreml imgsz=640 int8=True nms=False
ditto -c -k --keepParent yolo26n.mlpackage yolo26n.mlpackage.zip
```
1. Çıkan `yolo26n.mlpackage.zip` dosyasını `mobile_app/assets/models/ios/` altına koy
   (kod bu yolu bekler: `assets/models/ios/yolo26n.mlpackage.zip`, bkz. `VisionConfig.iosModelPath`).
2. `mobile_app/pubspec.yaml` → `flutter: assets:` listesine `- assets/models/ios/` satırını ekle
   (klasör boşken eklenirse `flutter pub get` hata verir, bu yüzden dosyayı önce koy).
3. Zip'i commit'leme (model dosyaları repoya eklenmez).

iOS'ta `VisionModelManager` asset'i dosyaya kopyalamaz; zip'in asset yolunu doğrudan `ultralytics_yolo` eklentisine verir.
Yapılandırma `.tflite` yolu gösterse bile iOS'ta bu baseline zip kullanılır (profilin kendi `iosModelPath`'i yoksa). Android davranışı değişmedi.

## CoreML modeli (EyeCon 89 sınıf, try4 — `eyecon89` profili)
`eyecon89` profili `detection_policy.json` içinde kendi iOS yolunu taşır (`iosModelPath`). Zip repoda YOK; `best.pt` (try4) de
commit'lenmez. Mac'te:
```
yolo export model=best.pt format=coreml imgsz=640 half=True nms=False
mv best.mlpackage yolo26n_eyecon89_try4.mlpackage
ditto -c -k --keepParent yolo26n_eyecon89_try4.mlpackage yolo26n_eyecon89_try4.mlpackage.zip
```
1. Zip'i `mobile_app/assets/models/ios/yolo26n_eyecon89_try4.mlpackage.zip` olarak koy (`assets/models/ios/` git'te yok sayılır).
2. `pubspec.yaml` içindeki `- assets/models/ios/` satırı baseline'daki gibi **yerel** kalır; commit'leme.
3. Zip pakette yoksa uygulama çökmez: `[MODEL] iOS: profil modeli pakette yok (...), baseline kullanılıyor: yolo26n.mlpackage.zip`
   satırını yazar ve baseline COCO modelini yükler. Bu durumda merdiven/kaldırım/direk/bariyer/çöp kutusu sınıfları iPhone'da GELMEZ.
4. Geliştirici panelinden `try4` `.tflite` dosyası varyant olarak seçilirse iOS yine bu zip'i kullanır (dosya yolu profille eşleşir).

### try6 / try7 (aynı 89 sınıf, aynı sınıf sırası)
`eyecon89_try6` ve `eyecon89_try7` profilleri try4 ile aynı şekilde kendi zip'lerini bekler. İkisi de `best.pt` (89 sınıf, try4 ile aynı sıra) ile
**try4 ile aynı ayarlarla** export edilmelidir: `format=coreml imgsz=640 half=True nms=False` (int8 YOK, nms KAPALI; uygulama NMS'i kendisi yapar).
```
yolo export model=best.pt format=coreml imgsz=640 half=True nms=False
mv best.mlpackage yolo26n_eyecon89_try6.mlpackage        # try7 için try7
ditto -c -k --keepParent yolo26n_eyecon89_try6.mlpackage yolo26n_eyecon89_try6.mlpackage.zip
```
Beklenen dosyalar (repoda YOK, `assets/models/ios/` git'te yok sayılır):
`mobile_app/assets/models/ios/yolo26n_eyecon89_try6.mlpackage.zip` ve `mobile_app/assets/models/ios/yolo26n_eyecon89_try7.mlpackage.zip`.
Zip yoksa davranış try4 ile aynıdır (baseline COCO'ya düşer, günlük satırı yazılır).

Mac'te henüz denenmedi: export, zip'in yüklenmesi ve sınıf adlarının Core ML çıktısında doğru gelmesi doğrulanmadı.

## Bilinen iOS sınırları
- **SOS araması** iOS'ta doğrudan başlayamaz; sistem ekranında kullanıcı onayı (ekrana dokunma) gerekir.
- **SMS yok**: iOS'ta otomatik SMS gönderilmez.
- **Arka plan**: uygulama arka plana geçince iOS süreci askıya alır, gözlükle olan WebSocket bağlantısı kopar.
  Uygulama ön planda ve ekran açık kalmalı.

## Mac gerektiren, henüz YAPILMAMIŞ adımlar
- `pod install`, Xcode derlemesi, ücretsiz hesapla imzalama, iPhone'a kurulum.
- CoreML export'u ve zip'in asset olarak eklenmesi; modelin iOS'ta gerçekten yüklenip yüklenmediği.
- Yerel Ağ izin penceresinin görünmesi ve gözlük WebSocket'inin iOS'ta bağlanması.
- Kamera akışı, TTS (Türkçe ses), titreşim ve SOS onay ekranının iPhone'da denenmesi.
- iOS 15.5 hedefinin eklentilerle (özellikle `ultralytics_yolo`) derlenmesi.
