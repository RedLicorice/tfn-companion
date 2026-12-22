# Relay on iOS Implementation Plan (design §8 step 4)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The sideloaded app finds the bonded pebble, runs the Go relay over BLE NET in the background, and shows/controls it from a Pebble screen; a Linux harness proves firmware + core together before any iPhone test.

**Architecture:** A local Flutter plugin `packages/tfn_link` (Swift Package Manager, as the app already uses) holds all native code: a CoreBluetooth central with state restoration that shuttles BLE NET bytes to/from the gomobile `TfnCore.xcframework` (a SwiftPM binary target CI builds into the plugin), settings in `UserDefaults`, and a pigeon API to Dart. `AppDelegate` activates the link at launch, before any Flutter engine, so background relaunches work without UI. Flutter (Riverpod) only displays and edits.

**Tech Stack:** Flutter 3.50.4, pigeon 31.x, flutter_riverpod 3.x; Swift 5.9+, CoreBluetooth, AVFAudio; Go core of plan 1; Linux harness: Go + `tinygo.org/x/bluetooth` v0.17 (BlueZ).

**Spec:** `docs/superpowers/specs/2026-12-21-tfn-companion-design.md` (§4.1 phone part, §5, §6), wire: `docs/wire.md`.

## Global Constraints

- Public repo: never commit IPs, tailnet names, passwords, keys, personal data. Identity and board rules: `AGENTS.local.md`.
- No polling: CoreBluetooth delegate events, pending `connect()` (iOS completes it when the pebble appears), one-shot `DispatchWorkItem`s. No timers that re-check state.
- BLE NET UUIDs: service `e8b80001-4f68-4ef0-85dd-4ab07ad0037c`, rx (write without response) `e8b80002-…`, tx (notify) `e8b80003-…` (full values in `docs/wire.md`).
- Restore identifier `io.github.redlicorice.tfncompanion.central`. Background modes `bluetooth-central`, `audio`.
- Settings defaults: relay on, Internet/LAN/VPN on, VPN prefixes "", stay live off.
- Never break the iPhone link: the app never pairs, never cancels the system's connection to the pebble (`cancelPeripheralConnection` only drops the app's own use), never writes outside BLE NET.
- DNS: Go's default resolver on iOS already uses the system `getaddrinfo` (`net/conf.go`: darwin/ios prefer cgo), so VPN/MagicDNS names resolve as in Safari. No extra resolver code.
- Board use (Task 5) only under the board lock and never while `/api/ctl` reports MINERVA.

## Review Focus

1. The iPhone link (ANCS/AMS/CTS) keeps working while the app connects, relays, is killed and relaunched: the app only adds a use of the existing connection (device checklist, Task 6).
2. The pebble restarts mid-download: disconnect → relay stopped, pending reconnect, new HELLO after resubscribe, no stale relay receiving bytes (Task 2 test `testReconnectMakesFreshRelay`).
3. `canSendWriteWithoutResponse` false for a long time (busy link): nothing spins, bytes wait in the Go queue, the next `peripheralIsReady` resumes (Task 2 test `testPumpStopsWhenBusyAndResumes`).
4. Invalid VPN prefixes typed in the UI: an error shown, previous settings kept (Task 3 test + Task 4 widget test).
5. App killed by iOS in the background: relaunched by restoration, relay resumes with saved settings without the UI ever opening (device checklist, Task 6).

---

### Task 1: Plugin skeleton, pigeon API, xcframework in the build

**Files:**
- Create: `packages/tfn_link/` via `flutter create -t plugin --platforms ios --org io.github.redlicorice tfn_link` (drop the podspec and example; SwiftPM only), `packages/tfn_link/pigeons/link.dart`, generated `packages/tfn_link/lib/src/messages.g.dart` and `ios/tfn_link/Sources/tfn_link/Messages.g.swift`
- Modify: `packages/tfn_link/ios/tfn_link/Package.swift` (add `.binaryTarget(name: "TfnCore", path: "TfnCore.xcframework")`, dependency of `tfn_link`; iOS 15), `packages/tfn_link/.gitignore` (`ios/tfn_link/TfnCore.xcframework/`), root `pubspec.yaml` (path dependency `tfn_link`, `flutter_riverpod`), `ios/Runner/Info.plist`, `ios/Runner/AppDelegate.swift`, `.github/workflows/ci.yml`

