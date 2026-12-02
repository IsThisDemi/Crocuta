#!/bin/bash
# Builds Crocuta for Linux: a .deb (Ubuntu, Debian) and a portable
# .tar.gz, for x64 (default) or arm64.
#
# The twin of build_windows.ps1, but it runs anywhere Docker is available
# (even on the Mac): the build happens in an Ubuntu 24.04 container with
# Flutter at the same version as the one installed here.
#
# Usage: ./tool/build_linux.sh [x64|arm64]
# The packages end up in build/linux-dist/.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ARCH="${1:-x64}"
case "$ARCH" in
  x64) PLATFORM=linux/amd64 ;;
  arm64) PLATFORM=linux/arm64 ;;
  *) echo "unknown architecture: $ARCH (x64 or arm64)" >&2; exit 1 ;;
esac
FLUTTER_VERSION="$(flutter --version --machine 2>/dev/null |
  python3 -c 'import json,sys; print(json.load(sys.stdin)["frameworkVersion"])')"
VERSION="$(sed -n 's/^version:[[:space:]]*//p' "$ROOT/pubspec.yaml")"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/crocuta-tools"
mkdir -p "$CACHE" "$ROOT/build/linux-dist"

sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

# The AutoMix models, as for the other builds.
"$ROOT/tool/fetch_models.sh"

# IS-Net for the embossed covers: on Linux, as on Windows, the system
# does not cut out the subject by itself. See tool/fetch_models.ps1.
SUBJECT="$ROOT/assets/models/isnet-general-use.onnx"
SUBJECT_SHA=60920e99c45464f2ba57bee2ad08c919a52bbf852739e96947fbb4358c0d964a
if [ ! -f "$SUBJECT" ] || [ "$(sha "$SUBJECT")" != "$SUBJECT_SHA" ]; then
  echo "==> downloading the embossed covers model (179 MB)"
  curl -fL --retry 3 -o "$SUBJECT.part" \
    https://github.com/danielgatis/rembg/releases/download/v0.0.0/isnet-general-use.onnx
  mv "$SUBJECT.part" "$SUBJECT"
  [ "$(sha "$SUBJECT")" = "$SUBJECT_SHA" ] ||
    { rm -f "$SUBJECT"; echo "model downloaded but the hash does not match" >&2; exit 1; }
fi

# Whisper "small" (OpenAI, MIT license) quantized by onnx-community, at
# a fixed revision: speech recognition, which Linux does not have. See
# lib/services/whisper.dart. 250 MB in four files.
whisper() {
  local dest="$ROOT/assets/models/whisper/$1" sum="$3"
  if [ -f "$dest" ] && [ "$(sha "$dest")" = "$sum" ]; then return; fi
  mkdir -p "$(dirname "$dest")"
  echo "==> downloading Whisper: $1"
  curl -fL --retry 3 -o "$dest.part" \
    "https://huggingface.co/onnx-community/whisper-small/resolve/36050c46d777d46dc4b5f43f6d90574fc38f8732/$2"
  mv "$dest.part" "$dest"
  [ "$(sha "$dest")" = "$sum" ] ||
    { rm -f "$dest"; echo "Whisper $1: the hash does not match" >&2; exit 1; }
}
whisper encoder.onnx onnx/encoder_model_quantized.onnx \
  a43a83f3c5361cd591cfa7c36f14b43cf7cb22f47a415cc14a8d557be800fa92
whisper decoder.onnx onnx/decoder_model_merged_quantized.onnx \
  ec07c3cbb64172c39791e26ee870a65ac22b458c36722bfe2776b3dbf741e0c9
whisper tokenizer.json tokenizer.json \
  27fc476bfe7f17299480be2273fc0608e4d5a99aba2ab5dec5374b4482d1a566
whisper generation_config.json generation_config.json \
  f538b28220c6a6d6f1af1458d4141cacb4ef4963df3de98a19490440c412ddf0

# ONNX Runtime 1.30, the same version as the Mac, from Microsoft's NuGet
# package (which has the libraries for every system inside).
NUPKG="$CACHE/Microsoft.ML.OnnxRuntime.1.30.0.nupkg"
NUPKG_SHA=30df119bd9164eaa187666d93147448fdd4a9a1a3caf83f1505daf7af2d1c5d2
if [ ! -f "$NUPKG" ] || [ "$(sha "$NUPKG")" != "$NUPKG_SHA" ]; then
  echo "==> downloading ONNX Runtime 1.30"
  curl -fL --retry 3 -o "$NUPKG.part" \
    https://www.nuget.org/api/v2/package/Microsoft.ML.OnnxRuntime/1.30.0
  mv "$NUPKG.part" "$NUPKG"
  [ "$(sha "$NUPKG")" = "$NUPKG_SHA" ] ||
    { rm -f "$NUPKG"; echo "ONNX Runtime downloaded but the hash does not match" >&2; exit 1; }
fi
ORT="$ROOT/third_party/onnxruntime/linux/libonnxruntime.so.1"
unzip -p "$NUPKG" "runtimes/linux-$ARCH/native/libonnxruntime.so" > "$ORT"

IMAGE="crocuta-linux-build:$FLUTTER_VERSION"
echo "==> build environment ($IMAGE, $PLATFORM)"
docker build --platform "$PLATFORM" --build-arg "FLUTTER_VERSION=$FLUTTER_VERSION" \
  -t "$IMAGE-$ARCH" "$ROOT/tool/linux"

echo "==> building Crocuta $VERSION for Linux $ARCH"
docker run --rm --platform "$PLATFORM" \
  -v "$ROOT":/src:ro \
  -v "crocuta-linux-work-$ARCH":/work \
  -v "crocuta-linux-pub-$ARCH":/root/.pub-cache \
  -v "$ROOT/build/linux-dist":/out \
  "$IMAGE-$ARCH" /src/tool/linux/build_in_container.sh "$ARCH" "$VERSION"
