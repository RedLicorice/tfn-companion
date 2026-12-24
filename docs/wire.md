# BLE NET wire protocol (version 1)

The single source both ends follow: the TFN OS firmware (pebble, peripheral) and this repo's relay core
(`core/wire`, phone, central). Design background: `docs/superpowers/specs/2026-12-21-tfn-companion-design.md` §4.1.

## GATT

- One system service "BLE NET", present whenever the firmware option is on, independent of the open app.
- Usable only by the bonded iPhone over an encrypted link (characteristic permissions require encryption).
- `rx`: write without response, phone to pebble. `tx`: notify, pebble to phone.
- UUIDs (picked by the firmware):
  - service `e8b80001-4f68-4ef0-85dd-4ab07ad0037c`
  - `rx` `e8b80002-4f68-4ef0-85dd-4ab07ad0037c`
  - `tx` `e8b80003-4f68-4ef0-85dd-4ab07ad0037c`

## Stream and frames

Each direction is one byte stream: rx writes concatenated, tx notifications concatenated (ATT keeps order).
A write or notification may end anywhere, even inside a frame header. The stream is a sequence of frames:

```
[type u8][len u16 little-endian][payload: len bytes]
```

| type | name  | direction  | payload                                                        | max len |
|------|-------|------------|----------------------------------------------------------------|---------|
| 0x00 | HELLO | both       | `version u8` (= 1), `flags u8` (0, reserved)                   | 255     |
| 0x01 | IP    | both       | one IPv4 packet                                                | 1280    |
| 0x02 | BYE   | both       | empty                                                          | 255     |
| 0x03 | STATE | pebble → phone | `wifi_ip u8` (0/1), then the open app's id, UTF-8, may be empty | 255     |
| 0x04 | ACTIVE | phone → pebble | `on u8`: 1 = the app is on the phone's screen, 0 = it is not | 255     |

Rules:
- HELLO is the first frame each way after the phone subscribes to `tx`. IP frames received before the peer's
  HELLO are dropped. A HELLO with another version: answer BYE and stop.
- The pebble starts its stream inside the subscription: its HELLO can arrive before iOS confirms the subscription to
  the app. The phone keeps what arrives from the moment it asks to subscribe.
- A frame longer than its maximum, or a HELLO/STATE that does not parse, is a protocol error: send BYE and stop.
- Unknown types are skipped (forward compatibility); their payload is at most 255 bytes like every control frame.
- BYE: the sender stops the relay. The receiver stops without answering.

## Link

- Point-to-point IPv4: pebble `10.77.0.2/30`, phone `10.77.0.1` (gateway and DNS). MTU 1280.
- The pebble's default route goes over BLE NET only while Wi-Fi STA has no IP; with Wi-Fi up the link stays up
  for phone-to-pebble traffic (management) only.
- The pebble's web server answers on `10.77.0.2:80`, behind the same web password gate as on Wi-Fi.
- DNS: the phone answers queries to `10.77.0.1:53` with its own resolver (A records; AAAA gets an empty answer).

## STATE

The pebble sends STATE right after its HELLO and again on each change of: Wi-Fi STA has an IP or not, the open
app's id. The phone uses it to start the MINERVA bridge and to know whether the Wi-Fi path exists.

## Flow control

- Phone: writes rx only while CoreBluetooth reports it can (`canSendWriteWithoutResponse` /
  `peripheralIsReady(toSendWriteWithoutResponse:)`). Its outbound queue is bounded (64 KiB) and drops whole IP
  frames when full, never HELLO/BYE, never part of a frame.
- Pebble: queues tx notifications on back-pressure and, when its queue is full, drops whole IP frames (TCP
  recovers), never part of a frame.

## Speed policy (pebble side)

- The first IP frame in either direction asks for the fast connection interval (the shortest the iPhone grants,
  15 ms on iOS) and the 2M PHY.
- A one-shot idle timer, re-armed by each IP frame, asks for the idle interval again after 5 s without IP frames.
- ACTIVE 1 asks for the fast interval and keeps it, with no idle timer, until ACTIVE 0, BYE, or the end of the
  subscription or of the link. The phone sends it after its HELLO when the app is on the screen, and on each change. A
  firmware that does not know the type skips it.
- `ios_link.c` keeps owning the idle interval; no traffic = the link costs what it costs today.
