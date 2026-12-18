#!/bin/bash
# Builds, zips and signs a release, then publishes it on GitHub.
#
#   scripts/release.sh 0.2.0               build, sign, tag v0.2.0 and create the GitHub release
#   scripts/release.sh 0.2.0 --no-publish  build and sign into dist/ only (no tag, no upload)
#
# The signing key (Ed25519, PEM) is read from $VERDI_UPDATE_KEY, by default ~/.verdi/update-key.pem.
# It never enters the repository. The matching public key is embedded in the app (SECURITY.md).
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-}"
PUBLISH=1
[ "${2:-}" = "--no-publish" ] && PUBLISH=0
if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Usage: scripts/release.sh <version> [--no-publish]   (for example 0.2.0)" >&2
  exit 2
fi

KEY="${VERDI_UPDATE_KEY:-$HOME/.verdi/update-key.pem}"
[ -f "$KEY" ] || { echo "Signing key not found at $KEY" >&2; exit 1; }
command -v node >/dev/null || { echo "node is needed to sign the release" >&2; exit 1; }

[ "$(tr -d '[:space:]' < VERSION)" = "$VERSION" ] || { echo "VERSION file says $(cat VERSION), not $VERSION. Update it first." >&2; exit 1; }
grep -q "^## $VERSION\$" CHANGELOG.md || { echo "CHANGELOG.md has no '## $VERSION' section." >&2; exit 1; }
if [ "$PUBLISH" = 1 ]; then
  [ -z "$(git status --porcelain)" ] || { echo "Commit your changes first." >&2; exit 1; }
  ! git rev-parse "v$VERSION" >/dev/null 2>&1 || { echo "Tag v$VERSION already exists." >&2; exit 1; }
fi

swift test
VERSION="$VERSION" scripts/build.sh

DIST="dist/$VERSION"
rm -rf "$DIST"; mkdir -p "$DIST"
ZIP="$DIST/Verdi-$VERSION.zip"
ditto -c -k --keepParent build/Verdi.app "$ZIP"

KEY="$KEY" ZIP="$ZIP" node -e '
const crypto = require("crypto"), fs = require("fs");
const key = crypto.createPrivateKey(fs.readFileSync(process.env.KEY));
const bytes = fs.readFileSync(process.env.ZIP);
const sig = crypto.sign(null, bytes, key);
const pub = crypto.createPublicKey(key).export({ type: "spki", format: "der" }).subarray(-32).toString("base64");
if (pub !== "yAdBoow9HM9RoAl29Gh+xJqzG1DJ6zbom+u7gBSOzj4=") { console.error("This key does not match the public key in the app."); process.exit(1); }
if (!crypto.verify(null, bytes, crypto.createPublicKey(key), sig)) { console.error("Signature check failed."); process.exit(1); }
fs.writeFileSync(process.env.ZIP + ".sig", sig.toString("base64") + "\n");
'

# Same check the app runs before installing.
build/Verdi.app/Contents/MacOS/Verdi --check-update "$ZIP" "$ZIP.sig" "$VERSION"

(cd "$DIST" && shasum -a 256 "Verdi-$VERSION.zip" "Verdi-$VERSION.zip.sig" > SHA256SUMS)
echo "Release files in $DIST:"; ls -l "$DIST"

if [ "$PUBLISH" = 0 ]; then
  echo "Not published (--no-publish)."
  exit 0
fi

NOTES="$(awk -v v="## $VERSION" '$0==v{on=1;next} /^## /{if(on)exit} on' CHANGELOG.md)"
git tag -a "v$VERSION" -m "Verdi $VERSION"
git push origin main "v$VERSION"
gh release create "v$VERSION" "$ZIP" "$ZIP.sig" "$DIST/SHA256SUMS" --title "Verdi $VERSION" --notes "$NOTES"
echo "Published Verdi $VERSION."