**Interfaces — Produces (pigeon, `pigeons/link.dart`):**
```dart
enum BtState { unknown, off, unauthorized, unsupported, on }
enum PebbleState { none, connecting, connected, relaying }
class LinkStatus { BtState bt; PebbleState pebble; String? closedReason; bool wifiIp; String appId; int bytesIn; int bytesOut; bool live; }
class LinkSettings { bool relayEnabled; bool internet; bool lan; bool vpn; String vpnPrefixes; bool stayLive; }
@HostApi() abstract class LinkHostApi { LinkStatus status(); LinkSettings settings(); void setSettings(LinkSettings s); int proxyPort(); }
@FlutterApi() abstract class LinkEventsApi { void onStatus(LinkStatus s); }
```
`setSettings` fails with `PigeonError(code: "vpn_prefixes")` on bad CIDRs; `proxyPort` fails with code `"no_relay"` unless relaying. Swift: `public final class TfnLink` with `public static let shared` and `public func activate()` (idempotent); the plugin's `register(with:)` binds the pigeon APIs to `TfnLink.shared`.

- [ ] **Step 1:** Scaffold; `dart run pigeon --input pigeons/link.dart` (Dart out `lib/src/messages.g.dart`, Swift out `ios/tfn_link/Sources/tfn_link/Messages.g.swift`); the plugin's Dart `lib/tfn_link.dart` exports the generated API. Stub `TfnLink` returning defaults (status `bt: unknown, pebble: none`).
- [ ] **Step 2:** `Info.plist`: `UIBackgroundModes` [`bluetooth-central`, `audio`], `NSBluetoothAlwaysUsageDescription` ("TFN Companion connects to your pebble to give it a network."), `NSLocalNetworkUsageDescription` ("Lets your pebble reach devices on your network."). `AppDelegate.didFinishLaunching`: `TfnLink.shared.activate()` before `super`.
- [ ] **Step 3: CI:** the `ios` job builds the xcframework straight into `packages/tfn_link/ios/tfn_link/TfnCore.xcframework` (keep the zipped artifact), then `flutter build ios --release --no-codesign`. The Linux `flutter` job runs `flutter analyze` and `flutter test` at the root and in `packages/tfn_link`.
- [ ] **Step 4:** Locally `flutter analyze && flutter test` (root and plugin) PASS; commit `feat(link): tfn_link plugin with pigeon API and TfnCore`; push; `gh run watch`: all jobs green, ipa artifact present.

### Task 2: CoreBluetooth central and relay pump

**Files:**
- Create: `packages/tfn_link/ios/tfn_link/Sources/tfn_link/Central.swift` (CoreBluetooth), `Pump.swift`, `RelaySession.swift`
- Create: `ios/RunnerTests/PumpTests.swift`, `ios/RunnerTests/RelaySessionTests.swift`; modify `ci.yml` (iOS simulator test step)

**Interfaces:**
- Consumes: gomobile `TfncoreRelay`, `TfncoreNewRelay(_ link: TfncoreLinkProtocol?, _ error: NSErrorPointer)`, protocol `TfncoreLinkProtocol { wake(); state(_ wifiIP: Bool, appID: String?); closed(_ reason: String?) }`.
- Produces (internal, `@testable`):
  - `protocol BleWriter: AnyObject { var canSend: Bool { get }; var maxWrite: Int { get }; func write(_ data: Data) }`
  - `protocol RelayCore: AnyObject { func start(); func receive(_ d: Data) throws; func next(_ max: Int) -> Data?; func stop() }` (adapter `GoRelay` over `TfncoreRelay`)
  - `final class Pump { init(writer: BleWriter, core: RelayCore); func drain() }`: writes `core.next(writer.maxWrite)` while `canSend`; stops on nil or `!canSend`.
  - `final class RelaySession`: owns one `RelayCore` + `Pump` per subscription; `onSubscribed()`, `onNotification(Data)`, `onReady()`, `onDisconnected()`; reports `PebbleState`, counters, STATE, close reason through a delegate; all calls on one serial `DispatchQueue` (`link.queue`); Go callbacks hop onto it.
  - `Central`: `CBCentralManager(delegate:queue: link.queue, options: [restore id, showPowerAlert: false])`. Finding the pebble, in order: restored peripherals (`willRestoreState`), saved identifier (`retrievePeripherals(withIdentifiers:)`), `retrieveConnectedPeripherals(withServices: [BLE NET])`, else `scanForPeripherals(withServices: [BLE NET])` stopped at the first hit. Then `connect()` (pending, no timeout) → discover service/characteristics → `setNotifyValue(true, tx)` → session `onSubscribed`. Saves the peripheral identifier. `didDisconnect`: session `onDisconnected`, then `connect()` again. Relay disabled in settings: unsubscribe and `cancelPeripheralConnection`.
  - Closed by the peer ("bye"/"version"/"protocol"): unsubscribe tx; resubscribe only on the next connection or when the user re-enables the relay.

