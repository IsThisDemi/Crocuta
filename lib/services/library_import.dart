import '../models/track.dart';
import 'library_views.dart';
import 'youtube_service.dart';

/// What to add to the liked songs when importing a library from outside,
/// and with what date. [datedExisting] are the dates to give to the liked
/// songs that were already there and didn't have one.
typedef LibraryImport = ({
  List<Track> tracks,
  List<int> addedAt,
  Map<String, int> datedExisting,
});

/// A key to recognize the same song under different ids: title without
/// guests or video descriptions, and first performer.
///
/// It guards against duplicates the id can't see: the same song saved once
/// from the music video and once from the song has two different YouTube
/// ids.
String songIdentity(Track t) {
  String plain(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
  final title = YouTubeService.songTitleKey(
    YouTubeService.stripFeaturing(t.title),
    loose: true,
  );
  return '$title|${plain(YouTubeService.primaryArtist(t.author))}';
}

/// The imported songs to add, in the order they arrive (most recent
/// first), without those already there and without repeats.
///
/// The dates come before that of Crocuta's oldest liked song: sorted by
/// "Recently Added", the songs added here stay on top, and right below them
/// the imported ones begin, each one second older than the previous so that
/// they keep the order of the library they come from.
///
/// Crocuta's liked songs saved before the date was recorded don't have
/// one, and in "Recently Added" they sit at the bottom: without fixing them
/// they'd end up below all the imported ones. They get a date between the
/// oldest dated one and the first imported one, in the order they were
/// shown in.
LibraryImport planLibraryImport({
  required List<Track> existing,
  required Map<String, int> existingAddedAt,
  required List<Track> incoming,
  required int now,
}) {
  final ids = {for (final t in existing) t.id};
  final keys = {for (final t in existing) songIdentity(t)};
  final dates = [
    for (final t in existing)
      if ((existingAddedAt[t.id] ?? 0) > 0) existingAddedAt[t.id]!,
  ];
  var next = dates.isEmpty ? now : dates.reduce((a, b) => a < b ? a : b);

  final datedExisting = <String, int>{};
  for (final t in recentlyAdded(existing, existingAddedAt)) {
    if ((existingAddedAt[t.id] ?? 0) > 0) continue;
    next -= 1000;
    datedExisting[t.id] = next;
  }

  final tracks = <Track>[];
  for (final t in incoming) {
    if (!ids.add(t.id)) continue;
    if (!keys.add(songIdentity(t))) continue;
    tracks.add(t);
  }
  final addedAt = <int>[];
  for (var i = 0; i < tracks.length; i++) {
    next -= 1000;
    addedAt.add(next);
  }
  return (tracks: tracks, addedAt: addedAt, datedExisting: datedExisting);
}
