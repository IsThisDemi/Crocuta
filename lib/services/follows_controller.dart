import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/artist.dart';
import '../providers.dart';

/// A followed artist.
class FollowedArtist {
  final String browseId;
  final String name;
  final String? thumbnailUrl;

  const FollowedArtist({
    required this.browseId,
    required this.name,
    this.thumbnailUrl,
  });

  factory FollowedArtist.fromJson(Map<String, dynamic> j) => FollowedArtist(
    browseId: j['browseId'] as String,
    name: (j['name'] as String?) ?? '',
    thumbnailUrl: j['thumbnailUrl'] as String?,
  );
}

/// A release by an artist you follow.
class NewRelease {
  final AlbumCard album;
  final String artistName;

  /// The year declared in the subtitle, when present. Used for sorting:
  /// YouTube Music gives the year and not the date, so it's the most
  /// precision available.
  final int? year;

  /// Last time we looked: it wasn't there.
  final bool isNew;

  /// The release day, when found: see
  /// YoutubeService.releaseDateOf.
  final DateTime? date;

  const NewRelease({
    required this.album,
    required this.artistName,
    this.year,
    this.isNew = false,
    this.date,
  });

  NewRelease withDate(DateTime? d) => NewRelease(
    album: album,
    artistName: artistName,
    year: year ?? d?.year,
    isNew: isNew,
    date: d,
  );

  /// When to sort it: the date, or failing that the middle of its year;
  /// with not even the year, at the bottom.
  DateTime get sortKey =>
      date ?? (year == null ? DateTime(1900) : DateTime(year!, 7));

  static final _year = RegExp(r'(19|20)\d{2}');

  static int? yearOf(AlbumCard a) {
    final m = _year.firstMatch(a.subtitle);
    return m == null ? null : int.tryParse(m.group(0)!);
  }
}

class FollowsController extends Notifier<List<FollowedArtist>> {
  @override
  List<FollowedArtist> build() => _read();

  List<FollowedArtist> _read() => [
    for (final a in ref.read(storageServiceProvider).followed)
      FollowedArtist.fromJson(a),
  ];

  bool isFollowing(String browseId) => state.any((a) => a.browseId == browseId);

  /// When following, what the artist has published so far is recorded, but
  /// not to hide it: it only serves to know, next time, what appeared in
  /// the meantime and put it first.
  Future<void> follow(ArtistPage page) async {
    final storage = ref.read(storageServiceProvider);
    await storage.follow(
      browseId: page.browseId,
      name: page.name,
      thumbnailUrl: page.thumbnailUrl,
    );
    await storage.setSeenReleases(page.browseId, {
      for (final a in [...page.albums, ...page.singles]) a.browseId,
    });
    state = _read();
  }

  Future<void> unfollow(String browseId) async {
    await ref.read(storageServiceProvider).unfollow(browseId);
    state = _read();
  }
}

/// The latest releases from the artists you follow.
///
/// Shows the most recent ones, not only those never seen. The first version
/// did the opposite — following an artist marked everything as already
/// seen, so as not to flood Home with their discography — and the result
/// was a section that stayed empty until that artist published something.
/// Months, potentially. A feature that looks broken is worse than one that
/// repeats something you already knew.
///
/// From the most recent, by release day: see below.
///
/// It costs one request per followed artist, so it isn't redone on every
/// open.
/// How many releases per artist to look up the exact date for.
const _datedPerArtist = 6;

final latestReleasesProvider = FutureProvider<List<NewRelease>>((ref) async {
  // We watch who you follow, not the list itself: sync reloads the list on
  // every pass — on the Mac each time the window loses focus — and a
  // reloaded list is a new object even when it holds the same people.
  // Just clicking on another app was enough to re-download the page of
  // every followed artist here, and meanwhile the Home section vanished.
  // Equal ids change nothing.
  ref.watch(followsProvider.select((f) => f.map((a) => a.browseId).join('|')));
  final follows = ref.read(followsProvider);
  if (follows.isEmpty) return const [];

  final storage = ref.read(storageServiceProvider);
  final service = ref.read(youtubeServiceProvider);
  final seenIds = <String>{};
  // One row per artist, in the order YouTube Music returns them.
  final perArtist = <List<NewRelease>>[];

  for (final artist in follows) {
    try {
      final page = await service.getArtistPage(artist.browseId);
      final known = storage.seenReleases(artist.browseId);
      final mine = <NewRelease>[];
      // Albums and singles alternating, so an artist who mostly publishes
      // singles doesn't fall behind one who makes albums.
      final a = page.albums;
      final si = page.singles;
      for (var i = 0; i < (a.length > si.length ? a.length : si.length); i++) {
        for (final r in [if (i < a.length) a[i], if (i < si.length) si[i]]) {
          // The same album can appear under two followed artists.
          if (!seenIds.add(r.browseId)) continue;
          mine.add(
            NewRelease(
              album: r,
              artistName: artist.name,
              year: NewRelease.yearOf(r),
              isNew: !known.contains(r.browseId),
            ),
          );
        }
      }
      if (mine.isNotEmpty) perArtist.add(mine);
    } catch (_) {
      // An artist that doesn't respond mustn't make the others disappear.
    }
  }

  // From the most recent, by real date. Before, they took turns among the
  // artists — each one's most recent, then the second — and a three-year-old
  // album by one ended up ahead of another's single from yesterday.
  //
  // The exact date is only requested for each artist's first releases,
  // which YouTube Music already lists from the most recent: the others are
  // old anyway. Once found it stays in memory.
  final candidates = <String>[
    for (final list in perArtist)
      for (final r in list.take(_datedPerArtist)) r.album.browseId,
  ];
  final dates = <String, DateTime>{};
  final missing = <String>[];
  for (final id in candidates) {
    final known = storage.releaseDate(id);
    if (known != null) {
      dates[id] = known;
    } else {
      missing.add(id);
    }
  }
  final found = <String, DateTime>{};
  for (var i = 0; i < missing.length; i += 6) {
    await Future.wait([
      for (final id in missing.skip(i).take(6))
        service
            .releaseDateOf(id)
            .then<void>((d) {
              if (d != null) found[id] = d;
            })
            .catchError((Object _) {}),
    ]);
  }
  await storage.setReleaseDates(found);
  dates.addAll(found);

  final out = [
    for (final list in perArtist)
      for (final r in list) r.withDate(dates[r.album.browseId]),
  ]..sort((x, y) => y.sortKey.compareTo(x.sortKey));

  await storage.setLastReleaseCheck(DateTime.now());
  return out;
});
