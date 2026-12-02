#!/bin/bash
# Downloads AutoMix's models: the one that separates vocals and backing
# and the one that finds the beats.
#
# They live outside git and are downloaded once, with the hash checked:
# a truncated or different model would give wrong results without any
# error.
#
# Usage: ./tool/fetch_models.sh   (the build scripts already call it)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# fetch <destination> <url> <sha256> <description>
fetch() {
  local dest="$1" url="$2" sha="$3" what="$4"
  check() { [ -f "$dest" ] && [ "$(shasum -a 256 "$dest" | cut -d' ' -f1)" = "$sha" ]; }
  if check; then return; fi
  mkdir -p "$(dirname "$dest")"
  echo "==> downloading $what"
  curl -fL --retry 3 -o "$dest.part" "$url"
  mv "$dest.part" "$dest"
  if ! check; then
    rm -f "$dest"
    echo "$what downloaded but the hash doesn't match: removed" >&2
    exit 1
  fi
  echo "✓ $what in $dest"
}

fetch "$ROOT/assets/models/voc_ft.onnx" \
  "https://github.com/TRvlvr/model_repo/releases/download/all_public_uvr_models/UVR-MDX-NET-Voc_FT.onnx" \
  534b2070fcc7df514b13ef660dc8cbb328679c2374d04354a5c42bb14ecce111 \
  "the vocals/backing model (64 MB)"

# Beat This! (CPJKU, ISMIR 2024, MIT license): beats and downbeats. The
# "final0" checkpoint converted to ONNX; checked against the original
# PyTorch, same values to 3e-6. 82 MB.
fetch "$ROOT/assets/models/beat_this.onnx" \
  "https://github.com/CattyCathy/beat-this-onnx/releases/download/v0.0.1/beat-this-final0.onnx" \
  e5e37b7d1802895e42559c5a1ced7619b1601d257a5c8e167c9d45de37c1b078 \
  "the beat model (82 MB)"

# ONNX Runtime 1.30 for the Mac, instead of the 1.15 of the Dart package.
#
# With 1.30 CoreML runs the model on the GPU: on the M5 Pro Mac 30 s of
# audio are separated in 2.1 s instead of 9.9, with the exact same vocals
# (53.6 dB against the Python reference in both cases). 1.15 accepted
# CoreML but fell back to the CPU. 42 MB: outside git, like the model,
# and with the hash checked.
# Mac only: on the other systems the library is a different one (Windows
# ships it in the project, Linux downloads it via tool/build_linux.sh).
if [ "$(uname)" = Darwin ]; then
  ORT_DEST="$ROOT/third_party/onnxruntime/macos/libonnxruntime.1.30.0.dylib"
  # From Microsoft's NuGet package, as on Linux (tool/build_linux.sh):
  # the GitHub releases of microsoft/onnxruntime can no longer be downloaded.
  ORT_URL="https://www.nuget.org/api/v2/package/Microsoft.ML.OnnxRuntime/1.30.0"
  ORT_PKG_SHA="30df119bd9164eaa187666d93147448fdd4a9a1a3caf83f1505daf7af2d1c5d2"
  ORT_SHA="bffaa6ef856dba2c26f09c7c0e7018fd1562625f3485292c7ad28b83748c6879"

  # The library presents itself as @rpath/libonnxruntime.1.dylib, but in
  # the package it's named with the full version number: the app, linked
  # against it, looked for the short name at launch, didn't find it and
  # wouldn't start. It's given the name it has in the package, and a new
  # signature, because changing it invalidates Microsoft's. The sign that
  # it's already done is the name itself.
  ORT_ID="@rpath/libonnxruntime.1.30.0.dylib"
  ort_ok() { [ -f "$ORT_DEST" ] && [ "$(otool -D "$ORT_DEST" | tail -1)" = "$ORT_ID" ]; }

  if ! ort_ok; then
    echo "==> downloading ONNX Runtime 1.30 for the Mac"
    TMP=$(mktemp -d)
    curl -fL --retry 3 -o "$TMP/ort.nupkg" "$ORT_URL"
    if [ "$(shasum -a 256 "$TMP/ort.nupkg" | cut -d' ' -f1)" != "$ORT_PKG_SHA" ]; then
      rm -rf "$TMP"
      echo "ONNX Runtime downloaded but the hash doesn't match" >&2
      exit 1
    fi
    LIB="$TMP/libonnxruntime.1.30.0.dylib"
    unzip -p "$TMP/ort.nupkg" runtimes/osx-arm64/native/libonnxruntime.dylib > "$LIB"
    if [ "$(shasum -a 256 "$LIB" | cut -d' ' -f1)" != "$ORT_SHA" ]; then
      rm -rf "$TMP"
      echo "ONNX Runtime library different from the expected one" >&2
      exit 1
    fi
    cp "$LIB" "$ORT_DEST"
    install_name_tool -id "$ORT_ID" "$ORT_DEST" 2>/dev/null
    codesign --force --sign - --timestamp=none "$ORT_DEST"
    rm -rf "$TMP"
    ort_ok || { echo "invalid ONNX Runtime library" >&2; exit 1; }
    echo "✓ ONNX Runtime in $ORT_DEST"
  fi
fi