- [ ] **Step 1: Tests** with a `FakeWriter` and `FakeCore`: `testPumpWritesUntilEmpty` (3 chunks queued, `canSend` true: 3 writes each ≤ `maxWrite`); `testPumpStopsWhenBusyAndResumes` (`canSend` false after 1 write: 1 write; set true + `drain()`: remaining 2); `testReconnectMakesFreshRelay` (subscribe, disconnect, subscribe: second core is a new instance, first was stopped, bytes after reconnect go only to the second); `testPeerByeUnsubscribes` (core reports closed "bye": delegate gets `closedReason "bye"`, state `connected`, subscription off).
- [ ] **Step 2:** CI step after `flutter build ios --config-only --debug --simulator`: `xcodebuild test -workspace ios/Runner.xcworkspace -scheme Runner -destination "platform=iOS Simulator,id=$(xcrun simctl list devices available -j | jq -r '[.devices[][]|select(.name|startswith("iPhone"))][0].udid')"`. Push: FAIL (types missing).
- [ ] **Step 3:** Implement. Counters in `RelaySession` (bytes received/written).
- [ ] **Step 4:** Push, `gh run watch`: tests PASS, ipa built. Commit `feat(link): CoreBluetooth central and relay pump`.

### Task 3: Settings, status events, background grace, stay live

**Files:**
- Create: `Sources/tfn_link/Settings.swift`, `Sources/tfn_link/StatusHub.swift`, `Sources/tfn_link/Live.swift`; modify `TfnLink` (wire the pigeon host API); `ios/RunnerTests/SettingsTests.swift`, `StatusHubTests.swift`

**Interfaces — Produces:**
- `struct StoredSettings: Codable, Equatable` (fields of `LinkSettings`, defaults per Global Constraints), `final class SettingsStore { init(defaults: UserDefaults); var value: StoredSettings; func save(_ s: StoredSettings) throws }`: validates `vpnPrefixes` through `TfncoreRelay.setVPNPrefixes` semantics (a pure Swift CIDR check is enough: `a.b.c.d/n`, n ≤ 32) and throws `SettingsError.vpnPrefixes(String)`; on success applies reach/prefixes to the live relay.
- `final class StatusHub`: holds the latest `LinkStatus`; state changes are sent to Dart at once; counter-only changes are coalesced by a one-shot 1 s `DispatchWorkItem` armed by the first change (no periodic timer); nothing is sent while no Flutter listener is attached.
- Background grace: each BLE event while `UIApplication.applicationState == .background` begins a background task if none is running and re-arms a one-shot 25 s work item that ends it.
- `final class Live`: `AVAudioSession` `.playback` with `.mixWithOthers`, `AVAudioEngine` + `AVAudioPlayerNode` looping a 1 s silent buffer. Wanted while (`settings.stayLive` or STATE `appId == "MINERVA"`) and the pebble is connected; starts/stops on those events; if `setActive` fails in the background it stays off, `LinkStatus.live` false, and retries on the next foreground event (`UIApplication.didBecomeActiveNotification`).

- [ ] **Step 1: Tests:** `testDefaults` (fresh suite: relay on, all reach on, "", stay live off); `testBadPrefixKeepsOld` (save "10.8.0.0/24" then "10.8.0.0/24,x": throws, value still "10.8.0.0/24"); `testRoundTrip` (save, new store on same `UserDefaults`: equal); `testCountersCoalesced` (10 counter updates: 0 sends before the work item fires, 1 after); `testStateSentAtOnce`.
- [ ] **Step 2:** Push: FAIL. **Step 3:** Implement. **Step 4:** Push, `gh run watch`: PASS. Commit `feat(link): settings, status events, background grace, stay live`.

