# SDD-05 SOS akışı ve SOS kartı durumları

Kaynak: `mobile_app/lib/application/sos/sos_controller.dart` (`SosController`, `SosStatus`, `SosPhase`,
`SosFailure`), olay kaynağı `DeviceEventPort.sosEvents` (`domain/ports/mode_ports.dart`; device modunda
`WsDeviceEvents`, `data/device/ws_device_ports.dart`), arama `EmergencyCallPort`
(`domain/ports/emergency_call_port.dart`; Android köprüsü `EmergencyCaller.kt`, deneme modu
`data/phone/dry_run_emergency_call.dart`), kart `presentation/widgets/sos_status_card.dart`.

## Olaydan ACK'a

```mermaid
sequenceDiagram
  participant G as Gözlük
  participant L as WebSocketClientLink
  participant S as SosController
  participant A as UserSettings (ayar deposu)
  participant C as EmergencyCallPort
  participant K as SosStatusCard
  G->>L: SOS_EVENT (attempt n, 5 sn basış)
  L->>S: SosEvent (sosEvents akışı)
  alt yinelenen (arama sürüyor, ACK henüz gitmedi veya ACK'ten sonra < 3 sn)
    S->>L: aynı SOS_ACK sonucunu yeniden gönder (arama yok)
  else yeni SOS
    S-->>K: SosPhase.received
    S->>A: onaylanmış kişi var mı? (hasVerifiedContact)
    alt kişi yok
      S-->>K: failed (SosFailure.noContact)
      S->>L: SOS_ACK outcome 2
    else kişi var
      S-->>K: SosPhase.calling (contactName)
      S->>C: call(numara)
      C-->>S: callPlaced / awaitingUser / failed
      S-->>K: placed / awaitingUser / failed (SosFailure.callFailed)
      S->>L: SOS_ACK outcome 0 / 1 / 2
    end
  end
```

## Kart durumları (`SosPhase`)

```mermaid
stateDiagram-v2
  [*] --> idle
  idle --> received: yeni SOS_EVENT
  received --> calling: onaylanmış kişi var
  received --> failed: kişi yok (noContact)
  calling --> placed: callPlaced (Android)
  calling --> awaitingUser: awaitingUser (iOS)
  calling --> failed: arama yapılamadı (callFailed)
  placed --> [*]: son durumdan 60 sn sonra kart gizlenir
  awaitingUser --> [*]: aynı
  failed --> [*]: aynı
```

Kart metinleri: Aranıyor / Arandı / Onay bekleniyor (iOS) / Başarısız…; "Acil kişi: ad (onaylandı)"; "Yaklaşık m:ss"
sayaç yalnız `placed` durumunda uygulama zamanlayıcısıyla (en çok 1:00). Deneme modunda (`dryRun`) arama
yapılmaz, kişi satırı gösterilmez. Durum akışı yalnız gözlemdir; ACK zamanlaması ve arama kuralı durum yayınından
etkilenmez.

Not: SRS'in wireframe'inde "SOS ends when the call ends" ve "Speaker on" vardır; uygulamada SOS arama başlatılıp
SOS_ACK gönderilince biter, arama sonu izlenmez, hoparlör açılmaz (`docs/srs_v1_1_notes.md` §8). Yinelenen SOS
penceresi uygulamada ACK'ten sonra 3 sn'dir (`duplicateAckWindow`); eski 30 sn "episode" kuralı kaldırıldı.
