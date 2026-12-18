# Security

## How updates are verified

Every release zip is signed with an Ed25519 key held offline by the maintainer. The public key is built into Verdi and into `get.sh`:

```
yAdBoow9HM9RoAl29Gh+xJqzG1DJ6zbom+u7gBSOzj4=
```

(32 raw bytes, base64.)

When Verdi finds a newer release on GitHub, it:

1. Downloads `Verdi-<version>.zip` and `Verdi-<version>.zip.sig` over HTTPS, only from `github.com`, `objects.githubusercontent.com` or `release-assets.githubusercontent.com`. Any redirect elsewhere is refused.
2. Checks the base64 Ed25519 signature of the zip bytes against the built-in key (CryptoKit). A wrong signature stops everything; nothing is unpacked.
3. Unpacks with `/usr/bin/ditto` into a new empty folder, and requires a single `Verdi.app` inside.
4. Checks that the app's bundle identifier is `dev.sidali.verdi`, that its version is the one announced, and that no symbolic link points outside the app.
5. Swaps it in place of the running copy and offers a restart. Verdi never restarts on its own.

You can check a release by hand:

```sh
Verdi.app/Contents/MacOS/Verdi --check-update Verdi-0.1.0.zip Verdi-0.1.0.zip.sig 0.1.0
```

Verdi is signed ad hoc, not with an Apple Developer ID. When installed with `get.sh` or updated by itself, no quarantine attribute is set, so Gatekeeper doesn't ask. If you download the zip with a browser, right-click Verdi.app and choose Open the first time.

## Reporting a vulnerability

Please open a private security advisory on GitHub: https://github.com/sidalidev/verdi/security/advisories/new