### Task 4: Pebble screen (Flutter)

**Files:**
- Create: `lib/link/link_provider.dart` (Riverpod: `linkStatusProvider` (StreamProvider fed by `LinkEventsApi` + initial `status()`), `linkSettingsProvider` (AsyncNotifier with `save`)), `lib/link/pebble_screen.dart`, `test/pebble_screen_test.dart`, `test/fake_link.dart` (fakes of `LinkHostApi` injected by provider override)
- Modify: `lib/main.dart` (home = `PebbleScreen`, `ProviderScope`)

Screen: a status header (Bluetooth off / no pebble → "Pair your pebble in iOS Settings > Bluetooth and on the pebble in SETUP > IPHONE" / connecting / connected / relaying, with Wi-Fi yes/no and the open app), traffic in/out (KB), relay switch, Reach: Internet / LAN / VPN switches, VPN prefixes text field (save on submit), Stay live switch with "live" indicator.

- [ ] **Step 1: Widget tests:** `shows pairing hint when no pebble`; `shows relaying with traffic` (status relaying, 2048/1024 bytes → "2 KB" / "1 KB"); `toggling LAN saves settings` (fake records `setSettings` with lan false, others unchanged); `bad prefixes show error and keep field` (fake throws `PlatformException(code: "vpn_prefixes")` → error text visible).
- [ ] **Step 2:** `flutter test`: FAIL. **Step 3:** Implement. **Step 4:** `flutter analyze && flutter test`: PASS. Commit `feat(ui): Pebble screen`; push; CI green.

### Task 5: Linux harness against the real pebble (needs the firmware's BLE NET merged)

**Files:** Create `tools/linux-phone/main.go` (own `go.mod` in `tools/linux-phone`, `replace` to `../../core`), `tools/linux-phone/README.md`

Before coding, read the merged firmware (`tfn-os/main/` BLE NET source) for who may use BLE NET. If only the iPhone's bond qualifies, ask the TFN OS session (session id in `AGENTS.local.md`) how a Linux test central can be allowed (e.g. a console command), and wait for its answer.

Behavior: `linux-phone -addr <pebble MAC> -proxy 127.0.0.1:8080`: BlueZ adapter, connect, MTU exchange, find BLE NET, subscribe tx; `relay.New` with the plan 1 `Config`; tx notifications → `Receive`; `OnWake` → write `Next(mtu-3)` chunks without response (tinygo's write is blocking on BlueZ, so a writer goroutine fed by `OnWake` signals through a 1-slot channel); `ServeProxy` on `-proxy`; SIGINT → `Stop`, drain BYE, disconnect. Logs STATE and close reasons.

- [ ] **Step 1:** Under the board lock (not while MINERVA is open): run the harness; `curl http://127.0.0.1:8080/api/ctl` returns the pebble's JSON over Bluetooth; with the pebble's Wi-Fi off, a pebble network app (e.g. weather refresh, or the console `ping`/`http` command if present) gets its data through the harness (log shows TCP flows). Record results in `tools/linux-phone/README.md` (no addresses).
- [ ] **Step 2:** Commit `feat(tools): Linux phone harness for BLE NET`.

### Task 6: Device checklist and first release

**Files:** Create `docs/device-test.md`

Checklist (the user, on the iPhone): install the ipa; ANCS notifications still arrive, now playing still works; app shows "relaying"; with home Wi-Fi off on the pebble, a pebble app reaches the internet; LAN/VPN toggles take effect; lock the phone 10 min, the pebble still reaches the internet; open many heavy apps until iOS evicts the companion, then restart the pebble: the app relaunches and relays (state restoration; a swipe-kill from the switcher disables restoration by iOS design until the app is opened again); stay live with MINERVA open.

- [ ] **Step 1:** Write the checklist; commit `docs: device test checklist`; tag `v0.1.0`, push the tag; `gh run watch`: release with `tfn-companion-unsigned.ipa`.
