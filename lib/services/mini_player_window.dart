import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// The Mac's mini player, the small window that stays above other apps.
///
/// The window is native (macos/Runner/MiniPlayerController.swift) and takes
/// its data from the same `crocuta/now_playing` as Control Center: from
/// here it's only opened and closed. Elsewhere it doesn't exist, and every
/// call does nothing.
class MiniPlayerWindow {
  MiniPlayerWindow._();

  static const _channel = MethodChannel('crocuta/mini_player');

  static bool get isSupported => Platform.isMacOS;

  /// Opens the mini player, or closes it if it's already open (like ⌥⌘M).
  static Future<void> toggle() => _call('toggle');

  static Future<void> show() => _call('show');

  static Future<void> hide() => _call('hide');

  /// The music of the track being played, for the mini player's blob that
  /// moves with it like the app's ones (see BeatPulse): the bass hits, the
  /// snare hits and the energy, [rate] values per second from second zero
  /// of the track. Sent once per track: the window reads them by itself at
  /// its position, even with the app hidden, when Flutter isn't drawing
  /// and couldn't tell it anything.
  static Future<void> setMusic({
    required double rate,
    required Float32List pulse,
    required Float32List snap,
    required Float32List energy,
  }) => _call('music', {
    'rate': rate,
    'pulse': pulse,
    'snap': snap,
    'energy': energy,
  });

  /// The track has changed and its music isn't there yet: the blob only
  /// breathes.
  static Future<void> clearMusic() => _call('music', null);

  /// How much the blob moves with the music: the Settings slider, 0-2.
  static Future<void> setMusicIntensity(double value) =>
      _call('musicIntensity', value);

  static Future<void> _call(String method, [Object? args]) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>(method, args);
    } on MissingPluginException {
      // In tests and in builds without the native side: no window.
    } on PlatformException {
      // Same: a mini player that doesn't open must not break anything else.
    }
  }
}
