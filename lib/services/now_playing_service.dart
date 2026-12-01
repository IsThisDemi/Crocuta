import 'dart:io' show Platform;

import 'package:flutter/services.dart';

import '../models/track.dart';
import 'mpris.dart';

/// Il brano di adesso fuori dall'app: Centro di Controllo e schermata di
/// blocco su Mac e iPhone, notifica e schermata di blocco su Android, i
/// controlli multimediali di Windows (SMTC) e MPRIS sul desktop Linux. I
/// comandi da li' (play, pausa, avanti, indietro, spostarsi nel brano)
/// tornano nell'app da [onRemoteCommand].
///
/// Mac, iPhone, Android e Windows hanno il loro lato nativo sui canali
/// `crocuta/now_playing` e `crocuta/remote_commands`; Linux parla D-Bus da
/// Dart (mpris.dart). Dove non c'e' niente, ogni chiamata non fa nulla.
class NowPlayingService {
  static const _channel = MethodChannel('crocuta/now_playing');
  static const _remote = MethodChannel('crocuta/remote_commands');

  /// Un comando dal sistema: `play`, `pause`, `toggle`, `next`,
  /// `previous`, `seek` (con `position` in secondi).
  void Function(String command, double? position)? onRemoteCommand;

  bool _listening = false;

  late final Mpris? _mpris = Platform.isLinux
      ? Mpris((command, position) => onRemoteCommand?.call(command, position))
      : null;

  /// Comincia ad ascoltare i comandi del sistema.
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

  /// Manda al sistema lo stato di adesso.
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
      // Nessun lato nativo: niente da mostrare.
    }
  }

  /// Niente piu' in riproduzione.
  Future<void> clear() async {
    final mpris = _mpris;
    if (mpris != null) {
      mpris.clear();
      return;
    }
    try {
      await _channel.invokeMethod('clear');
    } catch (_) {
      // Nessun lato nativo: niente da togliere.
    }
  }

  void dispose() {
    if (_mpris == null) _remote.setMethodCallHandler(null);
    _mpris?.dispose();
    _listening = false;
  }
}
