# TFN Companion: the iPhone companion of the TFN OS pebble

Status: design, 2026-12-21. Owner: RedLicorice. Repo: `tfn-companion` (this repo).

> Changed on 2026-12-23 by the user: the app handles several TFN OS devices, over Bluetooth or by address, and offers
> everything their web pages offer. `docs/superpowers/plans/2026-12-23-devices-and-web.md` replaces the single-pebble
> parts of 4.3 and 5.

## 1. Intent

The "pebble" is the user's round pocket device: a Waveshare ESP32-S3-Touch-AMOLED-1.75C (466x466 AMOLED, mic,
speaker, 6-axis IMU, no magnetometer) running the user's fork of TFN OS. It is not a watch. It already bonds with the
user's iPhone over Bluetooth LE with no app (`tfn-os/main/ios_link.c`: ANCS notifications, AMS now playing, CTS time).

Away from home Wi-Fi the pebble is cut off from everything. The companion is an iOS app that makes the iPhone the
pebble's way out, and the comfortable place to manage it:

1. **Relay.** Through the iPhone the pebble reaches the internet, the user's LAN and the devices on the iPhone's
   Tailscale/WireGuard VPN (the user's PC, the Minerva phones), as if it were on Wi-Fi.
2. **MINERVA anywhere.** The MINERVA app on the pebble (hold to talk with the Minerva assistant, whose brain is a
   Minerva phone at home on the tailnet) works away from home: the iPhone forwards MINERVA's encrypted stream to the
   Minerva phone over the VPN. The iPhone does not run Minerva and cannot read the stream.
3. **Management.** From the iPhone: install, update, remove and order the pebble's apps; choose which iPhone apps'
   notifications reach the pebble and when it stays quiet; change settings (brightness, sounds, Wi-Fi networks);
   when a lot of data must move, the iPhone joins the pebble's own Wi-Fi hotspot for the transfer by itself.

The user preferred Flutter for the app. The user approved GitHub Actions macOS runners for the build, within the free
quota, with Codemagic (500 free minutes/month) as the fallback.

## 2. Goals, non-goals, anti-goals

Goals:
- Every pebble app that uses the network works over the iPhone unchanged, with no Wi-Fi.
- The relay keeps working with the iPhone locked in a pocket (iOS background Bluetooth), and comes back by itself
  after the pebble or the phone restarts.
- Management works over Bluetooth alone; Wi-Fi is only a speed-up for bulk data.
- An installable `.ipa`, built for free, sideloaded with the user's free Apple ID.

Non-goals (decided with the user):
- Turn-by-turn navigation (dropped by the user).
- AirTag / Find My locations (no API on iOS). The "tracker radar" idea (any nearby tracker on ORB RADAR, relative
  positioning from the pebble's own IMU) needs no phone: it went to the TFN OS session.
- Speech or AI on the iPhone. Voice stays with MINERVA; no cloud voice model.
- Android, iPad layouts, App Store release.

Anti-goals (a failure even if it works):
- Breaking or degrading the existing iPhone link (ANCS/AMS/CTS) or the other 2 Bluetooth links of the pebble.
- The iPhone seeing MINERVA's plaintext, or any secret leaving the user's devices.
- Any paid service or API call without the user's explicit OK.
- Polling designs: no periodic re-checks, no sleep-and-retry loops. Events, callbacks, one-shot timers only
  (CoreBluetooth delegates, `NWConnection` state handlers, lwIP/netstack callbacks, NimBLE events).
- Draining the iPhone's battery while the pebble is idle (no traffic = no work).

## 3. Constraints

- **Ownership.** This repo: the iOS app, its relay core, test harnesses, CI. The TFN OS firmware
  (`ESP32-AMOLED-TOUCH-1.75C/tfn-os`, branch main, never push to its origin `TFNOS/tfn-os`) is changed only by the
  TFN OS session, after the user's OK. The Minerva repo (`~/repos/Minerva`, including
  `companions/tfnos-minerva`) is changed only by the Minerva sessions. This repo files requests, never edits them.
- **App GATT rule (ABI rev 38, `tfn-os/sdk/docs/api.md`, `tfn-os/main/tfn/gatt.h`).** An app's own GATT service works only while that app is
  open on the pebble. So the relay and management, which must work whatever app is open, need a system service in
  the firmware, not a pebble app. The bonded iPhone link may use app services too (`app_gatt.c` takes any central).
- **Bluetooth budget.** The iPhone keeps a single connection to the pebble for every service (the iPhone link, the
  relay, MINERVA). Today that link idles at a 405-420 ms interval (latency 3) and drops to 30-45 ms only while the
  IPHONE app is on screen (`ios_link.c`); the 11.25 ms / 2M PHY tuning of `app_gatt.c tune()` applies only to app
  centrals. iOS uses multiples of 15 ms. Plan for about 20 KB/s at a fast interval (one 244-byte packet per event at
  ~11-15 ms), up to ~30 KB/s with two packets per event. BLE NET needs its own speed policy (4.1).
- **No Mac.** Development is on Linux. iOS builds only on CI (macOS runner). Everything that can run on Linux is
  tested on Linux first.
- **Free signing.** Free Apple ID: re-sign every 7 days, 3 apps, a limited set of capabilities (see 7.3).
- **Shared board.** The real pebble is shared with other work: the lock, the serial rules and its address are in
  `AGENTS.local.md` (gitignored, never committed: the repo is public). Never disturb the pebble while
  `GET /api/ctl` reports the app MINERVA.
- Commits as RedLicorice (identity in `AGENTS.local.md`). Containers: podman. Code and docs in English.

## 4. Architecture

```
pebble (TFN OS)                          iPhone (companion)                          the world
------------------------------------     ----------------------------------------    ----------------------
apps' sockets (lwIP)                     Swift: CoreBluetooth central,               internet
  -> "BLE net" netif 10.77.0.2  <=GATT=>   background + state restoration    ->      LAN of the iPhone
web server /api (also on the netif)      Go relay core (gVisor netstack,             Tailscale/WireGuard
MINERVA app GATT service  <=====GATT=>     gomobile xcframework): TCP/UDP    ->      (iPhone's VPN routes)
iPhone link (ANCS/AMS/CTS), unchanged      forwarders, DNS, dial-in to pebble        Minerva phone :7457
                                         Flutter UI (pigeon channel to Swift)
```

### 4.1 The relay: an IP link over Bluetooth (firmware + this repo)

The pebble gets a real network interface over Bluetooth, so every app's sockets work unchanged (store, weather,
MINERVA's Wi-Fi path, the WireGuard extra, NTP...).

**Firmware part (request to the TFN OS session; behind its own config option, zero effect when off):**
- A system GATT service "BLE NET", present whenever the option is on (not tied to an open app), usable only by the
  bonded iPhone link over an encrypted link. rx = write without response (phone to pebble), tx = notify.
- An `esp_netif` point-to-point interface fed by that service: pebble 10.77.0.2/30, gateway and DNS 10.77.0.1.
  It is the default route only while Wi-Fi STA has no IP; with Wi-Fi up, Wi-Fi wins and the netif stays up for
  phone-to-pebble traffic only.
- The pebble's web server answers on this netif too, behind the same web password gate (`main/web_auth.c`).
- Interface MTU 1280.
- **Speed policy (my call; BLE NET owns it, coordinated with `ios_link.c`, which keeps owning the idle interval):**
  the first IP frame in either direction asks for the fast interval (the shortest the iPhone grants, 15 ms on iOS)
  and the 2M PHY; a one-shot idle timer (my call: 5 s with no IP frame, re-armed by each frame) asks for the idle
  interval again. No traffic = the link is as cheap as today.
- **State events:** the pebble sends a `STATE` frame (4.1 wire format) at subscribe and on each change of: Wi-Fi STA
  has an IP or not, the open app's id. The phone uses it to start and stop the MINERVA bridge (4.2) and to know
  whether the Wi-Fi path to the pebble exists.
- **Hotspot route:** an `/api` route to start and stop the hotspot with WPA2 and a random per-session passphrase
  that the route returns (over the encrypted Bluetooth relay), instead of today's open network (my call: an open
  network would expose the web password and the packages to anyone nearby).

