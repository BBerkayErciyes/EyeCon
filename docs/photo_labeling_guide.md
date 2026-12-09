# Fotoğraf çekme ve etiketleme rehberi

Kimin için: Yaren ve Zeynep (model değerlendirme fotoğrafları, Trello kartı).
Amaç: Uygulamadaki nesne tanıma modellerini (Hızlı, Dengeli, Doğru) gerçek iç mekan fotoğraflarıyla
karşılaştırmak. Fotoğrafları ve `labels.csv` dosyasını hazırlarsınız; değerlendirmeyi
`tools/model_eval` aracı yapar (bkz. `tools/model_eval/README.md`).

**Hızlı başlangıç:**
1. Fotoğrafları çekin (bölüm 1-3) ve aynı klasöre koyun.
2. Aynı klasörde `labels.csv` yazın (bölüm 4-5).
3. Kontrol edin: `.venv\Scripts\python tools\model_eval\evaluate.py --labels KLASOR\labels.csv --check-only`

## 1. Hangi fotoğraflar

Toplam **en az 20** fotoğraf (Trello kartı), mümkünse daha fazlası. Kişi başı 10: Yaren ve Zeynep
her biri tablodaki her sahneden aşağıdaki sayının yaklaşık yarısını çeker (tek sayılarda paylaşın).

| Sahne | Adet (20 için) | Örnek |
|---|---|---|
| Oda (yatak odası, salon) | 3 | sandalye, kanepe, yatak, televizyon |
| Koridor | 3 | boş koridor, koridorda kişi, koridorda çanta |
| Masa | 3 | masa ve sandalyeler, masada dizüstü bilgisayar |
| Kapı | 3 | kapalı kapı, açık kapı, kapının önünde nesne |
| Merdiven | 2 | merdiven başı, merdivenin önü |
| Kalabalık | 3 | birkaç kişinin olduğu ortak alan, kantin |
| Boş / engelsiz | 3 | boş duvar, boş koridor (yanlış alarm ölçümü için önemli) |

Daha fazla çekerseniz aynı oranı koruyun.

Not: kapı ve merdiven **modelin tanıdığı sınıflar değildir** (listede yok). Bu fotoğraflar yine de
gereklidir: modelin orada yanlışlıkla bir şey "görüp görmediğini" ölçeriz. Kapıyı ya da merdiveni
etikete yazmayın; yalnızca listedeki nesneleri yazın.

## 2. Çekim kuralları

- **İç mekan**, normal aydınlatma (gün ışığı ya da tavan lambası). Çok karanlık ya da arkadan güçlü
  ışık alan kareler çekmeyin; isterseniz bunları ayrıca `karanlik_...` adıyla az sayıda ekleyin.
- Telefonu **göğüs / göz hizasında, ileri bakacak şekilde** tutun (gözlükteki kamera gibi).
  Yere ya da tavana doğru çekmeyin.
- Telefonun **varsayılan kamera ayarı** yeterli (yatay ya da dikey). 640x480 civarı da olur.
  Filtre, zoom, portre modu kullanmayın.
- **Kişilerin yüzü tanınmasın**: kişileri arkadan, yandan ya da uzaktan çekin; çekilen herkesten
  izin alın. Ekran, belge, kimlik, plaka, adres gibi **özel bilgi** çekmeyin.
- Bulanık kareyi silip yeniden çekin.

## 3. Dosya adları

`sahne_numara.jpg` biçimi, Türkçe karakter ve boşluk **yok**, küçük harf:

```
oda_01.jpg  oda_02.jpg  koridor_01.jpg  masa_01.jpg  kapi_01.jpg
merdiven_01.jpg  kalabalik_01.jpg  bos_01.jpg
```

Tüm fotoğraflar ve `labels.csv` aynı klasörde olsun. Fotoğrafları **git'e eklemeyin**
(paylaşılan klasöre koyun ve yolunu Trello kartına yazın).

## 4. labels.csv

Üç sütun: `filename,objects,obstacle`. Excel yerine bir metin düzenleyici kullanın
(Excel noktalı virgülü ve Türkçe karakterleri bozabilir). Kodlama: UTF-8.

