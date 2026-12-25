# Device test checklist (iPhone + pebble)

What CI cannot test: real Bluetooth, background life, the iPhone link staying intact. Needs a pebble firmware with
`CONFIG_TFN_BLE_NET` on and the pebble paired as the iPhone link (pebble SETUP > IPHONE, iOS Settings > Bluetooth).

1. **Install.** Download `thinG-companion-unsigned.ipa` from the release, sideload it (AltStore, SideStore or
   Sideloadly, free Apple ID). Open it, allow Bluetooth and local network access.
2. **Link.** The device list shows the pebble as "Bluetooth connected" within a few seconds, with its open app.
3. **iPhone link intact.** A message notification still reaches the pebble; now playing and remote still work.
4. **Internet.** Turn the pebble's Wi-Fi off. A network app on the pebble (weather, store) gets its data; the
   counters in the Bluetooth relay screen (top right) grow.
5. **Reach.** Turn Internet off: the same app fails at once (no hang). Turn it back on. Same for LAN with a LAN
   address, and VPN with a Tailscale address (the iPhone's VPN on).
6. **Locked.** Lock the iPhone for 10 minutes, then use a network app on the pebble: it works.
7. **Restoration.** Open many heavy apps until iOS evicts the companion (it vanishes from memory, not swiped
   away: a swipe-kill disables restoration by iOS design), then restart the pebble: the relay comes back without
   opening the app.
8. **Relay off.** Turn Relay off: the list says "Bluetooth relay is off", the iPhone link (step 3) still works. On
   again: "Bluetooth connected".
9. **Stay live.** Turn Stay live on in the foreground: "Live" shows. Open MINERVA on the pebble with Stay live off:
   "Live" shows while MINERVA is open (iOS may refuse it if the app is in the background: then it starts the next
   time the app comes forward).
10. **Device page.** Open the pebble: battery, brightness, volume, Find it. Change a level: the pebble follows.
11. **Functions.** Files: open a folder, tap a file (the share sheet opens), upload one. Songs: play one, save it as MP3.
    Apps: open one. Walkie: Listen, then hold to talk: iOS asks for the microphone once, and the pebble speaks.
12. **Bluetooth only.** Turn the pebble's Wi-Fi off and open it again: "Connected over Bluetooth", the same functions
    work, slower.
13. **By address.** Add device with the pebble's Tailscale or Wi-Fi address: it stays one entry in the list.
14. **Two devices.** Pair a second G-OS device: both show "Bluetooth connected" and each opens its own page.
15. **Notifications.** Set an app to Off: its next notification does not reach the pebble.
    Swipe another app left: it leaves the list, and is back after its next notification.
16. **Firmware update.** With the pebble's Wi-Fi off, open Firmware update: Check now finds the public server's build.
    Install it: the percentage grows, the pebble restarts, and the page shows the new firmware by itself.

Report each step as pass/fail with what the screen showed.
