import 'package:flutter/foundation.dart';

import '../models/artist.dart';
import '../models/track.dart';
import '../providers.dart';
import 'follows_controller.dart';
import 'library_views.dart';

/// Sorting and filters for the library pages: liked songs, downloaded,
/// albums, artists and playlists.
///
/// Everything here is pure, with no widgets and no disk: the pages pass the
/// lists and dates they already have, and get back the list to show. That
/// way it can be tested without an app around it, and the page sorts once
/// per change (see [Memo]) instead of on every rebuild.

/// The "Sort By" entries, for all pages.
///
/// Each has a natural direction — the one you pick by tapping it the first
/// time, like the column headers of Music on the Mac — and the words that
/// say it in the menu: "from A to Z" makes sense, "ascending" on a date
/// doesn't.
enum SortKey {
  added('Recently Added', 'Newest First', 'Oldest First'),
  updated('Recently Updated', 'Newest First', 'Oldest First'),
  followed('Recently Followed', 'Newest First', 'Oldest First'),
  playlist('Playlist Order', 'First to Last', 'Last to First'),
  title('Title', 'A to Z', 'Z to A'),
  name('Name', 'A to Z', 'Z to A'),
  artist('Artist', 'A to Z', 'Z to A'),
  album('Album', 'A to Z', 'Z to A'),
  plays('Most Played', 'Most First', 'Fewest First'),
  duration('Duration', 'Shortest First', 'Longest First'),
  year('Year', 'Newest First', 'Oldest First');

  final String label;
  final String natural;
  final String inverse;

  const SortKey(this.label, this.natural, this.inverse);

  /// The entries of each page; the first is the default.
  static const liked = [added, title, artist, album, plays, duration];
  static const downloads = [added, title, artist, album, plays, duration];
  static const ofPlaylist = [playlist, title, artist, album, plays, duration];
  static const albums = [added, title, artist, year];
  static const artists = [name, followed];
  static const playlists = [added, updated, name];
}

/// The filters of the song collections.
enum SongFilter {
  downloaded('Downloaded Only'),
  clean('Hide Explicit');

  final String label;

  const SongFilter(this.label);
}

/// How a page is sorted and filtered: the entry, the direction, the filters.
@immutable
class LibraryView {
  final SortKey sort;

  /// The direction opposite to the natural one of [sort].
  final bool reversed;
  final Set<SongFilter> filters;

  const LibraryView(
    this.sort, {
    this.reversed = false,
    this.filters = const {},
  });

  /// The default view of a page: the first entry, in its direction.
  factory LibraryView.initial(List<SortKey> options) =>
      LibraryView(options.first);

  /// Reads back what [encodeSort] and [encodeFilters] saved.
  ///
  /// An entry the page no longer offers — or the name from an old version —
  /// goes back to the default one, not to an error. "title" without suffix
  /// is also what the previous sort saved, which this way survives the
  /// update.
  factory LibraryView.decode(
    String? sort,
    Iterable<String> filters, {
    required List<SortKey> options,
    List<SongFilter> allowed = const [],
  }) {
    final parts = (sort ?? '').split(':');
    final key = options.firstWhere(
      (k) => k.name == parts.first,
      orElse: () => options.first,
    );
    final reversed =
        key.name == parts.first && parts.length > 1 && parts[1] == 'rev';
    return LibraryView(
      key,
      reversed: reversed,
      filters: {
        for (final f in allowed)
          if (filters.contains(f.name)) f,
      },
    );
  }

  String get encodeSort => reversed ? '${sort.name}:rev' : sort.name;

  Set<String> get encodeFilters => {for (final f in filters) f.name};

  /// The words of the current direction: "A to Z", "Newest First".
  String get direction => reversed ? sort.inverse : sort.natural;

  /// Different from the default: the button is tinted, so that a filtered
  /// list or one in an unusual order doesn't look like a list with something
  /// missing.
  bool isCustom(List<SortKey> options) =>
      sort != options.first || reversed || filters.isNotEmpty;

  /// Tapping an entry: if it is already the active one the direction flips,
  /// like the columns of Music; otherwise it switches to it in its natural
  /// direction.
  LibraryView pick(SortKey key) => key == sort
      ? LibraryView(sort, reversed: !reversed, filters: filters)
      : LibraryView(key, filters: filters);

  LibraryView toggle(SongFilter filter) => LibraryView(
    sort,
    reversed: reversed,
    filters: filters.contains(filter)
        ? ({...filters}..remove(filter))
        : {...filters, filter},
  );

  LibraryView get withoutFilters => LibraryView(sort, reversed: reversed);

  @override
  bool operator ==(Object other) =>
      other is LibraryView &&
      other.sort == sort &&
      other.reversed == reversed &&
      setEquals(other.filters, filters);