**Wire format (proposed; the TFN OS session may adjust, both sides then follow `docs/wire.md` in this repo):**
a byte stream in each direction (rx writes and tx notifications concatenated, ATT keeps order), made of frames
`[type u8][len u16 LE][payload]`:
- `0x00 HELLO` {version u8 = 1, flags u8}: first frame each way after subscribe; a version mismatch closes the relay.
- `0x01 IP` one IPv4 packet (len <= 1280).
- `0x02 BYE`: the sender stops the relay (the phone app quits, the user turns the relay off).
- `0x03 STATE` (pebble to phone only) {wifi_ip u8 (0/1), app_id: the open app's id, UTF-8, may be empty}.
Flow control is Bluetooth's own: the phone writes when `peripheralIsReady(toSendWriteWithoutResponse:)` says so;
the pebble queues on `TFN_GATT_E_BUSY`-style back-pressure and drops IP packets (not partial frames) when its queue
is full (TCP recovers).

**Phone part (this repo):**
- **Go relay core** (`core/`, Go, gVisor `tcpip` stack, compiled with gomobile to an xcframework; the same package
  builds on Linux). It takes IP packets from the pebble and gives packets back; TCP and UDP forwarders terminate each
  pebble flow inside the netstack and open the matching real socket with Go's `net` dialer, which on iOS goes through
  the system routes, so the iPhone's Tailscale/WireGuard tunnels and LAN are reachable. This is the tun2socks
  "direct" pattern (xjasonlyu/tun2socks is the reference; reuse its code where the licence fits, do not reinvent it).
- **DNS:** queries to 10.77.0.1:53 are answered by the core with the iPhone's resolver (so Tailscale MagicDNS names
  work); other DNS servers are just forwarded UDP.
