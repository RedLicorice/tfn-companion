# G-OS Companion

iPhone companion app for devices that run thinG OS (G-OS, a fork of [TFN OS](https://github.com/TFNOS/tfn-os)): reach and manage several of them over Bluetooth, Wi-Fi or a VPN
(controls, notification filters, files, songs, walkie, apps, companions, gamepad, firmware updates), and give them a
network through the iPhone.
Design: `docs/superpowers/specs/2026-12-21-tfn-companion-design.md`.

Install: download `thinG-companion-unsigned.ipa` from the latest CI run or release and sideload it with
AltStore, SideStore or Sideloadly using a free Apple ID (re-sign every 7 days).

MP3 files are encoded by [shine-mp3](https://github.com/braheezy/shine-mp3) (LGPL-2.0), linked into the relay core;
the sources and the CI build here are all it takes to link another version.
