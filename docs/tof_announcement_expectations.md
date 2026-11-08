# ToF announcement: corrected test expectations (device mode, glasses mock)

Rules in force (`ObstacleAnnouncementPolicy`, `SensorFusionEvaluator`, `AnnouncementQueue`):
- Bands: Danger <= 500 mm, Warning <= 1000, Info <= 2000, none above 2000 (hysteresis 100 mm when going to a farther band).
- Per side, announce on: new (first time or after >= 1 s absent), closer band, or 10 s since the last announcement of that side.
- Farther band: silent, but the 10 s timer keeps running from the last announcement (it is NOT reset).
- Speech busy: everything except Danger is dropped (not queued). Danger interrupts a non-Danger utterance.
- The queue drops an announcement older than 3 s without speaking it; since the fix, the policy forgets it and the next report speaks it.
- One utterance takes 2-3 s on the phone; two sides are spoken one after the other (~5 s total).
- Only vision reports speak (about 5 per second); `tof` readings older than 500 ms are ignored.

| Command (state before) | Expected speech | Why |
|---|---|---|
| `tof none both` | none | no obstacle; after 1 s the side counts as clear |
| `tof 800 both` (clear) | "Solda engel, 80 santim", then "Sağda engel, 80 santim" | new, Warning |
| `tof 400 both` after 800 | "Dikkat! Solda engel, 40 santim" (+ right, may be delayed up to a few s) | closer band: Danger, interrupts |
| `tof 1200 both` < 10 s after the last announcement | silent | farther band, 10 s rule not reached |
| `tof 1200 both` >= 10 s after the last announcement | "Solda/Sağda engel, 1 metre" | 10 s repeat (also happens if the 10 s elapse while 1200 is held) |
| `tof 400 both` after 1200 | Danger on both sides | closer band |
| `tof 1010 both` (clear) | "... 1 metre" both | new, Info (1010 > 1000) |
| `tof 990 both` after 1010 | "... 1 metre" both | closer band: Warning (text still says 1 metre) |
| `tof 1010` / `990` alternating, < 10 s | silent | Warning is held until 1100 mm (hysteresis) |
| same alternation, > 10 s | one repeat per side per 10 s | repeat rule, not a hysteresis failure |
| `tof none right`, `tof 1500 left` | left only: "Solda engel, 1,5 metre" | right absent (set explicitly) |
| `tof none both`, wait >= 2 s, `tof 1500 both` | both sides announced again | cleared after 1 s, then new |
| `tof invalid both` | silent | invalid reading = no obstacle |
| hold `tof 1500 both` for > 10 s | repeat of both sides | 10 s rule |
| `battery 14` / `4` / `80` | "Gözlük pili yüzde 14, düşük." + "Pil düşük. Tam mod yerine tasarruf modu kullanılıyor." / "...yüzde 4, kritik. Hemen şarj edin." / "Pil yeterli. Gözlük yeniden bağlanıyor." | device status announcements |