  @override
  int get hashCode =>
      Object.hash(sort, reversed, Object.hashAllUnordered(filters));

  @override
  String toString() => 'LibraryView($encodeSort, $encodeFilters)';
}

/// Remembers the last result until the inputs change.
///
/// Sorting 842 songs on every rebuild — and the liked page rebuilds on
/// every track change, for the color — is wasted work. The key is a record
/// of the inputs: the providers' lists are compared by identity, and a
/// provider makes a new one only when it really changes.
class Memo<T> {
  Object? _key;
  late T _value;
  bool _has = false;

  T call(Object? key, T Function() compute) {
    if (_has && key == _key) return _value;
    _value = compute();
    _key = key;
    _has = true;
    return _value;
  }
}

// --- Text comparison ---

const _fold = {
  'à': 'a',
  'á': 'a',
  'â': 'a',
  'ã': 'a',
  'ä': 'a',
  'å': 'a',
  'ā': 'a',
  'ç': 'c',
  'ć': 'c',
  'č': 'c',
  'è': 'e',
  'é': 'e',
  'ê': 'e',
  'ë': 'e',
  'ē': 'e',
  'ė': 'e',
  'ę': 'e',
  'ì': 'i',
  'í': 'i',
  'î': 'i',
  'ï': 'i',
  'ī': 'i',
  'ñ': 'n',
  'ń': 'n',
  'ò': 'o',
  'ó': 'o',
  'ô': 'o',
  'õ': 'o',
  'ö': 'o',
  'ø': 'o',
  'ō': 'o',
  'ù': 'u',
  'ú': 'u',
  'û': 'u',
  'ü': 'u',
  'ū': 'u',
  'ý': 'y',
  'ÿ': 'y',
  'š': 's',
  'ś': 's',
  'ž': 'z',
  'ź': 'z',
  'ż': 'z',
  'ł': 'l',
  'đ': 'd',
  'ß': 'ss',
  'æ': 'ae',
  'œ': 'oe',
};

/// The text as a list sorts it: case- and accent-insensitive.
///
/// Dart has no per-language collation, and a code comparison puts
/// "Écoute" after Z and "beta" after "Zeta". Stripping the accents of the
/// Latin languages is enough for the library of anyone writing in the Latin
/// alphabet; other alphabets stay in their own order, afterwards.
String foldForSort(String s) {
  final lower = s.trim().toLowerCase();
  if (lower.codeUnits.every((c) => c < 0x80)) return lower;
  final out = StringBuffer();
  for (final ch in lower.split('')) {
    out.write(_fold[ch] ?? ch);
  }
  return out.toString();
}

/// An artist name as Music sorts it: without a leading "The ".
///
/// "The Weeknd" goes under W. Only if something follows: a band called
/// "The" stays under T.
String artistSortKey(String name) {
  final f = foldForSort(name);
  return f.startsWith('the ') && f.length > 4 ? f.substring(4).trimLeft() : f;
}

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

/// "Natural" comparison of two already folded keys: "Track 2" before
/// "Track 10", like in the Finder and in Music.
int naturalCompare(String a, String b) {
  var i = 0, j = 0;
  while (i < a.length && j < b.length) {
    final ca = a.codeUnitAt(i), cb = b.codeUnitAt(j);
    if (_isDigit(ca) && _isDigit(cb)) {
      final si = i, sj = j;
      while (i < a.length && _isDigit(a.codeUnitAt(i))) {
        i++;
      }
      while (j < b.length && _isDigit(b.codeUnitAt(j))) {
        j++;
      }
      final na = a.substring(si, i).replaceFirst(RegExp(r'^0+(?=\d)'), '');
      final nb = b.substring(sj, j).replaceFirst(RegExp(r'^0+(?=\d)'), '');
      final byLen = na.length.compareTo(nb.length);
      if (byLen != 0) return byLen;
      final byDigits = na.compareTo(nb);
      if (byDigits != 0) return byDigits;
      continue;
    }
    if (ca != cb) return ca.compareTo(cb);
    i++;
    j++;
  }
  return (a.length - i).compareTo(b.length - j);
}

/// Two texts compared, case- and accent-insensitive; on a tie the original
/// spelling decides, so the order doesn't depend on the input order.
int compareText(String a, String b) {
  final byFold = naturalCompare(foldForSort(a), foldForSort(b));
  return byFold != 0 ? byFold : a.compareTo(b);
}

int compareArtists(String a, String b) {
  final byKey = naturalCompare(artistSortKey(a), artistSortKey(b));
  return byKey != 0 ? byKey : a.compareTo(b);
}

