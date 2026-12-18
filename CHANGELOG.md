# Changelog

## 0.1.0

### New
- Everything the Mac plays, retuned from 440 Hz to 432 Hz, live, at the same tempo.
- One switch in the menu bar, and Open at login.
- Follows the output when headphones, AirPods or a display are connected.
- Live meter: bars of the sound going out, and the loudest pitch before and after.
- Automatic updates from GitHub, signed with Ed25519 and checked before install.

### Known issues
- Verdi is signed ad hoc: a copy downloaded with a browser needs right-click > Open the first time.
- macOS asks again for the system audio permission after some updates.
- A few milliseconds of delay are added, like any live pitch change: fine for music and video, noticeable if you play an instrument through the Mac.
