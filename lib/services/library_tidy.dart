import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/track.dart';
import '../providers.dart';
import 'storage_service.dart';
import 'youtube_service.dart';

/// A saved track that looks like a video and not the song.
///
/// Two clues, one is enough: the cover is a video frame (the
/// `/vi/<id>/` addresses are those), or the title says so,
/// "(Official Video)", "[Lyric Video]", "(Official Audio)".
bool looksLikeVideo(Track t) {
  final art = t.thumbnailUrl;
  if (art.contains('ytimg.com/vi/') || art.contains('img.youtube.com/vi/')) {
    return true;
  }
  return RegExp(
    r'[\(\[][^\)\]]*\b(official|video|visuali[sz]er|lyrics?|audio|clip)\b',
    caseSensitive: false,
  ).hasMatch(t.title);
}

/// Re-dresses as songs the videos saved in the library.
///
/// When the player meets a video it recognizes it by itself, but only at the
/// moment it plays it: in favorites and recents there remained titles
/// like "Sfera Ebbasta - Lontano (Official Video)" on a frame
/// cropped square, until the day you listened to them again.
///
/// One pass at startup, in the background and unhurried: one track at a time,
/// with a pause between them, and at most [limit] at a time. An
/// already-checked track costs nothing, so from the second time
/// on only the new ones remain.
Future<int> tidyLibrary({
  required StorageService storage,
  required YouTubeService service,
  void Function()? onChanged,
  int limit = 30,
  Duration pause = const Duration(milliseconds: 400),
}) async {
  final seen = <String>{};
  final candidates = <Track>[
    for (final t in [
      ...storage.recentlyPlayed,
      ...storage.favorites,
      ...storage.downloads,
      for (final pl in storage.playlists)
        for (final e in (pl['tracks'] as List?) ?? const [])
          Track.fromJson(Map<String, dynamic>.from(e as Map)),
    ])
      if (looksLikeVideo(t) && seen.add(t.id)) t,
  ];

  final fixed = <Track>[];
  for (final t in candidates.take(limit)) {
    try {
      final song = await service.songVersionFor(t);
      if (song != null) fixed.add(song);
    } catch (_) {
      // A track that doesn't answer doesn't stop the others.
    }
    await Future<void>.delayed(pause);
  }

  if (fixed.isNotEmpty && await storage.refreshCachedTracks(fixed)) {
    onChanged?.call();
  }
  return fixed.length;
}

/// The pass, started once per session.
final libraryTidyProvider = FutureProvider<int>((ref) async {
  // After startup, not during: the first thing to do is show Home and
  // resume the session, not query YouTube about thirty tracks.
  await Future<void>.delayed(const Duration(seconds: 8));
  return tidyLibrary(
    storage: ref.read(storageServiceProvider),
    service: ref.read(youtubeServiceProvider),
    onChanged: () {
      ref.invalidate(favoritesProvider);
      ref.invalidate(recentlyPlayedProvider);
      ref.invalidate(playlistsProvider);
    },
  );
});
