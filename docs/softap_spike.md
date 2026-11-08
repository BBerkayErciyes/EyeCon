# S1 spike: joining the glasses' SoftAP (Android 10+)

Branch `spike/softap-wifi`. Status: code written and unit-tested against fakes; **nothing has run on a
phone** (everything marked "unverified" below is *doğrulanmadı*). No screen or flow calls it.

## 0. What already exists (read this first)

The app already has a working-by-design join path, wired into device mode:

| Piece | File |
|---|---|
| Port | `lib/domain/ports/device_network_port.dart` (`DeviceNetworkPort.join/leave`) |
| Dart client | `lib/data/device/android_network_adapter.dart` (`eyecon/network`, `eyecon/network_events`) |
| Kotlin | `android/.../NetworkJoiner.kt` (`WifiNetworkSpecifier` + `requestNetwork` + `bindProcessToNetwork`, legacy `WifiManager` path below API 29) |
| Use | `DeviceSignalSource` joins before starting the WebSocket link, unless `EYECON_NET=none` |

`EYECON_NET=wifi` (default) therefore means "join with the saved SSID/passphrase through
`DeviceNetworkPort`"; `EYECON_NET=none` skips the join and connects straight to `EYECON_DEVICE_URI`
(mock use). There is no placeholder; the seam is real.

The spike adds a **second, separate** connector on its own channels (`eyecon/softap`,
`eyecon/softap_events`) with a richer result type, as requested. Both bind the process to a network, so
**they must never be used at the same time**. The follow-up should merge them (see section 7).

## 1. Design

```
domain/ports/soft_ap_connector.dart      SoftApConnector, SoftApState/Status, SoftApFailure, SoftApResult
data/mocks/fake_soft_ap_connector.dart   FakeSoftApConnector (tests, EYECON_ENV=mock)
data/device/android_soft_ap_connector.dart  AndroidSoftApConnector (MethodChannel client)
android/.../SoftApConnector.kt           ConnectivityManager.requestNetwork + WifiNetworkSpecifier
app/providers/soft_ap_providers.dart     softApConnectorProvider (nothing reads it)
```

* `connect({ssid, passphrase, timeout}) -> SoftApResult` never throws for expected failures.
* `disconnect()` always safe; `states` is a broadcast stream of `SoftApState(status, failure?)`.
* Statuses: `idle, connecting, connected, lost, failed`. A second `connect` replaces the first; the stale
  answer of the replaced call is ignored.
* The provider returns the real connector only for `EYECON_ENV=device` on Android; everything else
  (phone, mock, iOS, desktop, tests) gets the fake.

### Failure types

| `SoftApFailure` | Source |
|---|---|
| `unsupportedApi` | Kotlin: API < 29 (no legacy path in the spike), or no platform side (iOS/desktop) |
| `permissionDenied` | `SecurityException` from `requestNetwork` |
| `invalidArguments` | blank SSID, passphrase not 8..63 characters |
| `userDenied` | `onUnavailable` within 2.5 s of `connect` (**heuristic, unverified**) |
| `timeout` | `onUnavailable` within 1 s of the requested timeout (**heuristic, unverified**) |
| `unavailable` | any other `onUnavailable`: SSID not found **or wrong passphrase** |
| `connectionLost` | reserved: a pending attempt cut off by a loss |
| `unknown` | anything else |

**Wrong passphrase cannot be told apart from "SSID not found"**: Android reports both as
`onUnavailable` (unverified, but that is the documented callback set). The UI must say "could not join;
check that the glasses are on and nearby" for `unavailable`, not "wrong password".

## 2. Android behaviour (unverified unless stated)

* **System dialog.** `WifiNetworkSpecifier` makes Android show a "connect to device" confirmation the first
  time. The app cannot skip it. If the user rejects it, `onUnavailable` follows. Whether it is shown again
  on later attempts for the same SSID: *doğrulanmadı*.
* **"No internet" notice.** The request removes `NET_CAPABILITY_INTERNET`, so the system should treat the
  network as intended for local use and not drop it for lack of internet. A notification or the Wi-Fi
  panel may still say "no internet": *doğrulanmadı*.
* **Network choice.** The request is app-scoped: the phone's normal Wi-Fi is not changed; the specifier
  network is a second, app-only connection. On many devices the phone leaves its current Wi-Fi while the
  request is active (single-radio limit): *doğrulanmadı* on the test phone.
* **`bindProcessToNetwork`.** After `onAvailable` all new sockets of the process use the SoftAP network
  until `bindProcessToNetwork(null)` (on `onLost` and `disconnect`). While bound, the app has **no internet**
  (OCR/TTS/ML Kit are offline; Google Play Services calls would fail). SOS is a cellular voice call and is
  not affected: *doğrulanmadı*.
* **`dart:io` sockets.** `WebSocket.connect` opens ordinary process sockets, so they follow the process
  binding. Sockets created *before* the binding keep their old route. The WebSocket must therefore be
  opened only after `connect` returned success: *doğrulanmadı* on a device.
* **Permissions.** `CHANGE_NETWORK_STATE`, `CHANGE_WIFI_STATE`, `ACCESS_WIFI_STATE`,
  `ACCESS_NETWORK_STATE` and `NEARBY_WIFI_DEVICES` (`neverForLocation`) are already in the manifest. No
  location permission is needed for `WifiNetworkSpecifier`; I know of no case where it is (unverified for
  Android 10..12 on this phone). No manifest change was made.
* **Loss.** `onLost` unbinds the process and emits `lost`. Android keeps the request active and calls
  `onAvailable` again when the network returns; the connector then emits `connected` and re-binds.