```csv
filename,objects,obstacle
oda_01.jpg,chair;couch;tv,yes
masa_01.jpg,dining table;chair;laptop,yes
koridor_01.jpg,person,yes
koridor_02.jpg,,no
kapi_01.jpg,,no
kalabalik_01.jpg,person;backpack,yes
```

- `filename`: dosya adı, uzantısıyla.
- `objects`: fotoğrafta **net görünen** nesneler, aşağıdaki listedeki **İngilizce** adlarla,
  aralarında `;` (noktalı virgül). Aynı sınıftan birden çok nesne varsa **bir kez** yazın
  (3 sandalye = `chair`). Listede olmayan hiçbir şey yoksa **boş** bırakın (`koridor_02.jpg,,no`).
- `obstacle`: `yes` ya da `no` (aşağıda).
- `#` ile başlayan satırlar açıklamadır, yok sayılır.

### Nesne etiketleme kuralı

- **Yalnızca net görünen** nesneyi yazın: kendisini tanıyabiliyorsanız yazın.
- Yarısından fazlası kadraj dışında, çok küçük (fotoğrafın yaklaşık 1/20'sinden küçük) ya da çok
  karanlıksa **yazmayın**.
- Fotoğraftaki resim, poster ya da ekrandaki görüntüyü (ör. televizyondaki kişi) **yazmayın**;
  televizyonun kendisini (`tv`) yazın.
- Her tür masa (yemek, çalışma, sehpa) `dining table` olarak yazılır.
- Emin değilseniz yazmayın ve Trello kartına not düşün.

### Engel nasıl işaretlenir

`obstacle` = **yes**: gözlüğü takan kişi düz yürüse **2 metre içinde yolunu kesen** bir nesne var
(sandalye, masa, kişi, çanta, kapalı kapı, merdiven başı dahil; listede olmasa bile).
Kenarda duran, yolu kesmeyen nesne için **no**. Kararsız kalırsanız: "kameranın tam önündeki
koridorda 2 m içinde çarpabileceğim bir şey var mı?" sorusunu sorun.

**obstacle=yes işaretlediysen, yolu kesen nesneyi objects alanına da yaz.** Fotoğrafta net görünen
her nesneyi (listede varsa) objects alanına yaz. Yazmazsan model o nesneyi doğru bulsa bile 'yanlış
tespit' sayılır ve ölçüm sonuçları bozulur. (Nesne bölüm 5'teki listede varsa; kapı ve merdiven gibi listede olmayanlar
`objects`'e yazılmaz, yalnızca `obstacle=yes` işaretlenir.)

## 5. İzin verilen sınıflar (modelin tanıdığı 80 sınıf)

`objects` sütununa **yalnızca** aşağıdaki İngilizce adlar yazılır (birebir aynı, küçük harf).
Araç, Türkçe ya da yanlış yazılmış bir adı reddeder ve doğrusunu önerir (ör. `sandalye` →
`chair`).

### A. Engel sınıfları (uygulama bunları engel olarak bildirir)

| Etikete yazılacak (İngilizce) | Türkçe |
|---|---|
| `person` | kişi |
| `bicycle` | bisiklet |
| `car` | araba |
| `motorcycle` | motosiklet |
| `bus` | otobüs |
| `truck` | kamyon |
| `bench` | bank |
| `cat` | kedi |
| `dog` | köpek |
| `backpack` | sırt çantası |
| `suitcase` | bavul |
| `chair` | sandalye |
| `couch` | kanepe |
| `potted plant` | saksı bitkisi |
| `bed` | yatak |
| `dining table` | yemek masası (her tür masa) |
| `toilet` | klozet |
| `tv` | televizyon |
| `laptop` | dizüstü bilgisayar |
| `sink` | lavabo / evye |
| `refrigerator` | buzdolabı |

### B. Diğer iç mekan ve günlük nesneler

| Etikete yazılacak (İngilizce) | Türkçe |
|---|---|
| `umbrella` | şemsiye |
| `handbag` | el çantası |
| `tie` | kravat |
| `sports ball` | top |
| `bottle` | şişe |
| `wine glass` | kadeh |
| `cup` | fincan / bardak |
| `fork` | çatal |
| `knife` | bıçak |
| `spoon` | kaşık |
| `bowl` | kase |
| `banana` | muz |
| `apple` | elma |
| `sandwich` | sandviç |
| `orange` | portakal |
| `broccoli` | brokoli |
| `carrot` | havuç |
| `hot dog` | sosisli sandviç |
| `pizza` | pizza |
| `donut` | donut |
| `cake` | pasta |
| `mouse` | fare (bilgisayar) |
| `remote` | kumanda |
| `keyboard` | klavye |
| `cell phone` | cep telefonu |
| `microwave` | mikrodalga fırın |
| `oven` | fırın |
| `toaster` | ekmek kızartma makinesi |
| `book` | kitap |
| `clock` | saat (duvar/masa) |
| `vase` | vazo |
| `scissors` | makas |
| `teddy bear` | oyuncak ayı |
| `hair drier` | saç kurutma makinesi |
| `toothbrush` | diş fırçası |

### C. Dış mekan ya da iç mekanda nadir

| Etikete yazılacak (İngilizce) | Türkçe |
|---|---|
| `airplane` | uçak |
| `train` | tren |
| `boat` | tekne |
| `traffic light` | trafik ışığı |
| `fire hydrant` | yangın musluğu |
| `stop sign` | dur levhası |
| `parking meter` | otopark sayacı |
| `bird` | kuş |
| `horse` | at |
| `sheep` | koyun |
| `cow` | inek |
| `elephant` | fil |
| `bear` | ayı |
| `zebra` | zebra |
| `giraffe` | zürafa |
| `frisbee` | frizbi |
| `skis` | kayak |
| `snowboard` | snowboard |
| `kite` | uçurtma |
| `baseball bat` | beyzbol sopası |
| `baseball glove` | beyzbol eldiveni |
| `skateboard` | kaykay |
| `surfboard` | sörf tahtası |
| `tennis racket` | tenis raketi |

### D. EyeCon modelinin ek 9 sınıfı (yalnızca `yolo26n_eyecon89_w8a32_try2`)

Bu 9 sınıf COCO'da yoktur; yalnızca 89 sınıflı EyeCon modeli tanır (eski modeller hiç üretmez).
Fotoğrafta net görünüyorlarsa `objects` alanına yazılır. Eşikleri geçicidir (ölçüm yok). **Yalnız ilk 4'ü (`stairs_up`, `stairs_down`, `curb`, `pole`) eğitildi;**
`sign`, `pothole`, `open_manhole`, `barrier_bollard`, `trash_bin` eğitim verisi görmedi: etiketlenebilir ama uygulama bunları hiç duyurmaz.

| Etikete yazılacak (İngilizce) | Türkçe |
|---|---|
| `stairs_up` | merdiven yukarı |
| `stairs_down` | merdiven aşağı |
| `curb` | kaldırım kenarı |
| `pole` | direk |
| `sign` | tabela |
| `pothole` | çukur |
| `open_manhole` | açık rögar |
| `barrier_bollard` | bariyer |
| `trash_bin` | çöp kutusu |

## 6. Kontrol listesi

- [ ] En az 20 fotoğraf (kişi başı 10), yukarıdaki sahne türlerinin hepsinden var (boş/engelsiz dahil).
- [ ] Dosya adları `sahne_numara.jpg`, Türkçe karakter ve boşluk yok.
- [ ] Hiçbir fotoğrafta tanınabilir yüz ya da özel bilgi yok; çekilen kişilerden izin alındı.
- [ ] `labels.csv` UTF-8, başlık satırı `filename,objects,obstacle`.
- [ ] Her fotoğrafın `labels.csv`'de bir satırı var; fazladan satır yok.
- [ ] `objects` yalnızca listedeki İngilizce adlar, `;` ile ayrılmış; her sınıf bir kez.
- [ ] `obstacle` her satırda `yes` ya da `no`.
- [ ] Denetim komutu hata vermiyor (Berkay ya da siz çalıştırabilirsiniz):

```bat
.venv\Scripts\python tools\model_eval\evaluate.py --labels KLASOR\labels.csv --check-only
```