- **Dial-in:** the core can open TCP connections *to* the pebble (10.77.0.2) inside the netstack; management uses
  this to reach the pebble's `/api` over Bluetooth (4.3).
- **Reach toggles** (my call): Settings > Relay: Internet / LAN / VPN, each on by default; a destination outside the
  allowed classes gets a TCP RST / ICMP unreachable. The pebble runs third-party store apps, so the user can close
  the LAN and VPN to them.
- **Swift shell** (`ios/Runner/...`): CoreBluetooth central with `bluetooth-central` background mode and state
  restoration (`CBCentralManagerOptionRestoreIdentifierKey`); it finds the already-connected pebble with
  `retrieveConnectedPeripherals(withServices:)` (the iPhone link exists before the app), subscribes to BLE NET tx and
  shuttles frames between CoreBluetooth and the Go core. All event-driven.

### 4.2 MINERVA anywhere (Minerva-side request + this repo)

Today MINERVA links to the Minerva phone either over Wi-Fi/tailnet (the board connects to port 7457, TLS, 24 kHz
audio) or over Bluetooth with the Minerva phone as the central (it writes `T`, then the same mutual TLS runs over
MINERVA's own GATT service `6d696e65-7276-6100-0000-636f6d700010`, the board the TLS client, 16 kHz audio). See
`~/repos/Minerva/docs/companion.md`.

Over the relay, 24 kHz PCM both ways does not fit 30 KB/s, so the companion bridges the **Bluetooth** path (my call):
when a `STATE` frame says the MINERVA app is open and the pebble has no Wi-Fi IP (MINERVA uses its Bluetooth path
only then: `mnv_link.c board_ip`), the iPhone subscribes to MINERVA's GATT
service, writes `T`, and pipes the byte stream both ways to `<minerva phone>:7457` over the iPhone's VPN. The TLS
stays end to end between the pebble and the Minerva phone; the pinned keys make the iPhone a blind pipe.

Needed from the Minerva session: the phone's listener must accept a stream that is a relayed Bluetooth link (TLS
server role as on Bluetooth, 16 kHz audio), for example via a one-byte preface or a second port; their choice. The
companion app stores the Minerva phone's address (tailnet name or IP) in its settings.

### 4.3 Management (this repo, over the existing web API)

The pebble's web API already covers most of it (`/api/apps`, `/api/ctl`, `/api/screen`, `/api/power`, `/api/notify`,
`/api/fs`, ...; `tfn-os/main/web_*.c`, guarded by the web password: see `tfn-os/docs/security.md` 2.2). The
companion calls the same API over the relay's dial-in (Bluetooth) or over Wi-Fi when the iPhone shares a network
with the pebble. No new management protocol. The web password, when set, lives in the iOS Keychain.

Screens:
- **Pebble:** link state, battery, firmware version, relay on/off and traffic.
- **Apps:** installed apps (order by drag, remove, update), and the store catalogue to install from. The pebble
  downloads store packages itself through the relay; the phone only asks (existing store/install routes; signed
  packages as today).
- **Notifications:** per iPhone app (by bundle id, learned from the notifications the pebble has seen): ON / LIST
  ONLY / OFF; do-not-disturb hours. *Firmware gap:* today iPhone notices are posted under one app name, and DND has 3
  presets (`main/notify.h`). Request to the TFN OS session: a per-bundle-id filter applied in `ios_link.c`, a free DND
  window, and an `/api` route to read the seen bundle ids and set the filter.
- **Settings:** brightness, sounds, Wi-Fi networks, web password, through the existing routes.

**Wi-Fi for bulk data:** for a transfer above a threshold (my call: 256 KB, e.g. an app package uploaded from the
phone or a file from `/api/fs`), the app asks the pebble to start its hotspot (open network, `main/wifi.c`
`hotspot_up`; firmware gap: the WPA2 hotspot route of 4.1), joins it with
`NEHotspotConfiguration` and the returned passphrase, transfers over the pebble's AP address, then leaves the network and asks the pebble to stop
the hotspot. If the capability is not available under free signing, the app tells the user to join the network in
Settings and waits for the Wi-Fi path event (`NWPathMonitor`), never by polling.

## 5. The app

