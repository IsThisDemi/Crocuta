import 'dart:io' show Platform;

import 'package:flutter/services.dart';

/// The app window on the Mac: for now only full screen, which the music
/// video turns on and off (macos/Runner/MainFlutterWindow.swift).
/// Elsewhere it does nothing.
class AppWindow {
  AppWindow._();

  static const _channel = MethodChannel('crocuta/window');

  static bool get supportsFullScreen => Platform.isMacOS;

  static Future<bool> isFullScreen() async {
    if (!supportsFullScreen) return false;
    try {
      return await _channel.invokeMethod<bool>('isFullScreen') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static Future<void> setFullScreen(bool on) async {
    if (!supportsFullScreen) return;
    try {
      await _channel.invokeMethod<void>('setFullScreen', on);
    } on MissingPluginException {
      // In tests: no window.
    } on PlatformException {
      // A window that does not go full screen must not break the video.
    }
  }
}
