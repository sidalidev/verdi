#!/bin/sh
# Installs the latest Verdi on this Mac (macOS 14.4 or later):
#   curl -fsSL https://raw.githubusercontent.com/sidalidev/verdi/main/get.sh | sh
# It downloads the release zip and its signature from GitHub, checks the Ed25519 signature
# against the key below (the same one the app uses for updates), then installs and opens Verdi.
set -eu

PUBLIC_KEY="yAdBoow9HM9RoAl29Gh+xJqzG1DJ6zbom+u7gBSOzj4="
API="https://api.github.com/repos/sidalidev/verdi/releases/latest"

[ "$(uname -s)" = "Darwin" ] || { echo "Verdi runs on macOS only."; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "Looking for the latest Verdi..."
JSON="$(curl -fsSL "$API")"
ZIP_URL="$(printf '%s' "$JSON" | grep -o '"browser_download_url": *"[^"]*Verdi-[0-9.]*\.zip"' | head -n 1 | sed 's/.*"\(https[^"]*\)"/\1/')"
[ -n "$ZIP_URL" ] || { echo "No release found. Try again later."; exit 1; }
case "$ZIP_URL" in https://github.com/sidalidev/verdi/releases/download/*) ;; *) echo "Unexpected download address: $ZIP_URL"; exit 1;; esac
VERSION="$(basename "$ZIP_URL" .zip | sed 's/^Verdi-//')"

echo "Downloading Verdi $VERSION..."
curl -fsSL --proto '=https' "$ZIP_URL" -o "$TMP/Verdi.zip"
curl -fsSL --proto '=https' "$ZIP_URL.sig" -o "$TMP/Verdi.zip.sig"

echo "Checking the signature..."
if command -v node >/dev/null 2>&1; then
  ZIP="$TMP/Verdi.zip" SIG="$TMP/Verdi.zip.sig" PUB="$PUBLIC_KEY" node -e '
    const c = require("crypto"), f = require("fs");
    const der = Buffer.concat([Buffer.from("302a300506032b6570032100", "hex"), Buffer.from(process.env.PUB, "base64")]);
    const key = c.createPublicKey({ key: der, format: "der", type: "spki" });
    const ok = c.verify(null, f.readFileSync(process.env.ZIP), key, Buffer.from(f.readFileSync(process.env.SIG, "utf8").trim(), "base64"));
    process.exit(ok ? 0 : 1);
  ' || { echo "The signature doesn't match. Nothing was installed."; exit 1; }
else
  cat > "$TMP/verify.swift" <<'SWIFT'
import CryptoKit
import Foundation
let a = CommandLine.arguments
let zip = try! Data(contentsOf: URL(fileURLWithPath: a[1]))
let sig = Data(base64Encoded: try! String(contentsOfFile: a[2], encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)) ?? Data()
let key = try! Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: a[3])!)
exit(key.isValidSignature(sig, for: zip) ? 0 : 1)
SWIFT
  command -v swift >/dev/null 2>&1 || { echo "Checking the signature needs node or the Xcode command line tools (xcode-select --install)."; exit 1; }
  swift "$TMP/verify.swift" "$TMP/Verdi.zip" "$TMP/Verdi.zip.sig" "$PUBLIC_KEY" \
    || { echo "The signature doesn't match. Nothing was installed."; exit 1; }
fi

mkdir -p "$TMP/app"
ditto -x -k "$TMP/Verdi.zip" "$TMP/app"
[ -d "$TMP/app/Verdi.app" ] || { echo "The download doesn't contain Verdi.app. Nothing was installed."; exit 1; }

DEST="/Applications"
[ -w "$DEST" ] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }
osascript -e 'quit app id "dev.sidali.verdi"' >/dev/null 2>&1 || true
rm -rf "$DEST/Verdi.app"
ditto "$TMP/app/Verdi.app" "$DEST/Verdi.app"

echo "Verdi $VERSION is installed in $DEST. Opening it."
open "$DEST/Verdi.app"
