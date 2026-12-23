# Pebble web API used by the companion

Firmware routes added for the companion (notification filter and hotspot merged in TFN OS main; BLE NET in progress). Repo
convention: `GET`, `?set=1` for changes, JSON answers, behind the web password gate. Errors:
`{"ok":false,"msg":"..."}`. Older routes: read `tfn-os/main/web_*.c`.

## Notification filter

- `GET /api/notify/apps` →
  `{"ok":true,"apps":[{"id":"com.apple.MobileSMS","name":"Messages","n":12,"last":1797890000,"f":"on"}],"dnd":{"on":true,"from":1320,"to":420}}`
  - `f`: `on` | `list` (list only, no alert) | `off`. `last`: unix seconds, 0 = never.
  - `from`/`to`: minutes after midnight; the window may cross midnight.
- `GET /api/notify/apps?set=1&id=<bundle id>&f=on|list|off` → `{"ok":true}`
- `GET /api/notify/apps?set=1&id=<bundle id>&f=remove` → `{"ok":true}` (asked for on 2026-12-23, not in the firmware
  yet: it answers `{"ok":false,...}` until then). The app leaves the list and its filter is forgotten; its next
  notification puts it back as `on`.
- `GET /api/notify/dnd[?set=1&on=0|1&from=<min>&to=<min>]` → `{"ok":true,"dnd":{...}}`

## Hotspot (WPA2, per-session passphrase)

- `GET /api/hotspot` → `{"ok":true,"on":false}` or
  `{"ok":true,"on":true,"ssid":"TFN-XXXX","pass":"...","ip":"192.168.4.1"}`
- `GET /api/hotspot?set=1&on=1` starts it with a fresh 16-character passphrase (same answer shape).
- `GET /api/hotspot?set=1&on=0` stops it → `{"ok":true,"on":false}`
- A second `?set=1&on=1` while on returns the same passphrase. Answers carry `Cache-Control: no-store`.
- A hotspot started by this route stops by itself 10 minutes after its last client leaves.
- These routes send no `Access-Control-Allow-Origin` header (fine for the app's native HTTP client).
