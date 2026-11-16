# SDD-06 Mod yönetimi (Full / Saver / Home)

Device modunda yetkili taraf gözlük yazılımıdır; telefon `MODE_STATE`'i yansıtır (`WsModePort`,
`mobile_app/lib/data/device/ws_mode_port.dart`). Phone/mock ortamında aynı sözleşmeyi `ModeController`
(`domain/services/mode_controller.dart`) yerelde taklit eder (`data/local/local_mode_port.dart`). Varlıklar:
`OperatingMode {home, saver, full}`, `ModeOverride {none, lowBattery, critical, offlineReflex}`,
`PowerState {grace, active, offlineReflex, criticalStandby, sosWindow}`, `ModeCause {boot, phone, button,
override, sync}` (`domain/entities/operating_mode.dart`).

## Kullanıcı modu ve geçersiz kılmalar

```mermaid
stateDiagram-v2
  [*] --> Home: boot (cause 0)
  Home --> Saver: MODE_SET veya üçlü basış
  Saver --> Full: MODE_SET veya üçlü basış
  Full --> Home: üçlü basış (döngü Home, Saver, Full)
  Home --> Full: MODE_SET
  state "Pil geçersiz kılma" as OV {
    [*] --> Normal
    Normal --> Dusuk: pil < %15
    Dusuk --> Normal: pil >= %18
    Dusuk --> Kritik: pil < %5
    Normal --> Kritik: pil < %5
    Kritik --> Dusuk: pil >= %8
  }
```

Düşük pil: Full, Saver'a düşer (`override=1`, kullanıcı modu korunur); Kritik: etkin mod Home, `override=2`,
erişim noktası 300 ms içinde kapanır (CriticalStandby). Kullanıcı modu bu durumlarda korunur ve geçersiz kılma bitince
MODE_SET olmadan geri gelir (Q20).

## Güç durumu ve senkronizasyon

```mermaid
stateDiagram-v2
  [*] --> grace
  grace --> active: istemci bağlandı (onClientConnected)
  grace --> offlineReflex: istemcisiz 2 dk (graceTimeout)
  active --> grace: istemci koptu (T6, onClientLost)
  grace --> criticalStandby: pil < %5 (T5)
  active --> criticalStandby: pil < %5 (T5)
  offlineReflex --> criticalStandby: pil < %5 (T5)
  criticalStandby --> sosWindow: düğmeyle uyanma (T9)
  sosWindow --> criticalStandby: SOS_ACK'ten 30 sn sonra veya istemcisiz 2 dk (T10, yerel simülasyon)
  offlineReflex --> grace: düğmeyle uyanma (T8), önceki kullanıcı modu döner
  criticalStandby --> grace: pil >= %8 (T11), kullanıcı modu bellekte durur
  sosWindow --> grace: pil >= %8 (T11), kullanıcı modu bellekte durur
```

Kod karşılıkları (`domain/services/mode_controller.dart`):
- **T5** (`:105-112`, `onBattery`): pil kritik düzeye (< %5) inince `_power`, `criticalStandby` ya da `sosWindow` DEĞİLSE `criticalStandby` olur (yani `grace`, `active` ve `offlineReflex`'ten); `sosWindow`'da `_power` değişmez, SOS penceresi kendi kuralıyla kapanır (T10).
- **T11** (`:113-118`): bir önceki pil düzeyi kritikti ve artık değilse (>= %8, histerezis `:129-131`) `_power` **ne olursa olsun** `grace` olur; `criticalStandby` ve `sosWindow` dahildir. Kullanıcı modu (`_user`) korunur, geri gelen mod `grace`'ten `active`'e geçince görünür.
- **T6** (`:160-169`, `onClientLost`): `active` iken istemci koparsa `grace` olur ve 2 dk sayacı (`_since`) başlar; test: `test/domain/mode_controller_test.dart:42`.
- **T4** (düşük pil, `:245-246` ve `:254-256`, `_compute`): `_battery == low` iken bildirilen `override` her zaman `lowBattery`'dir (kullanıcı modundan bağımsız, `:245-246`); etkin mod yalnız kullanıcı modu Full ise Saver'a iner (`:254-256`); kullanıcı modu değişmez; test: `test/domain/mode_controller_test.dart:139`. T4 ayrı bir durum geçişi değil, `_compute()` çıktısıdır, bu yüzden güç durumu diyagramında ok yoktur.

Senkronizasyon: telefon `MODE_SET` gönderir, arayüz yalnızca yanıtla değişir (iyimser güncelleme yok).
Yanıt sayılan nedenler `WsModePort.replyCauses = {phone, sync}`; `boot/button/override` yanıt sayılmaz. Bağlantı
kurulunca `cause=boot` ise `UserSettings.lastUserMode` MODE_SET ile geri yüklenir (`ModeObserver`,
`application/mode/mode_observer.dart`). Sabitler: `ModeController.lowEnter=15`, `lowExit=18`, `criticalEnter=5`,
`criticalExit=8`, `graceTimeout=2 dk`, `sosLinger=30 sn`. `ModeController` yalnız phone/mock taklididir;
device modunda gerçek eşikler gözlük sabitleridir (`docs/device_protocol_v2.md` §7 Q21). SOS penceresinin kapanması
protokolde "SOS yokken son trafikten 30 sn, etkin SOS varken en geç 60 sn"dır (§7 Q12); yerel simülasyon bunu
"SOS_ACK'ten 30 sn / istemcisiz 2 dk" olarak basitleştirir.

Not: Bu belgedeki durum geçişleri ve eşikler kod ile protokol belgesinden alındı; SRS ile karşılaştırılacak ayrı sayı
bulunamadı (SRS metni depoda yok).
