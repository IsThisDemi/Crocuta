import 'dart:io' show Platform;

import 'package:flutter/services.dart';

import '../models/track.dart';
import 'mpris.dart';

/// The current track outside the app: Control Center and lock screen
/// on Mac and iPhone, notification and lock screen on Android, the
/// media controls of Windows (SMTC) and MPRIS on the Linux desktop. The
/// commands from there (play, pause, next, previous, seeking in the track)
/// come back into the app from [onRemoteCommand].
///
/// Mac, iPhone, Android and Windows have their native side on the channels
/// `crocuta/now_playing` and `crocuta/remote_commands`; Linux speaks D-Bus from
/// Dart (mpris.dart). Where there's nothing, every call does nothing.
class NowPlayingService {
  static const _channel = MethodChannel('crocuta/now_playing');
  static const _remote = MethodChannel('crocuta/remote_commands');

  /// A command from the system: `play`, `pause`, `toggle`, `next`,
  /// `previous`, `seek` (with `position` in seconds).
  void Function(String command, double? position)? onRemoteCommand;

  bool _listening = false;

  late final Mpris? _mpris = Platform.isLinux
      ? Mpris((command, position) => onRemoteCommand?.call(command, position))
      : null;

  /// Starts listening for system commands.
  void listen() {
    if (_listening) return;
    _listening = true;
    final mpris = _mpris;
    if (mpris != null) {
      mpris.start();
      return;
    }
    _remote.setMethodCallHandler((call) async {
      final args = call.arguments as Map?;
      final position = (args?['position'] as num?)?.toDouble();
      onRemoteCommand?.call(call.method, position);
    });
  }

  /// Sends the current state to the system.
  Future<void> update({
    required Track track,
    required bool isPlaying,
    required Duration position,
    required Duration duration,
    bool hasNext = true,
    bool hasPrevious = true,
  }) async {
    final mpris = _mpris;
    if (mpris != null) {
      mpris.update(
        MprisState(
          trackId: track.id,
          title: track.title,
          artist: track.author,
          artworkUrl: track.thumbnailUrl,
          playing: isPlaying,
          position: position,
          duration: duration,
          hasNext: hasNext,
          hasPrevious: hasPrevious,
        ),
      );
      return;
    }
    try {
      await _channel.invokeMethod('update', {
        'id': track.id,
        'title': track.title,
        'artist': track.author,
        'artworkUrl': track.thumbnailUrl,
        'position': position.inMilliseconds / 1000.0,
        'duration': duration.inMilliseconds / 1000.0,
        'playing': isPlaying,
        'hasNext': hasNext,
        'hasPrevious': hasPrevious,
      });
    } catch (_) {
      // No native side: nothing to show.
    }
  }

  /// Nothing playing anymore.
  Future<void> clear() async {
    final mpris = _mpris;
    if (mpris != null) {
      mpris.clear();
      return;
    }
    try {
      await _channel.invokeMethod('clear');
    } catch (_) {
      // No native side: nothing to remove.
    }
  }

  void dispose() {
    if (_mpris == null) _remote.setMethodCallHandler(null);
    _mpris?.dispose();
    _listening = false;
  }
}
