#!/bin/bash
# Rebuilds libmpv for macOS and iOS with ffmpeg's audio filters.
#
# The libmpv that media_kit downloads has only the `equalizer` filter from
# ffmpeg: volume, highpass, ebur128, alimiter, atempo... are missing, and
# with any of them in the chain the track does not play ("Audio filter
# initialized failed"). AutoMix uses them all, so the libraries are rebuilt
# from media-kit/libmpv-darwin-build at the same version media_kit uses
# (v0.6.0), adding only the filters, and the fixes to build with
# Xcode 26, cmake 4 and meson 1.12, tools that did not exist in 2023.
# All of it lives in tool/libmpv/crocuta-filters.patch.
#
# Usage: ./tool/build_libmpv.sh [macos|ios|all]   (default: all)
# Needs: brew install cmake go meson ninja
#
# It takes about twenty minutes per platform. At the end the frameworks
# end up in third_party/media_kit_libs_{macos,ios}_video, which the
# pubspec uses in place of the published packages.
set -euo pipefail

TARGET="${1:-all}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# The working folder: the patch's cross-files get its absolute path right
# after the git apply.
WORK="${LIBMPV_WORK:-$HOME/Docs/libmpv-build/libmpv-darwin-build}"
VERSION=v0.6.0-crocuta

if [ ! -d "$WORK" ]; then
  mkdir -p "$(dirname "$WORK")"
  git clone https://github.com/media-kit/libmpv-darwin-build.git "$WORK"
fi
cd "$WORK"
if [ -z "$(git status --porcelain)" ]; then
  git fetch --depth 1 origin tag v0.6.0
  git checkout -q v0.6.0
  git apply "$ROOT/tool/libmpv/crocuta-filters.patch"
  # The patch leaves @WORK@ where the cross-files want the absolute path
  # of compat/sincosf.h: it is filled in here, for the machine that builds.
  sed -i '' "s|@WORK@|$WORK|g" cross-files/*.ini
fi

install_frameworks() { # <os> <package>
  local archive="build/output/libmpv-xcframeworks_${VERSION}_$1-universal-video-default.tar.gz"
  make VERSION="$VERSION" "$archive"
  local dest="$ROOT/third_party/$2/$1/Frameworks"
  local tmp
  tmp="$(mktemp -d)"
  tar -xzf "$archive" -C "$tmp"
  rm -rf "$dest"/*.xcframework "$dest/.symlinks"
  cp -R "$tmp"/*/*.xcframework "$dest/"
  rm -rf "$tmp"
  make -C "$ROOT/third_party/$2/$1"
  echo "✓ $1: framework in $dest"
}

case "$TARGET" in
  macos) install_frameworks macos media_kit_libs_macos_video ;;
  ios) install_frameworks ios media_kit_libs_ios_video ;;
  all)
    install_frameworks macos media_kit_libs_macos_video
    install_frameworks ios media_kit_libs_ios_video
    ;;
  *) echo "usage: $0 [macos|ios|all]" >&2; exit 1 ;;
esac
