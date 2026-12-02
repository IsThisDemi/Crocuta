import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/artist.dart';
import '../models/artist_names.dart';
import '../models/track.dart';
import '../providers.dart';
import 'discovery_controller.dart';
import 'smart_playlists.dart';

/// Favorites from the most recent, like Apple's "Recently Added".
///
/// The date is the one the sync already records for every favorite. Those
/// saved before it existed have a zero date: they stay at the bottom, in
/// the order they were in (which is anyway the one they were added in,
/// because the list grows at the end).
List<Track> recentlyAdded(List<Track> favorites, Map<String, int> addedAt) {
  final indexed = [
    for (var i = 0; i < favorites.length; i++) (i, favorites[i]),
  ];
  indexed.sort((a, b) {
    final byDate = (addedAt[b.$2.id] ?? 0).compareTo(addedAt[a.$2.id] ?? 0);
    return byDate != 0 ? byDate : b.$1.compareTo(a.$1);
  });
  return [for (final (_, t) in indexed) t];
}

/// The favorites' albums, like Apple's "Albums" entry: adding a track, its
/// album enters the library.
///
/// Only the tracks that know which album they are on: without the id the
/// card would not know what to open. An album appears once, even with
/// several saved tracks, and in the order in which the first one came in.
List<AlbumCard> albumsOf(List<Track> tracks) {
  final seen = <String>{};
  return [
    for (final t in tracks)
      if (t.albumId case final id? when seen.add(id))
        AlbumCard(
          browseId: id,
          title: t.albumName ?? t.title,
          subtitle: ArtistNames.splitArtists(t.author).firstOrNull ?? t.author,
          thumbnailUrl: t.thumbnailUrl,
        ),
  ];
}

final recentlyAddedProvider = Provider<List<Track>>(
  (ref) => recentlyAdded(
    ref.watch(favoritesProvider),
    ref.read(storageServiceProvider).marks('fav'),
  ),
);

final libraryAlbumsProvider = Provider<List<AlbumCard>>(
  (ref) => albumsOf(ref.watch(recentlyAddedProvider)),
);

/// How to sort a collection of tracks, Apple's "Sort By" entries.
///
/// The first entry depends on the collection: liked tracks have a date for
/// each track and start from the most recent, a playlist has the order in
/// which you built it.
enum SongSort {
  added('Recently Added'),
  playlist('Playlist Order'),
  title('Title'),
  artist('Artist'),
  album('Album');

  final String label;

  const SongSort(this.label);

  /// The entries for liked tracks and for a playlist.
  static const liked = [added, title, artist, album];
  static const ofPlaylist = [playlist, title, artist, album];

  /// A saved entry, if it is among [options]; otherwise the first.
  static SongSort byName(String? name, List<SongSort> options) =>
      options.firstWhere((s) => s.name == name, orElse: () => options.first);
}

/// A collection sorted and filtered by the page's search.
///
/// The filter looks at title, artists and album, ignoring case: it is
/// Apple's "Find in Playlist", which searches everything the row shows.
/// [addedAt] is only needed by [SongSort.added].
List<Track> sortSongs(
  List<Track> tracks, {
  required SongSort sort,
  String query = '',
  Map<String, int> addedAt = const {},
}) {
  final q = query.trim().toLowerCase();
  final matching = q.isEmpty
      ? tracks
      : [
          for (final t in tracks)
            if ('${t.title}\n${t.author}\n${t.albumName ?? ''}'
                .toLowerCase()
                .contains(q))
              t,
        ];

  switch (sort) {
    case SongSort.added:
      return recentlyAdded(matching, addedAt);
    case SongSort.playlist:
      return matching;
    case SongSort.title || SongSort.artist || SongSort.album:
      break;
  }

  String key(Track t) => switch (sort) {
    SongSort.artist => t.author,
    SongSort.album => t.albumName ?? '',
    _ => t.title,
  }.trim().toLowerCase();

  // On a tie of artist or album, the title: otherwise the tracks of the
  // same album would come out in any order.
  final sorted = [...matching]
    ..sort((a, b) {
      final byKey = key(a).compareTo(key(b));
      return byKey != 0
          ? byKey
          : a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
  // Without an album at the bottom, not at the top: an empty row as the key
  // would put them before the A.
  if (sort == SongSort.album) {
    return [
      ...sorted.where((t) => (t.albumName ?? '').isNotEmpty),
      ...sorted.where((t) => (t.albumName ?? '').isEmpty),
    ];
  }
  return sorted;
}

/// "21 songs, 52 minutes", like at the bottom of an Apple playlist.
///
/// The minutes only if the duration of all of them is known: a partial sum
/// would state a wrong number with a confident air.
String songsSummary(List<Track> tracks) {
  final n = tracks.length;
  final songs = '$n song${n == 1 ? '' : 's'}';
  if (n == 0 || tracks.any((t) => t.duration == null)) return songs;
  final total = tracks.fold(Duration.zero, (sum, t) => sum + t.duration!);
  final h = total.inHours;
  final m = total.inMinutes.remainder(60);
  final time = h == 0
      ? '$m minute${m == 1 ? '' : 's'}'
      : '$h hour${h == 1 ? '' : 's'}, $m minute${m == 1 ? '' : 's'}';
  return '$songs, $time';
}

/// The smart playlists, redone on every listen and every heart. Those
/// with fewer than three tracks are not shown: a playlist of one is not inviting.
final smartPlaylistsProvider = Provider<List<SmartPlaylist>>((ref) {
  final stats = ref.watch(statsProvider);
  final favorites = ref.watch(favoritesProvider);
  final storage = ref.read(storageServiceProvider);
  final now = DateTime.now();
  final log = storage.playLog;
  final tracks = {...storage.statTracks, for (final t in favorites) t.id: t};
  final addedAt = storage.marks('fav');
  final lastPlayed = {
    for (final e in stats.entries)
      if (e.value.lastPlayed case final d?) e.key: d,
  };
  return [
    // Discovery first: it is the only thing in here you do not already know.
    ...ref.watch(discoveryProvider),
    for (final (kind, list) in [
      (SmartKind.onRepeat, onRepeat(log, tracks, now: now)),
      (SmartKind.recentlyLiked, recentlyLiked(favorites, addedAt, now: now)),
      (SmartKind.lateNight, lateNight(log, tracks)),
      (
        SmartKind.forgotten,
        forgotten(favorites, lastPlayed, addedAt, now: now),
      ),
    ])
      if (list.length >= 3) SmartPlaylist(kind, list),
  ];
});
