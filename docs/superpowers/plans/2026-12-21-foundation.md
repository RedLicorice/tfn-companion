# TFN Companion Foundation Implementation Plan (design §8 steps 1-3)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A public repo whose CI builds an unsigned, sideloadable `.ipa` and a Go relay core (tested on Linux, bound for iOS), plus the wire spec and the firmware requests filed.

**Architecture:** Flutter app at the repo root (`lib/`, `ios/`). Go module `core/` holds the BLE NET wire codec, the reach policy and the relay (gVisor netstack: TCP/UDP forwarders, DNS, dial-in to the pebble, loopback proxy to the pebble's web server). `core/mobile` is the thin gomobile surface Swift will call in the next plan.

**Tech Stack:** Go (toolchain from `go.mod`), `gvisor.dev/gvisor@go`, `golang.org/x/net/dns/dnsmessage`, `go.uber.org/goleak` (tests), gomobile; Flutter stable, Material 3; GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-21-tfn-companion-design.md`

Later plans, written when their inputs exist: (2) Swift Bluetooth shell + relay on iOS + Linux BlueZ harness (needs firmware BLE NET); (3) management screens; (4) MINERVA bridge (needs the Minerva side, UMI session); (5) Wi-Fi bulk.

## Global Constraints

- Repo `RedLicorice/tfn-companion`, public. Never commit IPs, tailnet names, passwords, keys, local paths, personal data (`AGENTS.local.md` is gitignored; read it for identity and board rules).
- Commit as RedLicorice: `git -c user.name=RedLicorice -c user.email=<from AGENTS.local.md> commit`.
- No polling: events, callbacks, one-shot timers/deadlines only. Blocking reads in a goroutine are fine.
- No paid API calls. Containers: podman. Code and docs in English.
- Never edit `tfn-os/` or `~/repos/Minerva`; requests only (Task 9).
- Wire: frames `[type u8][len u16 LE][payload]`; HELLO 0x00 {version=1, flags}; IP 0x01 (IPv4, len ≤ 1280); BYE 0x02; STATE 0x03 {wifi_ip u8, app_id UTF-8}. Pebble 10.77.0.2/30, phone side (gateway, DNS) 10.77.0.1, MTU 1280.
- Reach toggles Internet / LAN / VPN, all on by default.
- Bundle id `io.github.redlicorice.tfncompanion` (my call). License MIT (my call: gVisor is Apache-2.0; tun2socks is GPL-3.0, so follow its pattern, do not copy its code).

## Review Focus

1. A frame split at any byte across BLE writes/notifications, or many frames in one write: decoded exactly once, in order (Task 2 fuzz).
2. The pebble targets the phone's loopback, multicast/broadcast or the link subnet itself: refused, so it can never reach the app's own loopback proxy (Task 3).
3. A long download while BLE is slow: the outbound queue stays bounded, drops whole IP frames, never cuts a frame, never drops HELLO/BYE (Task 7).
4. A destination that refuses or times out: the pebble's TCP gets a RST promptly instead of hanging (Task 4).
5. `Stop()` with flows open: every goroutine ends (goleak), BYE is queued last (Task 7).

---

### Task 1: Repo, Flutter skeleton, CI that produces the unsigned .ipa

**Files:**
- Create: `LICENSE`, `README.md` (5 lines: what it is, how to sideload the CI `.ipa`)
- Create: Flutter project at root via `podman run --rm -v "$PWD":/w:Z -w /w ghcr.io/cirruslabs/flutter:stable flutter create --org io.github.redlicorice --project-name tfncompanion --platforms ios .` (no Flutter on this PC)
- Modify: `lib/main.dart` (one screen, title "TFN Companion", Material 3, `ThemeMode.dark`), `test/widget_test.dart`
- Create: `.github/workflows/ci.yml`

- [ ] **Step 1: Widget test** `app shows its title`: pump `TfnCompanionApp()`, expect `find.text('TFN Companion')` finds one widget and `Theme.of(ctx).brightness == Brightness.dark`.
- [ ] **Step 2:** Run `flutter test` in the container: FAIL (default counter app).
- [ ] **Step 3:** Replace `lib/main.dart` with `class TfnCompanionApp extends StatelessWidget` (dark M3 theme, home shows the title).
- [ ] **Step 4:** `flutter analyze && flutter test` in the container: PASS.
- [ ] **Step 5: CI** `ci.yml`, triggers: push, pull_request, tags `v*`. Jobs: `flutter` (ubuntu, `subosito/flutter-action@v2` stable, analyze + test); `ios` (macos-latest, only `push` to main or tags, needs `flutter`): `flutter build ios --release --no-codesign`, `mkdir Payload && cp -r build/ios/iphoneos/Runner.app Payload/ && zip -r tfn-companion-unsigned.ipa Payload`, `actions/upload-artifact@v4`; on tags `gh release create "$GITHUB_REF_NAME" tfn-companion-unsigned.ipa` (permissions: contents write).
- [ ] **Step 6:** Commit, `gh repo create RedLicorice/tfn-companion --public --source . --push`, then `gh run watch` the run on main: both jobs green, artifact `tfn-companion-unsigned.ipa` present. Fix and re-push until green.

### Task 2: Wire codec (`core/wire`)

**Files:** Create `core/go.mod` (module `github.com/RedLicorice/tfn-companion/core`), `core/wire/wire.go`, `core/wire/wire_test.go`

**Interfaces — Produces:**
- consts `TypeHello=0x00, TypeIP=0x01, TypeBye=0x02, TypeState=0x03`, `Version=1`, `MaxIP=1280`, `MaxControl=255`
- `type Frame struct{ Type uint8; Payload []byte }`; `func Append(dst []byte, f Frame) []byte`
- `type Decoder struct{…}`; `func (d *Decoder) Write(p []byte, emit func(Frame) error) error`; `var ErrTooLong` (IP > MaxIP, any other type > MaxControl). Unknown types are emitted (caller skips them).
- `type Hello struct{ Version, Flags uint8 }`, `func ParseHello([]byte) (Hello, error)`, `func (Hello) Payload() []byte`
- `type State struct{ WiFiIP bool; AppID string }`, `func ParseState([]byte) (State, error)` (invalid UTF-8 or empty payload → error), `func (State) Payload() []byte`

- [ ] **Step 1: Tests:** `TestAppendLayout` (`Append(nil, Frame{TypeIP, []byte{1,2,3}})` == `{0x01,0x03,0x00,1,2,3}`); `TestDecodeSplitEveryByte` (three frames encoded, fed one byte at a time and all at once: same 3 frames); `TestTooLong` (IP len 1281 → `ErrTooLong`; STATE len 256 → `ErrTooLong`); `TestStateRoundTrip` (`{true,"MINERVA"}`), `TestStateEmptyApp` (`{false,""}` round-trips); `FuzzDecoder`: random bytes split at random points never panic; any frames emitted re-encode to a prefix of the input.
- [ ] **Step 2:** `cd core && go test ./wire/`: FAIL (undefined).
- [ ] **Step 3:** Implement. Decoder keeps only the partial frame between calls.
- [ ] **Step 4:** `go test ./wire/ && go test -fuzz=FuzzDecoder -fuzztime=30s ./wire/`: PASS.
- [ ] **Step 5:** Commit `feat(core): BLE NET wire codec`. Add a `go` job to `ci.yml` (ubuntu, `actions/setup-go@v5` with `go-version-file: core/go.mod`, `go vet ./... && go test -race ./...` in `core/`); the `ios` job also needs it.

### Task 3: Reach policy (`core/policy`)

**Files:** Create `core/policy/policy.go`, `core/policy/policy_test.go`

**Interfaces — Produces:**
- `type Class int` with `Blocked, Internet, LAN, VPN`
- `type Reach struct{ Internet, LAN, VPN bool }`; `func DefaultReach() Reach` (all true)
- `type Policy struct{ Reach Reach; VPN []netip.Prefix }`; `func (p Policy) Classify(a netip.Addr) Class`; `func (p Policy) Allowed(a netip.Addr) bool`

Rules: Blocked = loopback, unspecified, multicast, broadcast 255.255.255.255, 10.77.0.0/30, any non-IPv4. VPN = 100.64.0.0/10 plus `p.VPN` (checked before LAN, so a WireGuard prefix inside 10/8 is VPN). LAN = 10/8, 172.16/12, 192.168/16, 169.254/16. Otherwise Internet.

- [ ] **Step 1: Table test** `TestClassify`: 127.0.0.1 Blocked; 224.0.0.251 Blocked; 255.255.255.255 Blocked; 10.77.0.1 Blocked; 100.101.102.103 VPN; 192.168.1.10 LAN; 10.8.0.5 with `VPN: 10.8.0.0/24` → VPN; 1.1.1.1 Internet. `TestAllowed`: Reach{Internet:true} allows 1.1.1.1, refuses 192.168.1.10 and 100.64.0.1; Blocked never allowed.
- [ ] **Step 2:** `go test ./policy/`: FAIL. **Step 3:** implement with `net/netip`. **Step 4:** PASS. **Step 5:** commit `feat(core): reach policy`.

### Task 4: Netstack and TCP forwarding (`core/relay`)

**Files:** Create `core/relay/stack.go`, `core/relay/tcp.go`, `core/relay/pebbletest/pebble.go` (test helper: the fake pebble), `core/relay/tcp_test.go`

**Interfaces:**
- Consumes: `policy.Policy`, `wire` (not yet: this task works on raw IP packets).
- Produces:
  - `type Config struct{ Dial func(ctx context.Context, network, addr string) (net.Conn, error); Resolve func(ctx context.Context, host string) ([]netip.Addr, error); Policy policy.Policy; DialTimeout time.Duration; OnState func(wire.State); OnClosed func(reason string); OnWake func(); QueueBytes int }` (zero values: `net.Dialer.DialContext`, `net.DefaultResolver.LookupNetIP(ctx,"ip4",host)`, `policy.DefaultReach()`, 10 s, no-ops, 64 KiB)
  - `type netStack` (unexported): `newNetStack(cfg *Config, out func(pkt []byte)) (*netStack, error)`, `inject(pkt []byte)`, `close()`
  - `pebbletest.New(t testing.TB, toPhone func(pkt []byte)) *Pebble` — a gVisor stack at 10.77.0.2/30, route via 10.77.0.1, MTU 1280; `(*Pebble).Inject(pkt []byte)`; `DialTCP(addr string) (net.Conn, error)`; `DialUDP(addr string) (net.Conn, error)`; `ListenTCP(port uint16) net.Listener`

Stack (phone side): ipv4 + tcp + udp, `channel.New(512, 1280, "")`, address 10.77.0.1/30, promiscuous + spoofing on, default route to the NIC. Outbound packets leave through `channel.Endpoint.AddNotify` (event), never a read loop on a timer. TCP: `tcp.NewForwarder`; for each request check `cfg.Policy.Allowed(dst)`; if refused or the real dial fails within `DialTimeout`, `req.Complete(true)` (RST); else create the endpoint, wrap with `gonet.NewTCPConn`, pipe both ways (`io.Copy` each way, half-close with `CloseWrite`).

- [ ] **Step 1: Tests** (wire the fake pebble's output to `inject` and the stack's `out` to `Pebble.Inject` directly): `TestTCPEcho` (a real `net.Listen("tcp","127.0.0.1:0")` echo server; `Config.Dial` maps any address to it; pebble dials 192.0.2.10:80, writes 200 KiB, reads the same back); `TestTCPRefusedGetsRST` (Dial returns error → pebble's `DialTCP` errors within 1 s); `TestTCPPolicyBlocks` (Reach{Internet:true}, pebble dials 192.168.1.10:80 → error, `Dial` never called); `TestTCPHalfClose` (server reads until EOF then replies "done": pebble `CloseWrite` then reads "done").
- [ ] **Step 2:** `go test ./relay/`: FAIL. **Step 3:** implement. **Step 4:** `go test -race ./relay/`: PASS. **Step 5:** commit `feat(core): netstack with TCP forwarding`.

### Task 5: UDP forwarding and DNS

**Files:** Create `core/relay/udp.go`, `core/relay/dns.go`, `core/relay/udp_test.go`, `core/relay/dns_test.go`

**Interfaces:** Consumes Task 4's `netStack`, `Config`. Produces nothing new outside the package.

UDP: `udp.NewForwarder`; refused destinations are dropped (my call: no ICMP in v1). Per flow: `gonet.NewUDPConn` ↔ a real socket from `cfg.Dial(ctx,"udp",dst)`; idle timeout 60 s as a read deadline re-armed per packet (one-shot, not polling); closing either side ends the flow. Flows to 10.77.0.1:53 go to the DNS handler instead: parse with `dnsmessage`; A → `cfg.Resolve`; no address → NXDOMAIN; AAAA → empty NOERROR; any other type → NOTIMP; malformed → dropped. Answer TTL 60.

- [ ] **Step 1: Tests:** `TestUDPEcho` (local UDP echo server via `Config.Dial`; pebble sends 3 datagrams, gets 3 back); `TestDNSA` (Resolve stub "pebble.example" → 192.0.2.7; pebble queries 10.77.0.1:53 with `dnsmessage` builder, gets one A 192.0.2.7); `TestDNSNXDomain`; `TestDNSAAAAEmpty`; `TestDNSMalformedIgnored` (junk datagram, then a valid query still answered).
- [ ] **Step 2:** FAIL. **Step 3:** implement. **Step 4:** `go test -race ./relay/`: PASS. **Step 5:** commit `feat(core): UDP forwarding and DNS`.

### Task 6: Dial-in and loopback proxy to the pebble

**Files:** Create `core/relay/dialin.go`, `core/relay/dialin_test.go`

**Interfaces — Produces (methods on `*netStack`, re-exported by `Relay` in Task 7):** `dialPebble(ctx context.Context, port uint16) (net.Conn, error)` (`gonet.DialContextTCP` to 10.77.0.2:port); `serveProxy(ln net.Listener, port uint16) error` (accept loop; each conn piped to `dialPebble(port)`; returns when `ln` closes).

- [ ] **Step 1: Tests:** `TestDialPebble` (pebble `ListenTCP(80)` serves "hello"; `dialPebble(ctx,80)` reads it); `TestProxy` (`ln := net.Listen("tcp","127.0.0.1:0")`; `go serveProxy(ln,80)`; `http.Get("http://"+ln.Addr()+"/api/id")` against an `http.Server` on the pebble listener returns 200 and the body).
- [ ] **Step 2:** FAIL. **Step 3:** implement. **Step 4:** PASS with `-race`. **Step 5:** commit `feat(core): dial-in and proxy to the pebble`.

### Task 7: Relay: framing, handshake, bounded outbound queue

**Files:** Create `core/relay/relay.go`, `core/relay/queue.go`, `core/relay/relay_test.go`, `core/relay/queue_test.go`; modify `core/relay/pebbletest/pebble.go` (add `NewFramed(t, r *Relay) *Pebble`: speaks frames; on `OnWake` it drains `r.Next(244)` until nil, mimicking BLE writes)

**Interfaces — Produces:**
- `func New(cfg Config) (*Relay, error)`
- `(*Relay) Start()` queues HELLO {1,0}; `Receive(p []byte) error` (bytes from BLE NET tx notifications); `Next(max int) []byte` (next ≤ max bytes of the outbound stream, may span frames, nil when empty); `Stop()` (queue BYE, close the stack and all flows); `SetReach(policy.Reach)`; `DialPebble(ctx, port uint16) (net.Conn, error)`; `ServeProxy(ln net.Listener, port uint16) error`
- Events: `cfg.OnWake()` when the queue goes from empty to non-empty; `cfg.OnState(s)` on each STATE; `cfg.OnClosed(reason)` once: `"bye"` (peer BYE), `"version"` (HELLO version ≠ 1: also queue BYE), `"protocol"` (`ErrTooLong`/bad HELLO or STATE), `"stopped"`.
- Rules: IP frames before the peer's HELLO are dropped; unknown types skipped; after close, `Receive` returns `ErrClosed`.
- `queue`: `push(f wire.Frame) bool` (IP frames refused when `bytes+len > QueueBytes`; control frames always accepted), `next(max int) []byte`.

- [ ] **Step 1: Tests:** `TestQueueDropsWholeIPFrames` (cap 4096; push 10 IP frames of 1000 B: 4 accepted, then a BYE accepted; draining `next(244)` yields bytes that decode to exactly 4 IP frames then BYE); `TestHandshake` (`Start`, first frame out is HELLO v1; `Receive` HELLO v2 → `OnClosed("version")` and BYE queued); `TestIPBeforeHelloDropped`; `TestStateEvent` (STATE {true,"MINERVA"} → `OnState` with it); `TestEndToEndTCP` (`pebbletest.NewFramed`, the Task 4 echo test through frames with `Next(244)` chunks); `TestStopLeaksNothing` (`goleak.VerifyNone` after `Stop` with an open TCP flow and an open UDP flow; last frame out is BYE).
- [ ] **Step 2:** FAIL. **Step 3:** implement. **Step 4:** `go test -race ./...`: PASS. **Step 5:** commit `feat(core): relay framing and flow control`.

### Task 8: gomobile surface and iOS framework build in CI

**Files:** Create `core/mobile/mobile.go` (package `tfncore`), `core/mobile/mobile_test.go`; modify `.github/workflows/ci.yml`

**Interfaces — Produces (gomobile types only):**
- `type Link interface{ Wake(); State(wifiIP bool, appID string); Closed(reason string) }`
- `func NewRelay(link Link) (*Relay, error)`; methods `Start()`, `Receive(b []byte) error`, `Next(max int) []byte`, `Stop()`, `SetReach(internet, lan, vpn bool)`, `SetVPNPrefixes(csv string) error` (comma-separated CIDRs; invalid → error, previous kept), `ProxyPort() (int, error)` (lazily listens on 127.0.0.1:0 and serves the proxy to pebble port 80; same port on later calls)

- [ ] **Step 1: Tests:** `TestSetVPNPrefixesRejectsGarbage` ("10.8.0.0/24,x" → error); `TestProxyPortStable` (two calls, same port, listener on 127.0.0.1).
- [ ] **Step 2:** FAIL. **Step 3:** implement as a thin adapter over `relay`. **Step 4:** PASS.
- [ ] **Step 5:** `ios` job: `go install golang.org/x/mobile/cmd/gomobile@latest && gomobile init && gomobile bind -target=ios -o build/TfnCore.xcframework ./mobile` (in `core/`), upload `TfnCore.xcframework` zipped as an artifact. Commit `feat(core): gomobile surface`, push, `gh run watch`: all jobs green, both artifacts present.

### Task 9: Wire spec and firmware requests

**Files:** Create `docs/wire.md` (the wire format of design §4.1 as the codec implements it, plus the speed policy, STATE triggers, MTU and addresses; the single source both sides follow)

- [ ] **Step 1:** Write `docs/wire.md`; check every constant against `core/wire/wire.go`. Commit `docs: BLE NET wire spec`, push.
- [ ] **Step 2:** Send one message to the TFN OS session (id in `AGENTS.local.md`) with `tools.openchamber({action:"session.send", …})`: the three requests of design §4.1 and §4.3 (BLE NET service + netif + speed policy + STATE behind a config option; per-bundle-id notification filter + free DND window + `/api` route; WPA2 per-session hotspot route), linking `docs/wire.md` and the design, asking that session to get the user's OK before changing firmware and to reply here with the GATT UUIDs it picks. The Minerva request is not filed (the user: "taken care of by UMI session, later").
- [ ] **Step 3:** Record in `AGENTS.local.md` that the requests were sent (date). No commit (gitignored).
