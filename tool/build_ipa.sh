#!/usr/bin/env bash
#
# Builds an UNSIGNED .ipa, ready for AltStore.
#
# AltStore re-signs the app with YOUR free Apple ID at install
# time, so no paid developer team is needed here — and none
# should be used.
#
# Usage: ./tool/build_ipa.sh [--with-env]
#
set -euo pipefail

cd "$(dirname "$0")/.."

FLUTTER="${FLUTTER:-$HOME/development/flutter/bin/flutter}"
command -v "$FLUTTER" >/dev/null 2>&1 || FLUTTER="flutter"

WITH_ENV=0
for arg in "$@"; do
  case "$arg" in
    --with-env) WITH_ENV=1 ;;
    *) echo "unknown option: $arg" >&2; exit 1 ;;
  esac
done

APP="build/ios/iphoneos/Runner.app"
OUT_DIR="build/ipa"
IPA_NAME="Crocuta.ipa"

echo "==> flutter pub get"
"$FLUTTER" pub get

echo "==> Build iOS release (unsigned)"
# The sync address and secret are written in the app's Settings,
# on each device: the stock build carries none, and can be
# given to friends. With --with-env the .env goes into the build as the initial
# value, adopted and saved on first launch — only for your own devices.
ENV_FLAG=()
if [ "$WITH_ENV" = 1 ]; then
  [ -f .env ] || { echo "--with-env but .env is missing" >&2; exit 1; }
  ENV_FLAG=(--dart-define-from-file=.env)
  echo "==> using .env: build ONLY for your own devices, not to be shared"
fi

# AutoMix's voice/backing model, if missing.
./tool/fetch_models.sh

"$FLUTTER" build ios --release --no-codesign "${ENV_FLAG[@]}"

if [ ! -d "$APP" ]; then
  echo "ERROR: $APP not found. Did the build fail?" >&2
  exit 1
fi

echo "==> Packaging into Payload/"
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR/Payload"
cp -R "$APP" "$OUT_DIR/Payload/Runner.app"

# Leftover signatures from a possible previous Xcode build: AltStore signs
# from scratch and an old signature can confuse the re-signer.
rm -rf "$OUT_DIR/Payload/Runner.app/_CodeSignature"
rm -f  "$OUT_DIR/Payload/Runner.app/embedded.mobileprovision"

# Ad-hoc signature of frameworks and app shell.
#
# It looks superfluous, since AltStore re-signs everything with your Apple ID. It
# isn't: ldid, which AltSign uses to re-sign, refuses to read the Flutter
# frameworks that are completely UNSIGNED and aborts with
#
#   ldid.cpp: _assert(): end >= size - 0x10        (AltSign.Error 0)
#
# Here 22 frameworks out of 25 arrive unsigned, because the build uses
# --no-codesign. An ad-hoc signature ("-") gives ldid a valid structure to
# read, which it then overwrites with the real one.
echo "==> Ad-hoc signing frameworks and app (needed by ldid)"
for fw in "$OUT_DIR/Payload/Runner.app/Frameworks/"*; do
  [ -e "$fw" ] || continue
  codesign --force --sign - "$fw" >/dev/null 2>&1 || echo "   ! signing failed: $(basename "$fw")"
done
# The widget and the app with their entitlements: AltStore reads from here which
# capabilities to register with your Apple ID, and without the App Group the widget would
# never see the current track. The widget first, which sits inside the app:
# an outer signature is only valid if the inner ones are already valid.
APP_PLIST="$OUT_DIR/Payload/Runner.app/Info.plist"
for ext in "$OUT_DIR/Payload/Runner.app/PlugIns/"*.appex; do
  [ -e "$ext" ] || continue
  rm -rf "$ext/_CodeSignature" "$ext/embedded.mobileprovision"
  # The app's version in the widget too. Flutter defines it only for
  # the app: in the widget it stayed empty, and iOS refused the install
  # ("bundleVersion must be set ... for an app extension"). They must also
  # match, or iOS rejects the extension.
  for key in CFBundleShortVersionString CFBundleVersion; do
    value=$(/usr/libexec/PlistBuddy -c "Print :$key" "$APP_PLIST")
    /usr/libexec/PlistBuddy -c "Delete :$key" "$ext/Info.plist" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :$key string $value" "$ext/Info.plist"
  done
  codesign --force --sign - --entitlements ios/CrocutaWidget/CrocutaWidget.entitlements \
    "$ext" >/dev/null 2>&1 || echo "   ! signing failed: $(basename "$ext")"
done
codesign --force --sign - --entitlements ios/Runner/Runner.entitlements \
  "$OUT_DIR/Payload/Runner.app" >/dev/null 2>&1 ||
  echo "   ! ad-hoc signing of the app failed"

echo "==> Creating the IPA"
# The zip must be made FROM INSIDE $OUT_DIR: the archive's root must be
# "Payload/", not "build/ipa/Payload/", otherwise AltStore rejects it
# silently. It's the most common packaging mistake.
( cd "$OUT_DIR" && zip -qry "$IPA_NAME" Payload )
rm -rf "$OUT_DIR/Payload"

SIZE=$(du -h "$OUT_DIR/$IPA_NAME" | cut -f1)

echo
echo "✅ IPA ready: $(pwd)/$OUT_DIR/$IPA_NAME  ($SIZE)"
echo
echo "   To install it:"
echo "   • drag it onto the AltServer icon in the menu bar, or"
echo "   • open AltStore on the iPhone (same Wi-Fi as the Mac) and tap + at the top left."
echo
