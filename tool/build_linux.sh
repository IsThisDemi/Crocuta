#!/bin/bash
# Costruisce Crocuta per Linux: un .deb (Ubuntu, Debian) e un .tar.gz
# portabile, per x64 (di serie) o arm64.
#
# Il gemello di build_windows.ps1, ma gira ovunque ci sia Docker (anche
# sul Mac): la build avviene in un container Ubuntu 24.04 con Flutter alla
# stessa versione di quello installato qui.
#
# Uso: ./tool/build_linux.sh [x64|arm64]
# I pacchetti finiscono in build/linux-dist/.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ARCH="${1:-x64}"
case "$ARCH" in
  x64) PLATFORM=linux/amd64 ;;
  arm64) PLATFORM=linux/arm64 ;;
  *) echo "architettura sconosciuta: $ARCH (x64 o arm64)" >&2; exit 1 ;;
esac
FLUTTER_VERSION="$(flutter --version --machine 2>/dev/null |
  python3 -c 'import json,sys; print(json.load(sys.stdin)["frameworkVersion"])')"
VERSION="$(sed -n 's/^version:[[:space:]]*//p' "$ROOT/pubspec.yaml")"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/crocuta-tools"
mkdir -p "$CACHE" "$ROOT/build/linux-dist"

sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

# I modelli di AutoMix, come per le altre build.
"$ROOT/tool/fetch_models.sh"

# IS-Net per le copertine in rilievo: su Linux, come su Windows, il
# sistema non stacca il soggetto da se'. Vedi tool/fetch_models.ps1.
SUBJECT="$ROOT/assets/models/isnet-general-use.onnx"
SUBJECT_SHA=60920e99c45464f2ba57bee2ad08c919a52bbf852739e96947fbb4358c0d964a
if [ ! -f "$SUBJECT" ] || [ "$(sha "$SUBJECT")" != "$SUBJECT_SHA" ]; then
  echo "==> scarico il modello delle copertine in rilievo (179 MB)"
  curl -fL --retry 3 -o "$SUBJECT.part" \
    https://github.com/danielgatis/rembg/releases/download/v0.0.0/isnet-general-use.onnx
  mv "$SUBJECT.part" "$SUBJECT"
  [ "$(sha "$SUBJECT")" = "$SUBJECT_SHA" ] ||
    { rm -f "$SUBJECT"; echo "modello scaricato ma l'impronta non torna" >&2; exit 1; }
fi

# ONNX Runtime 1.30, la stessa versione del Mac, dal pacchetto NuGet di
# Microsoft (che ha dentro le librerie per ogni sistema).
NUPKG="$CACHE/Microsoft.ML.OnnxRuntime.1.30.0.nupkg"
NUPKG_SHA=30df119bd9164eaa187666d93147448fdd4a9a1a3caf83f1505daf7af2d1c5d2
if [ ! -f "$NUPKG" ] || [ "$(sha "$NUPKG")" != "$NUPKG_SHA" ]; then
  echo "==> scarico ONNX Runtime 1.30"
  curl -fL --retry 3 -o "$NUPKG.part" \
    https://www.nuget.org/api/v2/package/Microsoft.ML.OnnxRuntime/1.30.0
  mv "$NUPKG.part" "$NUPKG"
  [ "$(sha "$NUPKG")" = "$NUPKG_SHA" ] ||
    { rm -f "$NUPKG"; echo "ONNX Runtime scaricato ma l'impronta non torna" >&2; exit 1; }
fi
ORT="$ROOT/third_party/onnxruntime/linux/libonnxruntime.so.1"
unzip -p "$NUPKG" "runtimes/linux-$ARCH/native/libonnxruntime.so" > "$ORT"

IMAGE="crocuta-linux-build:$FLUTTER_VERSION"
echo "==> ambiente di build ($IMAGE, $PLATFORM)"
docker build --platform "$PLATFORM" --build-arg "FLUTTER_VERSION=$FLUTTER_VERSION" \
  -t "$IMAGE-$ARCH" "$ROOT/tool/linux"

echo "==> build Crocuta $VERSION per Linux $ARCH"
docker run --rm --platform "$PLATFORM" \
  -v "$ROOT":/src:ro \
  -v "crocuta-linux-work-$ARCH":/work \
  -v "crocuta-linux-pub-$ARCH":/root/.pub-cache \
  -v "$ROOT/build/linux-dist":/out \
  "$IMAGE-$ARCH" /src/tool/linux/build_in_container.sh "$ARCH" "$VERSION"
