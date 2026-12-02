import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'stem_service.dart';

/// Karaoke, seen from outside: on or off, how much vocal is left, and
/// whether the track's backing is still being prepared.
class KaraokeState {
  final bool enabled;

  /// How much vocal is left, from 0 (backing only) to 1 (the track as it
  /// is).
  final double voice;

  /// From 0 to 1 while the backing of the current track is being
  /// separated; null otherwise.
  final double? preparing;

  /// Whether the backing is really playing, in place of the vocal.
  final bool active;

  const KaraokeState({
    this.enabled = false,
    this.voice = 0.15,
    this.preparing,
    this.active = false,
  });

  KaraokeState copyWith({
    bool? enabled,
    double? voice,
    double? preparing,
    bool clearPreparing = false,
    bool? active,
  }) => KaraokeState(
    enabled: enabled ?? this.enabled,
    voice: voice ?? this.voice,
    preparing: clearPreparing ? null : (preparing ?? this.preparing),
    active: active ?? this.active,
  );
}

final karaokeProvider = StateProvider<KaraokeState>(
  (ref) => const KaraokeState(),
);

/// The separated backings, one per track, and the queue of whoever
/// prepares them.
///
/// One separation at a time: they're heavy, and two together would take
/// the same time as two in a row, but would deliver both late. The last
/// three backings are kept (the track, the previous, the next) and the
/// others are deleted: a whole track in float weighs a few tens of MB.
class KaraokeBases {
  final StemService stems;

  KaraokeBases(this.stems);

  final Map<String, File> _ready = {};
  final List<String> _order = [];
  final Map<String, Future<File?>> _jobs = {};

  /// Who watches the progress of each job: the last one who asked. A
  /// backing prepared in advance, silently, must be able to show how far
  /// along it is as soon as it's reached.
  final Map<String, void Function(double)> _watch = {};
  Future<void> _queue = Future.value();

  File? readyFor(String audioId) => _ready[audioId];

  /// The backing of [audioId]: immediately if there, otherwise queued.
  Future<File?> baseFor(
    String audioId, {
    void Function(double progress)? onProgress,
  }) {
    final done = _ready[audioId];
    if (done != null) return Future.value(done);
    if (onProgress != null) _watch[audioId] = onProgress;
    final running = _jobs[audioId];
    if (running != null) return running;
    final completer = Completer<File?>();
    _jobs[audioId] = completer.future;
    _queue = _queue.then((_) async {
      try {
        final file = await stems.renderInstrumental(
          audioId,
          onProgress: (p) => _watch[audioId]?.call(p),
        );
        if (file != null) _keep(audioId, file);
        completer.complete(file);
      } catch (e) {
        debugPrint('karaoke: backing not separated ($e)');
        completer.complete(null);
      } finally {
        _jobs.remove(audioId);
        _watch.remove(audioId);
      }
    });
    return completer.future;
  }

  void _keep(String audioId, File file) {
    _ready[audioId] = file;
    _order
      ..remove(audioId)
      ..add(audioId);
    while (_order.length > 3) {
      final old = _order.removeAt(0);
      final f = _ready.remove(old);
      if (f != null) unawaited(f.delete().then((_) {}, onError: (_) {}));
    }
  }
}
