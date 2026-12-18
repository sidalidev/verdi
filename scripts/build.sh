#!/bin/bash
# Builds Verdi.app (universal, release) into build/Verdi.app and signs it ad hoc.
# Usage: scripts/build.sh            (version from the VERSION file)
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-$(tr -d '[:space:]' < VERSION)}"
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
OUT="build"
APP="$OUT/Verdi.app"

echo "Building Verdi $VERSION ($BUILD_NUMBER)"
if swift build -c release --arch arm64 --arch x86_64 >/dev/null 2>&1; then
  BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Verdi"
else
  echo "Universal build unavailable, building for this Mac only"
  swift build -c release
  BIN="$(swift build -c release --show-bin-path)/Verdi"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Verdi"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" packaging/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Icon: SVG to every size iconutil wants.
RSVG="$(command -v rsvg-convert || echo /opt/homebrew/bin/rsvg-convert)"
ICONSET="$OUT/Verdi.iconset"
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  "$RSVG" -w "$size" -h "$size" packaging/icon.svg -o "$ICONSET/icon_${size}x${size}.png"
  "$RSVG" -w $((size * 2)) -h $((size * 2)) packaging/icon.svg -o "$ICONSET/icon_${size}x${size}@2x.png"
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Verdi.icns"
rm -rf "$ICONSET"

codesign --force --deep -s - "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/Verdi"))"
