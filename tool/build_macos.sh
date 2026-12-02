#!/usr/bin/env bash
#
# Builds the macOS app in release, ad-hoc signed.
#
# Usage: ./tool/build_macos.sh [--debug] [--with-env]
#
set -euo pipefail

cd "$(dirname "$0")/.."

FLUTTER="${FLUTTER:-$HOME/development/flutter/bin/flutter}"
command -v "$FLUTTER" >/dev/null 2>&1 || FLUTTER="flutter"

MODE="--release"
WITH_ENV=0
for arg in "$@"; do
  case "$arg" in
    --debug) MODE="--debug" ;;
    --with-env) WITH_ENV=1 ;;
    *) echo "unknown option: $arg" >&2; exit 1 ;;
  esac
done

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

"$FLUTTER" build macos "$MODE" "${ENV_FLAG[@]}"

# Re-sign ad-hoc, from the inside out. The signature coming out of
# Xcode doesn't hold: App.framework is touched after being signed,
# and strict verification rejects the whole app ("nested code is modified").
# An outer signature is only valid if the inner ones are already valid.
if [ "$MODE" = "--release" ]; then
  APP="build/macos/Build/Products/Release/Crocuta.app"
  echo "==> re-signing ad-hoc"
  find "$APP/Contents/Frameworks" -maxdepth 1 \( -name "*.framework" -o -name "*.dylib" \) -print0 |
    while IFS= read -r -d '' f; do codesign --force --sign - --timestamp=none "$f"; done
  # The widget, with its sandbox and the exception to read the current
  # track: macOS won't load an extension without a sandbox.
  for ext in "$APP/Contents/PlugIns/"*.appex; do
    [ -e "$ext" ] || continue
    codesign --force --sign - --timestamp=none \
      --entitlements macos/CrocutaWidget/CrocutaWidget.entitlements "$ext"
  done
  codesign --force --sign - --timestamp=none \
    --entitlements macos/Runner/Release.entitlements "$APP"
  codesign --verify --deep --strict "$APP"
  echo "==> valid signature"
fi
