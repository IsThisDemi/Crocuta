#!/bin/bash
# Inside the tool/linux/Dockerfile container: copies the project (read-only
# in /src) to /work, builds and puts the packages in /out.
# Launched by tool/build_linux.sh.
set -euo pipefail
ARCH="$1"      # x64 o arm64
VERSION="$2"   # from the pubspec, e.g. 1.4.0+5

# The working copy lives in the container: the project's build/ and
# .dart_tool stay the Mac's. No .env: the build doesn't carry the sync
# data.
mkdir -p /work/crocuta
rsync -a --delete \
  --exclude /build --exclude /.dart_tool --exclude /.git --exclude /.env \
  --exclude /crocuta_sync.local.gs --exclude /.playwright-mcp \
  --exclude /ios/Pods --exclude /macos/Pods --exclude /android/.gradle \
  --exclude '/linux/flutter/ephemeral' \
  /src/ /work/crocuta/
cd /work/crocuta
flutter pub get
flutter build linux --release

BUNDLE="build/linux/$ARCH/release/bundle"
NAME="${VERSION%%+*}"
DEB_ARCH=$([ "$ARCH" = x64 ] && echo amd64 || echo arm64)
rm -rf /tmp/pkg && mkdir -p /tmp/pkg

# The portable zip (tar.gz): unpack it and run ./crocuta.
mkdir -p /tmp/pkg/tar/crocuta
cp -a "$BUNDLE"/. /tmp/pkg/tar/crocuta/
cp /src/tool/linux/crocuta.desktop /tmp/pkg/tar/crocuta/
TAR="/out/Crocuta-$NAME-linux-$ARCH.tar.gz"
tar -C /tmp/pkg/tar -czf "$TAR" crocuta
echo "OK: $TAR"

# The .deb package, for Ubuntu and Debian: in /opt/crocuta, with the
# link in the applications menu.
D=/tmp/pkg/deb
mkdir -p "$D/DEBIAN" "$D/opt" "$D/usr/bin" "$D/usr/share/applications" \
  "$D/usr/share/icons/hicolor/512x512/apps"
cp -a "$BUNDLE" "$D/opt/crocuta"
ln -s /opt/crocuta/crocuta "$D/usr/bin/crocuta"
sed 's|^Exec=.*|Exec=/opt/crocuta/crocuta %U|' /src/tool/linux/crocuta.desktop \
  > "$D/usr/share/applications/dev.riccardo.crocuta.desktop"
cp "$BUNDLE/data/crocuta.png" \
  "$D/usr/share/icons/hicolor/512x512/apps/dev.riccardo.crocuta.png"
cat > "$D/DEBIAN/control" <<CONTROL
Package: crocuta
Version: $VERSION
Architecture: $DEB_ARCH
Maintainer: IsThisDemi <101111538+IsThisDemi@users.noreply.github.com>
Depends: libgtk-3-0t64 | libgtk-3-0, libmpv2
Section: sound
Priority: optional
Homepage: https://github.com/IsThisDemi/Crocuta
Description: The music player that mixes like a DJ
 Crocuta plays music from YouTube Music, mixes one song into the next
 like a DJ, sings along with you and follows you from one device to the
 next.
CONTROL
DEB="/out/Crocuta-$NAME-linux-$ARCH.deb"
dpkg-deb --build --root-owner-group "$D" "$DEB" >/dev/null
echo "OK: $DEB"
