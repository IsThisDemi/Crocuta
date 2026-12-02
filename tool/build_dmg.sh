#!/usr/bin/env bash
#
# Prepares a Crocuta DMG for another Apple Silicon Mac: open it, drag the
# app into Applications, done.
#
# arm64 only: Flutter's build is universal, and the Intel part is removed
# in the copy for the DMG (ditto --arch arm64). Removing an architecture
# invalidates the signature, so everything is re-signed ad-hoc: first the
# libraries, then the app with its entitlements (sandbox and network) --
# without them, the app could not open the streaming proxy.
#
# Ad-hoc signing = no paid developer account: on first launch macOS blocks
# it once, and the "Read Me" in the DMG explains how to unblock it.
#
# Usage: ./tool/build_dmg.sh            (rebuilds and prepares the DMG)
#        ./tool/build_dmg.sh --no-build (uses the already built app)
set -euo pipefail
cd "$(dirname "$0")/.."

[ "${1:-}" = "--no-build" ] || ./tool/build_macos.sh

SRC="build/macos/Build/Products/Release/Crocuta.app"
[ -d "$SRC" ] || { echo "missing $SRC: build first" >&2; exit 1; }
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$SRC/Contents/Info.plist")
OUT="build/dmg"
DMG="$OUT/Crocuta-$VERSION-apple-silicon.dmg"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/Crocuta.app"

echo "==> copying arm64 only"
ditto --arch arm64 "$SRC" "$APP"

echo "==> re-signing ad-hoc"
# From the inside out: an outer signature is only valid if the inner
# ones are already valid.
find "$APP/Contents/Frameworks" -maxdepth 1 \( -name "*.framework" -o -name "*.dylib" \) -print0 |
  while IFS= read -r -d '' f; do codesign --force --sign - --timestamp=none "$f"; done
codesign --force --sign - --timestamp=none \
  --entitlements macos/Runner/Release.entitlements "$APP"
codesign --verify --deep --strict "$APP"

ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/Read Me.txt" <<'TXT'
CROCUTA — installing

1. Drag Crocuta onto the Applications folder next to it.
2. Open Crocuta from Applications.

The first time, macOS says it can't verify the developer (the app doesn't
come from the App Store and isn't notarized by Apple). You unblock it once,
in one of these two ways:

  A) System Settings > Privacy & Security: at the bottom it says
     "Crocuta was blocked": click "Open Anyway" and confirm.

  B) If it says instead that the app "is damaged", open Terminal and type:
        xattr -dr com.apple.quarantine /Applications/Crocuta.app
     then open Crocuta again.

It needs an Apple Silicon Mac (M1 or later) with macOS 14 or newer.
The real Liquid Glass look appears from macOS 26 onwards.
TXT

mkdir -p "$OUT"
rm -f "$DMG"
hdiutil create -volname "Crocuta" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
echo "✓ DMG ready: $DMG ($(du -h "$DMG" | cut -f1))"
