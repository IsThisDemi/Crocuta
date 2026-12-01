# L'ambiente per costruire Crocuta per Linux: Ubuntu 24.04, con Flutter
# alla stessa versione del Mac. Lo usa tool/build_linux.sh, che porta il
# progetto dentro e i pacchetti fuori.
#
# Su 24.04 perche' c'e' libmpv2: l'app si collega a libmpv.so.2, quella di
# Ubuntu 24.04 e successive, Debian 13, Fedora e Arch.
FROM ubuntu:24.04

ARG FLUTTER_VERSION
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates curl git unzip xz-utils zip rsync file \
      build-essential clang cmake ninja-build pkg-config \
      libgtk-3-dev liblzma-dev libmpv-dev \
      dpkg-dev \
      xvfb xdotool imagemagick dbus-x11 \
 && rm -rf /var/lib/apt/lists/*

RUN git clone --depth 1 --branch "$FLUTTER_VERSION" \
      https://github.com/flutter/flutter.git /opt/flutter \
 && git config --global --add safe.directory /opt/flutter
ENV PATH=/opt/flutter/bin:$PATH
RUN flutter config --no-analytics --enable-linux-desktop \
 && flutter precache --linux