- **Flutter** for all screens (Dart, Material 3, dark theme by default to match the AMOLED pebble). State with
  Riverpod (my call). Platform channel to Swift with `pigeon` (typed, generated).
- **Swift** for what must run in the background: CoreBluetooth, the Go core, the MINERVA bridge, Network framework.
  Flutter is only the UI and may be suspended without stopping the relay.
- **Background limit.** With the iPhone locked, iOS runs the app only on Bluetooth events (plus a one-shot
  `beginBackgroundTask` grace of up to ~30 s after each, my call). Traffic the pebble starts (hold to talk, a fetch)
  and its answers work; data the far side sends unasked while the pebble is silent (e.g. a Minerva message out of
  the blue) waits until the pebble's next traffic.
- **Live on demand (the user's choice).** By default the app saves battery as above. When the pebble asks for it,
  the app keeps itself awake with a silent background audio session (`audio` background mode, mixable with other
  audio; fine for sideloading) until the need ends, so unprompted data arrives at once. The need starts when a
  `STATE` frame shows the MINERVA app open (my call: MINERVA is the case the user named) or the user turns on
  "Stay live" in the app, and ends when MINERVA closes, the link drops, or the user turns it off. Risk to check on
  the device first: iOS may refuse to start the audio session from the background; then "Stay live" can only start
  while the app is in the foreground, and the app says so.
- Identity: one pebble per app install (the bonded one). Pairing stays in iOS Settings > Bluetooth / the pebble's
  SETUP > IPHONE, as today; the app guides the user there when no bonded pebble is connected.

## 6. Testing

- **Go core:** unit tests on Linux with a fake pebble (an in-memory netstack on the other end): TCP/UDP forwarding,
  DNS, reach toggles, dial-in, framing (fuzz the frame parser).
- **Linux harness** (`tools/linux-phone/`, Go): the same core plus BlueZ (D-Bus) acting as "the iPhone" against the
  real pebble, once the firmware's BLE NET exists. It proves the firmware and the core together before any iOS build.
  Respect the board lock rules.
- **MINERVA bridge:** the same harness pipes MINERVA's GATT to a Minerva phone's 7457 once the Minerva side is ready.
- **Flutter:** widget tests for screens with a fake platform channel; API client tests against recorded `/api`
  answers of the real pebble.
- **iOS:** CI builds and runs the Swift/Flutter unit tests on the macOS runner; the user sideloads and does the final
  on-device checks (a short checklist in `docs/device-test.md`).

## 7. Build and install

### 7.1 CI
GitHub Actions in a RedLicorice repo: `flutter build ios --release --no-codesign`, zip `Payload/Runner.app` into
`tfn-companion-unsigned.ipa`, upload it as an artifact and as a release asset on tags. The Go core is built in the
same job (`gomobile bind -target=ios`). Linux jobs run the Go and Flutter tests (cheap). macOS minutes only on
pushes to main and tags.

### 7.2 Repo visibility
Public, `RedLicorice/tfn-companion` (the user's choice: unlimited free macOS minutes). So nothing private goes in
it: no IPs, tailnet names, passwords, keys or personal data; those live only in the app's settings/Keychain on the
phone.

### 7.3 Sideloading
AltStore / SideStore / Sideloadly with the user's free Apple ID. Background modes (`bluetooth-central`) need only
Info.plist keys. `NEHotspotConfiguration` needs the Hotspot Configuration capability, which free signing may refuse:
4.3 has the fallback. No Network Extension (not available to free accounts, and not needed: the relay is plain app
sockets).

## 8. Order of work

1. CI skeleton: a Flutter app that builds an unsigned `.ipa` on Actions; the user sideloads it once (proves the path).
2. Go relay core with Linux tests.
3. Requests filed: TFN OS session (BLE NET, notification filter API, hotspot route), Minerva session (relayed
   Bluetooth stream on 7457).
4. Swift Bluetooth shell + relay on iOS; Linux harness against the pebble when the firmware lands.
5. Management screens.
6. MINERVA bridge.
7. Wi-Fi for bulk data.

## 9. Left to the builder

Library versions; Go module layout; how the gVisor forwarders are wired (follow tun2socks); Flutter screen layout and
navigation; the pigeon API shape; the exact `/api` calls per screen (read `tfn-os/main/web_*.c`); CI caching.

## 10. Calls made by the designer (not discussed with the user)

Go + gVisor for the relay core; IP-level relay rather than a per-app socket API; the BLE NET wire format and its
STATE frame; the 10.77.0.0/30 addresses; MTU 1280; the speed policy (fast on traffic, idle after 5 s); reach toggles
default on; bridging MINERVA's Bluetooth path rather than its Wi-Fi path; a WPA2 per-session hotspot instead of the
open one; Riverpod + pigeon; the 256 KB Wi-Fi threshold; screens in 4.3.
