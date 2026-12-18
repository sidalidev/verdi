# Verdi

Everything your Mac plays, retuned from A = 440 Hz to A = 432 Hz, live. Music in VLC, Spotify, a video in your browser: it all comes out a little lower, at the same speed.

![Verdi in the menu bar](docs/panel.png)

## What it does

- **One switch** in the menu bar turns 432 Hz on or off for every app at once.
- **Same tempo.** Only the pitch drops, by 31.77 cents (432/440). A song lasts exactly as long.
- **Follows your output.** Headphones, AirPods, speakers or a display: Verdi moves to the new output by itself.
- **Live meter.** Bars move with the sound leaving your Mac, and Verdi shows the loudest pitch before and after, so you can see 440 become 432.
- **Open at login**, if you want it always on.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/sidalidev/verdi/main/get.sh | sh
```

The installer checks the release signature before installing into /Applications (or ~/Applications). Verdi then keeps itself up to date: see [SECURITY.md](SECURITY.md).

The first time, macOS asks to let Verdi record the sound your Mac plays: Verdi needs it to hear the sound it retunes. It is the system sound, never the microphone.

Verdi needs macOS 14.4 or later, on Apple silicon or Intel.

## How it works

Verdi uses a Core Audio process tap (macOS 14.4): it captures the sound of every app except itself and mutes the original while it listens. A private aggregate device joins that tap to your current output. In the output's I/O callback, the sound goes through Apple's time-pitch unit set to -31.77 cents, then out. No driver, no kernel extension, nothing to install besides the app. Quit Verdi or switch it off and the original sound comes back at once.

## Build from source

```sh
scripts/build.sh          # build/Verdi.app, universal, signed ad hoc
open build/Verdi.app
swift test                # update signature and checks
```

A self-test retunes for a few seconds and keeps the result, handy to check the pitch:

```sh
Verdi.app/Contents/MacOS/Verdi --record out.caf --seconds 5
```

## Privacy

The sound never leaves your Mac and is never recorded. No account, no analytics. The only network request is the daily update check on GitHub. See [PRIVACY.md](PRIVACY.md).

## License

MIT. See [LICENSE](LICENSE).