* **Timeout.** The timeout is passed to `requestNetwork(request, callback, timeoutMs)`; `onUnavailable`
  fires at the end.
* **Secrets.** The SSID and passphrase are never logged anywhere (not in `kDebugMode` either), never put in
  error messages, states or results. A unit test checks the Dart side.

## 3. Cleartext (`ws://192.168.4.1:8765/ws`)

Facts from the repo: `targetSdk` is 36 (merged release manifest), `minSdk` 24. `AndroidManifest.xml` has no
`usesCleartextTraffic` and no `networkSecurityConfig` (`res/xml` does not exist).

* For `targetSdk >= 28` Android's *default* is "cleartext not permitted" for components that honour
  `NetworkSecurityPolicy` (`HttpURLConnection`, OkHttp, WebView, Cronet).
* The app's link uses `dart:io` (`WebSocket.connect` -> `HttpClient` over Dart's own sockets). The Dart VM
  does **not** consult `NetworkSecurityPolicy`, so `ws://` from `dart:io` is, to my knowledge, **not**
  blocked in release either. This is the expectation, **not verified on a release build** (*doğrulanmadı*).
  The existing demo APK was never run against a real glasses SoftAP.
* If a release build does block it (or a future plugin uses OkHttp for the same traffic), the fix is a
  scoped network security config, **not** the global flag:

`android/app/src/main/res/xml/network_security_config.xml` (proposal, not added):

```xml
<?xml version="1.0" encoding="utf-8"?>
<network-security-config>
    <base-config cleartextTrafficPermitted="false" />
    <domain-config cleartextTrafficPermitted="true">
        <domain includeSubdomains="false">192.168.4.1</domain>
    </domain-config>
</network-security-config>
```

and in `<application ... android:networkSecurityConfig="@xml/network_security_config">`.
IP-address domains are accepted in `domain-config` on API 24+ (unverified on this phone). Do **not** set
`android:usesCleartextTraffic="true"`. Development against the PC mock uses `127.0.0.1`/LAN addresses and
`debug` builds; a debug-only `src/debug` config could allow those if ever needed.

## 4. Tests

* Dart: `test/data/soft_ap_connector_test.dart` (25 tests): fake (success, rejection, timeout, wrong
  passphrase, loss and return, connect again, disconnect, no secrets in states); Android client with a mocked
  channel (arguments, every error code, the user-denied / unavailable / timeout heuristic, no platform side,
  loss events, stale answers, disconnect); provider.
* Kotlin: **no JVM unit test.** The module has no `test` source set or JUnit/Robolectric dependency, and the
  class is almost entirely framework calls (`ConnectivityManager`, `WifiNetworkSpecifier`) that need
  Robolectric or a device to mean anything. `./gradlew :app:compileDebugKotlin` was run and compiles; behaviour
  is covered only by the phone checklist below.

## 5. Phone checklist (hotspot) , none of it done yet

Preparation: a second phone (or the glasses) as a hotspot with a known SSID and a WPA2 passphrase of 8+
characters; a laptop running `tools/mock_esp32` reachable from that hotspot is a good stand-in server (join the
laptop to the same hotspot; use the laptop's hotspot-side IP in `EYECON_DEVICE_URI`). The spike has no UI:
call `ref.read(softApConnectorProvider).connect(...)` from a temporary debug button or a test harness; do not
commit that button.

| # | Step | Expected |
|---|---|---|
| 1 | Call `connect` with the right SSID/passphrase, hotspot on | System dialog appears; after accepting, `connecting -> connected`, result success |
| 2 | While connected, open `ws://<hotspot-ip>:8765/ws` with `dart:io` | Handshake works with no internet on the network; frames/TOF flow |
| 3 | Check the phone's own internet (browser) while bound | No internet for the app; note what the system shows ("no internet" notice?) |
| 4 | `connect` again while connected | Previous request replaced; ends `connected` again |
| 5 | Reject the system dialog | `failed(userDenied)` (if it came within 2.5 s) or `failed(unavailable)`; record the elapsed time |
| 6 | Wrong passphrase | Expect `failed(unavailable)` after a delay; record whether any extra system message appears |
| 7 | SSID not in range / hotspot off | `failed(unavailable)`, or `timeout` after the requested time |
| 8 | Hotspot off while connected | `lost` event; process unbound (browser/other traffic recovers) |
| 9 | Hotspot back on | `connected` event again without calling `connect` |
| 10 | `disconnect` | `idle`; Wi-Fi returns to the usual network; sockets use the normal route again |
| 11 | Android 9 or older device (if one exists) | `failed(unsupportedApi)` |
| 12 | Release build, glasses/hotspot, `ws://192.168.4.1` | Does the cleartext policy block `dart:io` WebSocket? If yes, add the config in section 3 and re-test |
| 13 | Run during an SOS call attempt | The cellular call is unaffected by the process binding |
| 14 | Log review | Neither SSID nor passphrase appears in `adb logcat` or the app log (check by search) |

## 6. Not decided / not done

* No legacy (API < 29) path: the spike returns `unsupportedApi`. The existing `NetworkJoiner` has one.
* No persistence, no pairing UI, no automatic reconnect policy beyond what Android does itself.
* The user-denied and timeout classification is a timing heuristic and may be wrong.

## 7. Recommended follow-up

Merge instead of keeping two paths: give `DeviceNetworkPort` the richer result and failure types from this
spike, move the channel names and Kotlin class together, delete the duplicate, and have `DeviceSignalSource`
use the merged one. Do this after the phone checks above confirm the behaviour.
