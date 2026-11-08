# Obstacle announcements: rules and test expectations

Code: `ObstacleAnnouncementPolicy` (`lib/domain/services/obstacle_announcement_policy.dart`), `ObstacleAnnouncementFormatter`,
`ObstacleReporter`, `AnnouncementQueue`, `SensorFusionEvaluator`. Values marked PROPOSED are not from the SRS or the protocol spec.

## 1. Where the policy applies

| Environment | Policy | Class-change rule |
|---|---|---|
| `device` (glasses) | yes | off |
| `phone` (phone camera only) | yes (since dev-next) | on, `kObstacleClassChangeMinInterval` |
| `mock` (in-app scenario engine) | no: every vision report is announced, only the queue's 4 s per-key cooldown limits repeats | – |

## 2. Constants

| Name | Value | Status | Meaning |
|---|---|---|---|
| `kObstacleRepeatInterval` | 10 s | PROPOSED | same side, same band: repeat at most this often |
| `kObstacleClearHold` | 1 s | PROPOSED | side must be missing this long to count as clear (next sighting is "new") |
| `kObstacleClassChangeMinInterval` | 3 s | PROPOSED, phone mode only | a different class on the same side and band may be announced this long after that side's last announcement |
| `AnnouncementQueue.cooldown` | 4 s | existing | same queue key (direction + label) and same or lower priority is suppressed |
| `AnnouncementQueue.maxAge` | 3 s | existing | a queued, unspoken item older than this is dropped; the policy then forgets that side |
| Bands (`FusionConfig`) | Danger <= 500 mm, Warning <= 1000, Info <= 2000, hysteresis 100 mm | existing | going to a farther band needs 100 mm beyond the boundary |

## 3. Wording

- Distance below 1 m: rounded to 10 cm, "80 santim" (minimum "10 santim"; 950-999 mm round to "1 metre").
- From 1 m: rounded to 0.5 m with a Turkish decimal comma: "1 metre", "1,5 metre", "2 metre" (1250 mm -> "1,5 metre", 1750 mm -> "2 metre").
- Danger has the prefix "Dikkat!": "Dikkat! Solda engel, 40 santim".
- **Danger merge:** left and right both Danger in the same report -> one utterance with the nearer distance and the generic label:
  "Dikkat! Solda ve sağda engel, 30 santim". Queue key `left+right:engel`, critical, urgent. If the queue drops it as stale, the policy forgets
  both sides. Center Danger is not merged.
- Vision-only obstacles have no distance: "Önde sandalye".

## 4. Event -> announce?

Per side (left, right, center tracked separately). "Busy" = speech running, something queued, or a text reading holds announcements.

| Event | Announce? | Reason |
|---|---|---|
| Side appears (first time, or after >= 1 s absent) | yes | new |
| Same side moves to a closer band | yes | closer |
| Same side, same band, < 10 s since its last announcement | no | – |
| Same side, same band, >= 10 s since its last announcement | yes | repeat |
| Same side moves to a farther band | no (band adopted silently; the 10 s timer is NOT reset) | – |
| Phone mode: different class, same band, >= 3 s since that side's last announcement | yes | class |
| Phone mode: different class, same band, < 3 s | no | – |
| Phone mode: different class in a farther band | no | farther rule wins |
| Device mode: different class, same band | no (until the 10 s repeat) | class rule off |
| Any non-Danger news while busy | no, and not marked as spoken: announced on the next free report | busy drop |
| Danger news while busy | yes; interrupts a non-Danger utterance (queue rule unchanged) | danger over busy |
| Left Danger and right Danger in the same report | yes, ONE merged utterance; no Danger interrupts the other | merge |
| Queued item dropped as stale (> 3 s) | that side (both, for a merge) is forgotten -> announced on the next report | stale fix |
| Reading text (hold active) | only Danger | hold |

## 5. Device-mode step-d expectations (glasses mock, `tools/device_test/seq_d.py`)

| Command (state before) | Expected speech | Why |
|---|---|---|
| `tof none both` | none | no obstacle; after 1 s the side counts as clear |
| `tof 800 both` (clear) | "Solda engel, 80 santim", then "Sağda engel, 80 santim" | new, Warning |
| `tof 400 both` after 800 | "Dikkat! Solda ve sağda engel, 40 santim" (one utterance) | closer band: Danger on both sides, merged |
| `tof 1200 both` < 10 s after the last announcement | silent | farther band, 10 s rule not reached |
| `tof 1200 both` >= 10 s after the last announcement | "Solda/Sağda engel, 1 metre" | 10 s repeat (also happens if the 10 s elapse while 1200 is held) |
| `tof 400 both` after 1200 | "Dikkat! Solda ve sağda engel, 40 santim" | closer band, merged |
| `tof 1010 both` (clear) | "... 1 metre" both | new, Info (1010 > 1000) |
| `tof 990 both` after 1010 | "... 1 metre" both | closer band: Warning (text still says 1 metre) |
| `tof 1010` / `990` alternating, < 10 s | silent | Warning is held until 1100 mm (hysteresis) |
| same alternation, > 10 s | one repeat per side per 10 s | repeat rule, not a hysteresis failure |
| `tof none right`, `tof 1500 left` | left only: "Solda engel, 1,5 metre" | right absent (set explicitly) |
| `tof none both`, wait >= 2 s, `tof 1500 both` | both sides announced again | cleared after 1 s, then new |
| `tof invalid both` | silent | invalid reading = no obstacle |
| hold `tof 1500 both` for > 10 s | repeat of both sides | 10 s rule |
| `battery 14` / `4` / `80` | "Gözlük pili yüzde 14, düşük." + "Pil düşük. Tam mod yerine tasarruf modu kullanılıyor." / "...yüzde 4, kritik. Hemen şarj edin." / "Pil yeterli. Gözlük yeniden bağlanıyor." | device status announcements |

Battery announcements in device mode (decisions D1, D9, 2026-11-08): the spoken warnings follow the glasses' flags (STATUS `lowBattery` / `critical`, MODE_STATE `override`); the app's own 15 % / 5 % thresholds are only a fallback when no flags are available. "Pil düşük. Tam mod yerine tasarruf modu kullanılıyor." is only spoken when `override=1`, which now means the Low cap really lowered the effective mode (user Full -> effective Saver). With user mode Home or Saver in Low, `override=0` and only the percent warning is spoken. In the mock's `streaming` scenario the user mode is Full, so `battery 14` still gives both sentences; `battery 14` in Home or Saver gives only "Gözlük pili yüzde 14, düşük."

Timing notes: one utterance takes 2-3 s on the phone; two non-Danger sides are spoken one after the other (~5 s). Only vision reports speak
(about 5 per second); ToF readings older than 500 ms are ignored. "Silent" checks must happen less than 10 s after the last announcement of
that side.

## 6. Proposals and open points (not protocol questions)

- The three PROPOSED constants above need tuning with users.
- Merged Danger always says "engel", even when both sides carry a class name (chosen for brevity; proposal).
- In rare sequences (a class spoken again less than 4 s after the same queue key, with the same or lower priority) the queue cooldown can
  suppress a class-change announcement while the policy records it as spoken. Effect: one missed class name until the next repeat (10 s).
  The 3 s class interval makes this unlikely; not covered by a test, not fixed.
- Phone mode now announces far less often than before (no repeat on every frame). Needs a check with users that 10 s is not too quiet.
