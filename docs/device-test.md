# Device test checklist (iPhone + pebble)

What CI cannot test: real Bluetooth, background life, the iPhone link staying intact. Needs a pebble firmware with
`CONFIG_TFN_BLE_NET` on and the pebble paired as the iPhone link (pebble SETUP > IPHONE, iOS Settings > Bluetooth).

1. **Install.** Download `tfn-companion-unsigned.ipa` from the release, sideload it (AltStore, SideStore or
   Sideloadly, free Apple ID). Open it, allow Bluetooth and local network access.
2. **Link.** The Pebble screen shows "Relaying" within a few seconds; the open app's id matches the pebble.
3. **iPhone link intact.** A message notification still reaches the pebble; now playing and remote still work.
4. **Internet.** Turn the pebble's Wi-Fi off. A network app on the pebble (weather, store) gets its data; the
   traffic counters grow.
5. **Reach.** Turn Internet off: the same app fails at once (no hang). Turn it back on. Same for LAN with a LAN
   address, and VPN with a Tailscale address (the iPhone's VPN on).
6. **Locked.** Lock the iPhone for 10 minutes, then use a network app on the pebble: it works.
7. **Restoration.** Open many heavy apps until iOS evicts the companion (it vanishes from memory, not swiped
   away: a swipe-kill disables restoration by iOS design), then restart the pebble: the relay comes back without
   opening the app.
8. **Relay off.** Turn Relay off: the screen shows no pebble use, the iPhone link (step 3) still works. On again:
   "Relaying".
9. **Stay live.** Turn Stay live on in the foreground: "Live" shows. Open MINERVA on the pebble with Stay live off:
   "Live" shows while MINERVA is open (iOS may refuse it if the app is in the background: then it starts the next
   time the app comes forward).

Report each step as pass/fail with what the screen showed.
