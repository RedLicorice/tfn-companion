# Several devices, and everything the board's web pages do

Asked by the user on 2026-12-23: the app must offer what the board's web pages offer, and connect to several devices
that run TFN OS. This replaces "one pebble per app install" and the native Apps screen of the design (§4.3, §5).

## Decisions (mine)

- **A device is a board id** (`GET /api/pool` → `id`, public, no web password). It can have an address (home Wi-Fi or
  VPN, any `host[:port]`) and a Bluetooth link; both lead to the same device. The app checks the id before it sends
  the web password, so an address that now belongs to another machine never gets it.
- **Route:** the address when it answers within 2 s with the right id (faster), else Bluetooth.
- **Web sections come from the board.** Each firmware's page has a `<nav>` with exactly the sections it has. The app
  lists them and opens them in a web view, so new firmware sections need no app release and nothing is written twice.
  The app adds what a web view lacks: downloads (share sheet), confirm dialogs, the login cookie, the microphone.
- **Native:** the device list, the overview and controls (`/api/boards`, `/api/ctl`), iPhone notification filters and
  do-not-disturb (`/api/notify/*`: no web page has them), the relay settings.
- **Bluetooth:** one relay per connected board, each with its own netstack, so equal link addresses do not clash.
  Reach and Stay live stay global.
- **No polling:** screens load on open, on pull, after a change and on the board's STATE events.

## Tasks

1. `tfn_link`: `LinkStatus{bt, live, pebbles[]}`, `proxyPort(id)`, `forget(id)`; `Central` holds one `PebbleLink` per
   peripheral. Migrate `link.pebble`. Swift tests on CI.
2. `lib/api/`: `PebbleApi` (identity, boards, ctl, sections, notify, login, download), tested against recorded answers.
3. `lib/devices/`: the saved list, merging Bluetooth links and addresses, the route choice, the password (Keychain).
4. Screens: devices, add by address, device, notifications, web section, relay settings.
5. CI green, release, install.