// --- The common sort ---

/// Sorts stably: [primary] decides, flipped if [reversed]; on a tie [tie]
/// decides, always in the same direction; then the starting position.
///
/// Dart's `List.sort` isn't stable, so the position enters the comparison.
/// The [missing] entries — without album, duration, year — go to the bottom
/// in both directions: at the top, when flipping the list, they would look
/// like the most important data.
List<T> _sortStable<T>(
  List<T> items, {
  required int Function(T a, T b) primary,
  required bool reversed,
  int Function(T a, T b)? tie,
  bool Function(T item)? missing,
}) {
  final indexed = [for (var i = 0; i < items.length; i++) (i, items[i])];
  int cmp((int, T) a, (int, T) b) {
    final p = primary(a.$2, b.$2);
    if (p != 0) return reversed ? -p : p;
    final t = tie?.call(a.$2, b.$2) ?? 0;
    return t != 0 ? t : a.$1.compareTo(b.$1);
  }

  if (missing == null) {
    indexed.sort(cmp);
    return [for (final (_, t) in indexed) t];
  }
  final known = [
    for (final e in indexed)
      if (!missing(e.$2)) e,
  ]..sort(cmp);
  final unknown =
      [
        for (final e in indexed)
          if (missing(e.$2)) e,
      ]..sort((a, b) {
        final t = tie?.call(a.$2, b.$2) ?? 0;
        return t != 0 ? t : a.$1.compareTo(b.$1);
      });
  return [
    for (final (_, t) in [...known, ...unknown]) t,
  ];
}

// --- Songs ---

/// A filtered, searched and sorted song collection, as the page shows it.
///
/// - [query]: "Find in…", on title, artists and album, case-insensitive.
/// - [addedAt]: the added dates for [SortKey.added]. Without them the
///   position counts: the list grows at the tail, so the last is the newest.
/// - [plays]: the play counts by id, for [SortKey.plays].
/// - [downloaded]: the downloaded ids, for [SongFilter.downloaded].
List<Track> sortTracks(
  List<Track> tracks,
  LibraryView view, {
  String query = '',
  Map<String, int> addedAt = const {},
  Map<String, int> plays = const {},
  Set<String> downloaded = const {},
}) {
  final q = foldForSort(query);
  final clean = view.filters.contains(SongFilter.clean);
  final onlyDownloaded = view.filters.contains(SongFilter.downloaded);
  final shown = [
    for (final t in tracks)
      if ((!clean || !t.isExplicit) &&
          (!onlyDownloaded || downloaded.contains(t.id)) &&
          (q.isEmpty ||
              foldForSort(
                '${t.title}\n${t.author}\n${t.albumName ?? ''}',
              ).contains(q)))
        t,
  ];

  int byTitle(Track a, Track b) => compareText(a.title, b.title);
  int byArtist(Track a, Track b) => compareArtists(a.author, b.author);
  int byAlbum(Track a, Track b) =>
      compareText(a.albumName ?? '', b.albumName ?? '');
  int then(Track a, Track b, List<int Function(Track, Track)> fs) {
    for (final f in fs) {
      final r = f(a, b);
      if (r != 0) return r;
    }
    return 0;
  }

  switch (view.sort) {
    case SortKey.added:
      final out = recentlyAdded(shown, addedAt);
      return view.reversed ? out.reversed.toList() : out;
    case SortKey.title:
      return _sortStable(
        shown,
        primary: byTitle,
        reversed: view.reversed,
        tie: (a, b) => byArtist(a, b),
      );
    case SortKey.artist:
      // Like Music: albums inside an artist, titles inside an album.
      return _sortStable(
        shown,
        primary: byArtist,
        reversed: view.reversed,
        tie: (a, b) => then(a, b, [byAlbum, byTitle]),
      );
    case SortKey.album:
      return _sortStable(
        shown,
        primary: byAlbum,
        reversed: view.reversed,
        tie: (a, b) => then(a, b, [byArtist, byTitle]),
        missing: (t) => (t.albumName ?? '').trim().isEmpty,
      );
    case SortKey.plays:
      // Most played at the top: the natural direction here is descending.
      return _sortStable(
        shown,
        primary: (a, b) => (plays[b.id] ?? 0).compareTo(plays[a.id] ?? 0),
        reversed: view.reversed,
        tie: byTitle,
      );
    case SortKey.duration:
      return _sortStable(
        shown,
        primary: (a, b) => a.duration!.compareTo(b.duration!),
        reversed: view.reversed,
        tie: byTitle,
        missing: (t) => t.duration == null,
      );
    case SortKey.playlist ||
        SortKey.updated ||
        SortKey.followed ||
        SortKey.name ||
        SortKey.year:
      // The order you built it in; the other entries aren't for songs.
      return view.reversed ? shown.reversed.toList() : shown;
  }
}

