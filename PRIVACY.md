# Privacy

Verdi retunes the sound your Mac plays, on your Mac. The sound never leaves it and is never saved.

- It listens to the sound apps play (macOS calls this "system audio recording"), never to the microphone.
- The sound goes straight from the apps, through the pitch change, to your output. Nothing is written to disk.
- No account, no sign-in.
- No analytics, no crash reporting, no tracking of any kind.
- No third-party code: Verdi is built only on Apple's frameworks.

## The one network request

At launch (after 10 seconds) and then once a day, Verdi asks GitHub for its latest release:

`GET https://api.github.com/repos/sidalidev/verdi/releases/latest`

When a newer version exists, it downloads that release's zip and signature from GitHub. The requests carry no identifier: no cookie, no device ID, only a `User-Agent: Verdi/<version>` header. GitHub sees your IP address, as with any visit to github.com.

Verdi doesn't know what you listen to and couldn't tell anyone.
