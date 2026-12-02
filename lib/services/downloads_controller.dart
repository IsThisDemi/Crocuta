import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/track.dart';
import '../providers.dart';

/// The tracks downloaded on purpose, and those being downloaded.
///
/// Distinct from the preloader's stock: that one fills itself by sending
/// the next track ahead and gets evicted when it grows too large, these
/// you choose and they stay until you remove them.
class DownloadsState {
  final List<Track> tracks;

  /// Progress by id, from 0 to 1, only for those in progress.
  final Map<String, double> inProgress;

  const DownloadsState({this.tracks = const [], this.inProgress = const {}});

  bool has(String id) => tracks.any((t) => t.id == id);
  bool isDownloading(String id) => inProgress.containsKey(id);

  DownloadsState copyWith({
    List<Track>? tracks,
    Map<String, double>? inProgress,
  }) => DownloadsState(
    tracks: tracks ?? this.tracks,
    inProgress: inProgress ?? this.inProgress,
  );
}

class DownloadsController extends Notifier<DownloadsState> {
  @override
  DownloadsState build() {
    final storage = ref.read(storageServiceProvider);
    // The list is realigned with what is really on disk: a file deleted
    // by hand, or lost in an update, must not stay written in a list that
    // promises something that is no longer there.
    _reconcile();
    return DownloadsState(tracks: storage.downloads);
  }

  Future<void> _reconcile() async {
    // Tolerant on purpose: reading the disk can fail — in tests there is
    // not even an application path — and a list that cannot be realigned
    // is no reason to bring the Library down.
    try {
      final storage = ref.read(storageServiceProvider);
      final onDisk = await ref.read(songPreloaderProvider).downloadedIds();
      await storage.reconcileDownloads(
        onDisk,
        audioIdOf: ref.read(youtubeServiceProvider).knownAudioId,
      );
      final fresh = storage.downloads;
      if (fresh.length != state.tracks.length) {
        state = state.copyWith(tracks: fresh);
      }
    } catch (_) {}
  }

  /// Downloads a track. If it is already in the stock it moves it without
  /// re-downloading.
  Future<bool> download(Track track) async {
    if (state.has(track.id) || state.isDownloading(track.id)) return true;
    state = state.copyWith(inProgress: {...state.inProgress, track.id: 0});
    try {
      // The song, not the music video: it is the same file the player
      // will look for before going to the network.
      final audioId = await ref
          .read(youtubeServiceProvider)
          .audioIdFor(track.id);
      final result = await ref
          .read(songPreloaderProvider)
          .ensureDownloaded(
            audioId,
            permanent: true,
            onProgress: (p) {
              if (!state.isDownloading(track.id)) return;
              state = state.copyWith(
                inProgress: {...state.inProgress, track.id: p},
              );
            },
          );
      if (result == null) return false;
      await ref.read(storageServiceProvider).addDownload(track);
      // The lyrics along with the track: downloaded means "even without a
      // network", and an offline track whose lyrics do not open is half
      // offline.
      try {
        await lyricsFor(ref, title: track.title, artist: track.author);
      } catch (_) {}
      state = DownloadsState(
        tracks: ref.read(storageServiceProvider).downloads,
        inProgress: {...state.inProgress}..remove(track.id),
      );
      return true;
    } catch (_) {
      state = state.copyWith(
        inProgress: {...state.inProgress}..remove(track.id),
      );
      return false;
    }
  }

  Future<void> remove(String id) async {
    final preloader = ref.read(songPreloaderProvider);
    await preloader.removeDownload(id);
    final audioId = ref.read(youtubeServiceProvider).knownAudioId(id);
    if (audioId != id) await preloader.removeDownload(audioId);
    await ref.read(storageServiceProvider).removeDownload(id);
    state = state.copyWith(tracks: ref.read(storageServiceProvider).downloads);
  }
}