// --- Albums ---

/// The library albums. [albums] already arrives newest first, which is the
/// default order; [years] is the release year where known.
List<AlbumCard> sortAlbums(
  List<AlbumCard> albums,
  LibraryView view, {
  Map<String, int> years = const {},
}) {
  int byTitle(AlbumCard a, AlbumCard b) => compareText(a.title, b.title);
  int byArtist(AlbumCard a, AlbumCard b) =>
      compareArtists(a.subtitle, b.subtitle);

  switch (view.sort) {
    case SortKey.title:
      return _sortStable(
        albums,
        primary: byTitle,
        reversed: view.reversed,
        tie: byArtist,
      );
    case SortKey.artist:
      return _sortStable(
        albums,
        primary: byArtist,
        reversed: view.reversed,
        tie: byTitle,
      );
    case SortKey.year:
      return _sortStable(
        albums,
        primary: (a, b) => years[b.browseId]!.compareTo(years[a.browseId]!),
        reversed: view.reversed,
        // In the same year, by artist and then by title.
        tie: (a, b) {
          final r = byArtist(a, b);
          return r != 0 ? r : byTitle(a, b);
        },
        missing: (a) => years[a.browseId] == null,
      );
    case _:
      return view.reversed ? albums.reversed.toList() : albums;
  }
}

/// Whether to offer "Year": only if the year of at least half the albums is
/// known.
///
/// YouTube Music doesn't send it with the songs, and the app only knows it
/// for the albums whose date it has already looked up. A "by year" with
/// three dated albums out of seven hundred would be an order that orders
/// nothing, with a confident air.
bool yearsCoverEnough(List<AlbumCard> albums, Map<String, int> years) {
  if (albums.isEmpty) return false;
  final known = albums.where((a) => years.containsKey(a.browseId)).length;
  return known * 2 >= albums.length;
}

// --- Artists ---

/// The artists you follow. [followedAt] is when you started following them;
/// those followed before the date was recorded go at the bottom, newest
/// first, like liked songs without a date.
List<FollowedArtist> sortArtists(
  List<FollowedArtist> artists,
  LibraryView view, {
  Map<String, int> followedAt = const {},
}) {
  switch (view.sort) {
    case SortKey.followed:
      final indexed = [for (var i = 0; i < artists.length; i++) (i, artists[i])]
        ..sort((a, b) {
          final byDate = (followedAt[b.$2.browseId] ?? 0).compareTo(
            followedAt[a.$2.browseId] ?? 0,
          );
          // On a tie of date — all without one — the newest is the last
          // of the list, which grows at the tail.
          return byDate != 0 ? byDate : b.$1.compareTo(a.$1);
        });
      final out = [for (final (_, a) in indexed) a];
      return view.reversed ? out.reversed.toList() : out;
    case _:
      return _sortStable(
        artists,
        primary: (a, b) => compareArtists(a.name, b.name),
        reversed: view.reversed,
      );
  }
}

// --- Playlists ---

/// Your playlists sorted, each with its starting position: playlists are
/// addressed by position, and opening one after reordering them must open
/// the one tapped.
///
/// [ids] are the stable ids by position and [updatedAt] the last edit by
/// id; [SortKey.added] looks at the creation date.
List<(int, UserPlaylist)> sortPlaylists(
  List<UserPlaylist> playlists,
  LibraryView view, {
  List<String?> ids = const [],
  Map<String, int> updatedAt = const {},
}) {
  final indexed = [
    for (var i = 0; i < playlists.length; i++) (i, playlists[i]),
  ];
  int created((int, UserPlaylist) p) =>
      p.$2.createdAt?.millisecondsSinceEpoch ?? 0;
  int updated((int, UserPlaylist) p) {
    final id = p.$1 < ids.length ? ids[p.$1] : null;
    return (id == null ? null : updatedAt[id]) ?? created(p);
  }

  List<(int, UserPlaylist)> newestFirst(int Function((int, UserPlaylist)) at) {
    final out = _sortStable(
      indexed,
      primary: (a, b) => at(b).compareTo(at(a)),
      reversed: false,
      // Without a date, the last created is the newest: they are appended.
      tie: (a, b) => b.$1.compareTo(a.$1),
    );
    return view.reversed ? out.reversed.toList() : out;
  }

  return switch (view.sort) {
    SortKey.updated => newestFirst(updated),
    SortKey.name => _sortStable(
      indexed,
      primary: (a, b) => compareText(a.$2.name, b.$2.name),
      reversed: view.reversed,
    ),
    _ => newestFirst(created),
  };
}
