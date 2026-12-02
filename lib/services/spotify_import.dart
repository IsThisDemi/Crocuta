import 'dart:async';
import 'dart:convert';

import '../models/artist.dart';
import '../models/track.dart';
import 'spotify_api.dart';
import 'youtube_service.dart';

/// A Spotify library import: what was chosen, what has already been
/// found on YouTube Music, what has already entered Crocuta.
///
/// All the state lives in [SpotifyImportState], which is saved as it goes:
/// hundreds of YouTube Music searches take minutes, and YouTube slows down
/// anyone who asks too much (429). When the app is closed or stops on an
/// error, it resumes from where it got to: the searches done stay done.

enum SpotifySourceKind { liked, playlist, album, artist }

/// Something to import: the liked songs, a playlist, a record, an artist.
class SpotifySource {
  final SpotifySourceKind kind;

  /// The Spotify id; 'liked' for the liked songs.
  final String id;
  final String name;

  /// For records the performers, for playlists the owner.
  final String subtitle;
  final String? imageUrl;
  final int count;

  /// Spotify won't give its tracks (other people's playlists).
  final bool restricted;

  /// When it was saved, for records: their tracks go among the liked
  /// songs of that day.
  final DateTime? addedAt;

  const SpotifySource({
    required this.kind,
    required this.id,
    required this.name,
    this.subtitle = '',
    this.imageUrl,
    this.count = 0,
    this.restricted = false,
    this.addedAt,
  });

  String get key => '${kind.name}:$id';

  bool get hasTracks =>
      kind == SpotifySourceKind.liked || kind == SpotifySourceKind.playlist;

  factory SpotifySource.liked(int count) => SpotifySource(
    kind: SpotifySourceKind.liked,
    id: 'liked',
    name: 'Liked Songs',
    count: count,
  );

  factory SpotifySource.playlist(SpotifyPlaylist p, String userId) =>
      SpotifySource(
        kind: SpotifySourceKind.playlist,
        id: p.id,
        name: p.name,
        subtitle: p.ownerName,
        imageUrl: p.imageUrl,
        count: p.total,
        restricted: !p.readableBy(userId),
      );

  factory SpotifySource.album(SpotifyAlbum a) => SpotifySource(
    kind: SpotifySourceKind.album,
    id: a.id,
    name: a.name,
    subtitle: a.artists.join(', '),
    imageUrl: a.imageUrl,
    count: a.totalTracks,
    addedAt: a.addedAt,
  );

  factory SpotifySource.artist(SpotifyArtist a) => SpotifySource(
    kind: SpotifySourceKind.artist,
    id: a.id,
    name: a.name,
    imageUrl: a.imageUrl,
  );

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'id': id,
    'name': name,
    if (subtitle.isNotEmpty) 'sub': subtitle,
    if (imageUrl != null) 'img': imageUrl,
    'count': count,
    if (restricted) 'restricted': true,
    if (addedAt != null) 'added': addedAt!.millisecondsSinceEpoch,
  };

  factory SpotifySource.fromJson(Map<String, dynamic> j) => SpotifySource(
    kind: SpotifySourceKind.values.byName(j['kind'] as String),
    id: j['id'] as String,
    name: j['name'] as String,
    subtitle: (j['sub'] as String?) ?? '',
    imageUrl: j['img'] as String?,
    count: (j['count'] as int?) ?? 0,
    restricted: j['restricted'] == true,
    addedAt: j['added'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(j['added'] as int),
  );
}

/// The record found on YouTube Music, with its tracks.
typedef AlbumMatch = ({String browseId, String title, List<Track> tracks});

/// The artist found, with the releases they already have: following them
/// marks those as seen, as the "Follow" button does (see
/// FollowsController.follow).
typedef ArtistMatch = ({
  String browseId,
  String name,
  String? thumbnailUrl,
  List<String> releases,
});

/// The state of an import, what gets saved.
class SpotifyImportState {
  final List<SpotifySource> sources;

  /// Spotify's tracks, per collection (liked songs and playlists), in their
  /// order. A collection is here once it has been read completely.
  final Map<String, List<SpotifyTrack>> tracks;

  /// The collections Spotify refused to give, with the reason.
  final Map<String, String> unreadable;

  /// For each Spotify track ([SpotifyTrack.key]) the YouTube Music track,
  /// or null if it was searched and isn't there. Missing ones are to be searched.
  final Map<String, Track?> songs;

  /// The tracks picked by hand after the automatic search hadn't found
  /// them: a new "retry" must not put them back in question.
  final Set<String> manual;

  /// Records and artists found (null: not found), by [SpotifySource.key].
  final Map<String, AlbumMatch?> albums;
  final Map<String, ArtistMatch?> artists;

  /// What has already entered Crocuta, per collection: the track keys (or
  /// 'all' for records and artists). Applying twice must not double anything,
  /// nor put back a liked song removed in the meantime.
  final Map<String, Set<String>> applied;

  /// The Crocuta playlist created for each Spotify playlist.
  final Map<String, String> playlistIds;

  final int startedAt;

  SpotifyImportState({
    required this.sources,
    Map<String, List<SpotifyTrack>>? tracks,
    Map<String, String>? unreadable,
    Map<String, Track?>? songs,
    Set<String>? manual,
    Map<String, AlbumMatch?>? albums,
    Map<String, ArtistMatch?>? artists,
    Map<String, Set<String>>? applied,
    Map<String, String>? playlistIds,
    required this.startedAt,
  }) : tracks = tracks ?? {},
       unreadable = unreadable ?? {},
       songs = songs ?? {},
       manual = manual ?? {},
       albums = albums ?? {},
       artists = artists ?? {},
       applied = applied ?? {},
       playlistIds = playlistIds ?? {};

  /// The tracks to search, only once even if they are in several
  /// collections, in the order they appear.
  List<SpotifyTrack> get pendingSongs {
    final seen = <String>{};
    return [
      for (final s in sources)
        for (final t in tracks[s.key] ?? const <SpotifyTrack>[])
          if (!songs.containsKey(t.key) && seen.add(t.key)) t,
    ];
  }

  /// All the distinct tracks of the collections read.
  int get totalSongs => {
    for (final s in sources)
      for (final t in tracks[s.key] ?? const <SpotifyTrack>[]) t.key,
  }.length;

  int get foundSongs => songs.values.where((t) => t != null).length;

  /// The tracks searched and not found, each with the collections it is in.
  List<({SpotifyTrack track, List<String> sources})> get missing {
    final where = <String, List<String>>{};
    final byKey = <String, SpotifyTrack>{};
    for (final s in sources) {
      for (final t in tracks[s.key] ?? const <SpotifyTrack>[]) {
        if (!songs.containsKey(t.key) || songs[t.key] != null) continue;
        byKey.putIfAbsent(t.key, () => t);
        final list = where.putIfAbsent(t.key, () => []);
        if (!list.contains(s.name)) list.add(s.name);
      }
    }
    return [
      for (final e in byKey.entries) (track: e.value, sources: where[e.key]!),
    ];
  }

  List<SpotifySource> get missingAlbums => [
    for (final s in sources)
      if (s.kind == SpotifySourceKind.album &&
          albums.containsKey(s.key) &&
          albums[s.key] == null)
        s,
  ];

  List<SpotifySource> get missingArtists => [
    for (final s in sources)
      if (s.kind == SpotifySourceKind.artist &&
          artists.containsKey(s.key) &&
          artists[s.key] == null)
        s,
  ];

  /// Every collection read, every track searched, everything applied.
  bool get finished {
    for (final s in sources) {
      switch (s.kind) {
        case SpotifySourceKind.liked || SpotifySourceKind.playlist:
          if (unreadable.containsKey(s.key)) continue;
          final list = tracks[s.key];
          if (list == null) return false;
          final done = applied[s.key] ?? const {};
          for (final t in list) {
            if (!songs.containsKey(t.key)) return false;
            if (songs[t.key] != null && !done.contains(t.key)) return false;
          }
          // A playlist that is empty (or entirely not found) counts as done only
          // after it has been created.
          if (s.kind == SpotifySourceKind.playlist &&
              !playlistIds.containsKey(s.key) &&
              list.any((t) => songs[t.key] != null)) {
            return false;
          }
        case SpotifySourceKind.album:
          if (!albums.containsKey(s.key)) return false;
          if (albums[s.key] != null && !(applied[s.key]?.isNotEmpty ?? false)) {
            return false;
          }
        case SpotifySourceKind.artist:
          if (!artists.containsKey(s.key)) return false;
          if (artists[s.key] != null &&
              !(applied[s.key]?.isNotEmpty ?? false)) {
            return false;
          }
      }
    }
    return true;
  }

  /// Puts back in the queue what had not been found, to retry: the tracks
  /// (except those picked by hand), the records, the artists, the collections
  /// that Spotify had refused.
  void forgetMissing() {
    songs.removeWhere((k, v) => v == null && !manual.contains(k));
    albums.removeWhere((_, v) => v == null);
    artists.removeWhere((_, v) => v == null);
    for (final k in unreadable.keys) {
      tracks.remove(k);
    }
    unreadable.clear();
  }

  Map<String, dynamic> toJson() => {
    'v': 1,
    'started': startedAt,
    'sources': [for (final s in sources) s.toJson()],
    'tracks': {
      for (final e in tracks.entries)
        e.key: [for (final t in e.value) t.toJson()],
    },
    'unreadable': unreadable,
    'songs': {for (final e in songs.entries) e.key: e.value?.toJson()},
    'manual': manual.toList(),
    'albums': {
      for (final e in albums.entries)
        e.key: e.value == null
            ? null
            : {
                'id': e.value!.browseId,
                'title': e.value!.title,
                'tracks': [for (final t in e.value!.tracks) t.toJson()],
              },
    },
    'artists': {
      for (final e in artists.entries)
        e.key: e.value == null
            ? null
            : {
                'id': e.value!.browseId,
                'name': e.value!.name,
                'thumb': e.value!.thumbnailUrl,
                'releases': e.value!.releases,
              },
    },
    'applied': {for (final e in applied.entries) e.key: e.value.toList()},
    'playlists': playlistIds,
  };

  String encode() => jsonEncode(toJson());

  static SpotifyImportState? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return SpotifyImportState.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      // An unreadable state (a future version, a truncated file) must not
      // block the page: start over.
      return null;
    }
  }

  factory SpotifyImportState.fromJson(Map<String, dynamic> j) {
    Map<String, dynamic> m(Object? o) =>
        o is Map ? o.cast<String, dynamic>() : <String, dynamic>{};
    Track? track(Object? o) =>
        o is Map ? Track.fromJson(o.cast<String, dynamic>()) : null;
    return SpotifyImportState(
      startedAt: j['started'] as int? ?? 0,
      sources: [
        for (final s in j['sources'] as List? ?? const [])
          SpotifySource.fromJson(m(s)),
      ],
      tracks: {
        for (final e in m(j['tracks']).entries)
          e.key: [for (final t in e.value as List) SpotifyTrack.fromJson(m(t))],
      },
      unreadable: m(j['unreadable']).cast<String, String>(),
      songs: {for (final e in m(j['songs']).entries) e.key: track(e.value)},
      manual: {for (final k in j['manual'] as List? ?? const []) k as String},
      albums: {
        for (final e in m(j['albums']).entries)
          e.key: e.value == null
              ? null
              : (
                  browseId: m(e.value)['id'] as String,
                  title: m(e.value)['title'] as String? ?? '',
                  tracks: [
                    for (final t in m(e.value)['tracks'] as List? ?? const [])
                      track(t)!,
                  ],
                ),
      },
      artists: {
        for (final e in m(j['artists']).entries)
          e.key: e.value == null
              ? null
              : (
                  browseId: m(e.value)['id'] as String,
                  name: m(e.value)['name'] as String? ?? '',
                  thumbnailUrl: m(e.value)['thumb'] as String?,
                  releases: [
                    for (final r in m(e.value)['releases'] as List? ?? const [])
                      r as String,
                  ],
                ),
      },
      applied: {
        for (final e in m(j['applied']).entries)
          e.key: {for (final k in e.value as List) k as String},
      },
      playlistIds: m(j['playlists']).cast<String, String>(),
    );
  }
}

// ---------------------------------------------------------------------------
// From Spotify to YouTube Music
// ---------------------------------------------------------------------------

/// The Spotify title without the catalogue additions that YouTube Music
/// usually doesn't have: "Song - Remastered 2011", "Song - 2015 Remaster",
/// "Song - Radio Edit", "Song - Mono". "- Live", "- Remix", "- Acoustic"
/// stay: those are a different thing to listen to.
String spotifyPlainTitle(String title) => title
    .replaceAll(
      RegExp(
        r'\s+-\s+(?:(?:\d{4}\s+)?remaster(?:ed)?(?:\s+\d{4})?(?:\s+version)?'
        r'|radio edit|single version|album version|mono(?:\s+version)?'
        r'|stereo(?:\s+version)?|original mix)\s*$',
        caseSensitive: false,
      ),
      '',
    )
    .replaceAll(
      RegExp(
        r'\s*[\(\[]\s*(?:\d{4}\s+)?remaster(?:ed)?(?:\s+\d{4})?(?:\s+version)?\s*[\)\]]',
        caseSensitive: false,
      ),
      '',
    )
    .trim();

/// The searches to run for a track, in order: with the first performer,
/// then with all of them (on YouTube Music a two-name track is sometimes
/// filed under the second). The same ones for the Apple Music import.
List<String> spotifySongQueries(SpotifyTrack t) {
  final title = YouTubeService.stripFeaturing(spotifyPlainTitle(t.name));
  final first = t.artists.isEmpty ? '' : t.artists.first;
  return [
    '$first $title'.trim(),
    if (t.artists.length > 1) '${t.artists.join(' ')} $title'.trim(),
  ];
}

/// Which of the results of a "Songs" search is the Spotify track.
///
/// The comparison is [YouTubeService.pickCatalogSong] (title without guests
/// or editions, first performer, duration within ten seconds), tried with
/// the title as is and then without "Remastered" and similar.
String? pickSpotifyMatch(SpotifyTrack t, List<Track> results) {
  final candidates = [
    for (final r in results)
      (
        candidate: (id: r.id, title: r.title, artists: r.author),
        duration: r.duration,
      ),
  ];
  final titles = {t.name, spotifyPlainTitle(t.name)};
  for (final title in titles) {
    final id = YouTubeService.pickCatalogSong(
      title,
      t.artist,
      t.duration,
      candidates,
    );
    if (id != null) return id;
  }
  return null;
}

String _plain(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

/// The title of a record without the edition: "(Deluxe Edition)",
/// "[Remastered 2009]", "- Expanded Edition". The same record on YouTube
/// Music often has a different edition from the one saved on Spotify.
String albumTitleKey(String title) => _plain(
  title
      .replaceAll(
        RegExp(
          r'\s*[\(\[][^\)\]]*\b(deluxe|edition|remaster(ed)?|expanded|anniversary|version|bonus)\b[^\)\]]*[\)\]]',
          caseSensitive: false,
        ),
        '',
      )
      .replaceAll(
        RegExp(
          r'\s+-\s+.*\b(deluxe|edition|remaster(ed)?|expanded|anniversary|version)\b.*$',
          caseSensitive: false,
        ),
        '',
      ),
);

/// Which card of a search is the Spotify record: same title (first exact,
/// then without edition) and the first performer in the subtitle
/// ("Album • Tame Impala • 2015").
String? pickAlbumMatch(SpotifySource album, List<AlbumCard> cards) {
  final who = _plain(
    YouTubeService.primaryArtist(album.subtitle.split(',').first),
  );
  bool byArtist(AlbumCard c) => who.isEmpty || _plain(c.subtitle).contains(who);
  for (final key in [_plain(album.name), albumTitleKey(album.name)]) {
    if (key.isEmpty) continue;
    for (final c in cards) {
      if (!byArtist(c)) continue;
      if (_plain(c.title) == key || albumTitleKey(c.title) == key) {
        return c.browseId;
      }
    }
  }
  return null;
}

/// Which card is the artist: the same name, up to case and marks.
/// "MARINA" and "Marina" yes, "Marina and the Diamonds" no: for a wrong
/// artist followed forever, better to say not found.
String? pickArtistMatch(String name, List<AlbumCard> cards) {
  final key = _plain(name);
  if (key.isEmpty) return null;
  for (final c in cards) {
    if (_plain(c.title) == key) return c.browseId;
  }
  return null;
}

/// Where to search. An interface so the import can be tested offline.
abstract class SpotifyCatalog {
  Future<Track?> findSong(SpotifyTrack track);
  Future<AlbumMatch?> findAlbum(SpotifySource album);
  Future<ArtistMatch?> findArtist(SpotifySource artist);
}

/// The real catalogue: YouTube Music.
class YouTubeSpotifyCatalog implements SpotifyCatalog {
  final YouTubeService yt;

  YouTubeSpotifyCatalog(this.yt);

  @override
  Future<Track?> findSong(SpotifyTrack track) async {
    for (final query in spotifySongQueries(track)) {
      final results = await yt.searchSongs(query);
      final id = pickSpotifyMatch(track, results);
      if (id != null) return results.firstWhere((r) => r.id == id);
    }
    return null;
  }

  @override
  Future<AlbumMatch?> findAlbum(SpotifySource album) async {
    final artist = YouTubeService.primaryArtist(
      album.subtitle.split(',').first,
    );
    final found = await yt.search('$artist ${album.name}'.trim());
    final id = pickAlbumMatch(album, [
      ...found.albums,
      // The first result, when it is a record, YouTube Music puts in a
      // separate card, which the search counts among the artists.
      for (final a in found.artists)
        if (a.browseId.startsWith('MPRE'))
          AlbumCard(
            browseId: a.browseId,
            title: a.title,
            subtitle: artist,
            thumbnailUrl: a.thumbnailUrl,
          ),
    ]);
    if (id == null) return null;
    final page = await yt.getAlbumPage(id);
    if (page.tracks.isEmpty) return null;
    return (
      browseId: id,
      title: page.title,
      // The tracks of a record's page don't know which record they belong to:
      // without the id the record wouldn't appear among the library's albums.
      tracks: [
        for (final t in page.tracks)
          t.albumId == null
              ? t.copyWith(albumId: id, albumName: page.title)
              : t,
      ],
    );
  }

  @override
  Future<ArtistMatch?> findArtist(SpotifySource artist) async {
    final found = await yt.search(artist.name);
    final id = pickArtistMatch(artist.name, found.artists);
    if (id == null) return null;
    final page = await yt.getArtistPage(id);
    return (
      browseId: id,
      name: page.name.isEmpty ? artist.name : page.name,
      thumbnailUrl: page.thumbnailUrl,
      releases: [
        for (final a in [...page.albums, ...page.singles]) a.browseId,
      ],
    );
  }
}

/// Where the things found end up: the Crocuta library.
abstract class SpotifyLibrarySink {
  /// Adds to the liked songs, from the most recent.
  Future<void> addLiked(List<Track> newestFirst);

  /// Creates a playlist and returns its id.
  Future<String> createPlaylist(String name, List<Track> tracks);

  /// Puts into playlist [id] the [fresh] tracks of [ordered], each after
  /// the one that precedes it on Spotify. False if the playlist is gone.
  Future<bool> addToPlaylist(String id, List<Track> ordered, Set<String> fresh);

  Future<void> follow(ArtistMatch artist);
}

/// The [fresh] tracks of [ordered] inserted into [current], each right
/// after the track that precedes it in [ordered] and that is in [current],
/// so a track found on the second attempt goes back to its place, and those
/// added, removed or moved by hand in the meantime stay as they are.
List<Track> mergeIntoPlaylist(
  List<Track> current,
  List<Track> ordered,
  Set<String> fresh,
) {
  final out = [...current];
  for (var i = 0; i < ordered.length; i++) {
    final t = ordered[i];
    if (!fresh.contains(t.id) || out.any((o) => o.id == t.id)) continue;
    var at = 0;
    for (var j = i - 1; j >= 0; j--) {
      final prev = out.indexWhere((o) => o.id == ordered[j].id);
      if (prev >= 0) {
        at = prev + 1;
        break;
      }
    }
    out.insert(at, t);
  }
  return out;
}

// ---------------------------------------------------------------------------
// The work
// ---------------------------------------------------------------------------

enum SpotifyImportPhase { reading, matching, albums, artists, saving, done }

class SpotifyImportProgress {
  final SpotifyImportPhase phase;
  final int done;
  final int total;

  /// What is being done: "Hope — XXXTENTACION", "Reading Liked Songs".
  final String current;

  /// When YouTube asked to slow down: until when to wait.
  final DateTime? waitingUntil;

  const SpotifyImportProgress({
    required this.phase,
    this.done = 0,
    this.total = 0,
    this.current = '',
    this.waitingUntil,
  });
}

/// YouTube Music said enough (429) too many times in a row: stop and
/// resume later, with the state saved.
class SpotifyRateLimited implements Exception {
  const SpotifyRateLimited();

  @override
  String toString() =>
      'YouTube Music is limiting searches. The import is saved: resume it '
      'in a few minutes.';
}

bool _isRateLimit(Object e) =>
    e.toString().contains('429') ||
    e.toString().toLowerCase().contains('too many requests');

/// Does the import, in steps that can be interrupted and resumed.
class SpotifyImporter {
  final SpotifyCatalog catalog;
  final SpotifyLibrarySink sink;

  /// Reads the tracks of a collection from Spotify.
  final Future<List<SpotifyTrack>> Function(SpotifySource source) readTracks;

  /// Saves the state. Called often: after every collection read, every few
  /// tracks searched, everything applied.
  final Future<void> Function(SpotifyImportState state) save;
  final Future<void> Function(Duration) sleep;

  /// Parallel searches: few, to avoid being slowed down by YouTube.
  final int concurrency;

  /// The pause between one search and the next of each worker.
  final Duration pause;

  /// The waits after a 429, one per attempt: when they run out, stop.
  final List<Duration> backoff;

  final DateTime Function() now;

  SpotifyImporter({
    required this.catalog,
    required this.sink,
    required this.readTracks,
    required this.save,
    Future<void> Function(Duration)? sleep,
    this.concurrency = 2,
    this.pause = const Duration(milliseconds: 350),
    this.backoff = const [
      Duration(seconds: 10),
      Duration(seconds: 30),
      Duration(seconds: 60),
      Duration(seconds: 120),
    ],
    DateTime Function()? now,
  }) : sleep = sleep ?? Future<void>.delayed,
       now = now ?? DateTime.now;

  /// Carries [state] forward as far as possible. Returns when it is done or
  /// when [cancelled] says to stop; throws [SpotifyRateLimited] if YouTube
  /// keeps refusing, other errors if Spotify doesn't answer. In every case
  /// the state is saved.
  Future<void> run(
    SpotifyImportState state, {
    required void Function(SpotifyImportProgress) onProgress,
    bool Function()? cancelled,
  }) async {
    bool stop() => cancelled?.call() ?? false;
    try {
      await _read(state, onProgress, stop);
      if (stop()) return;
      await _matchSongs(state, onProgress, stop);
      if (stop()) return;
      await _matchAlbums(state, onProgress, stop);
      if (stop()) return;
      await _matchArtists(state, onProgress, stop);
      if (stop()) return;
      onProgress(const SpotifyImportProgress(phase: SpotifyImportPhase.saving));
      await apply(state);
      onProgress(const SpotifyImportProgress(phase: SpotifyImportPhase.done));
    } finally {
      await save(state);
    }
  }

  Future<void> _read(
    SpotifyImportState state,
    void Function(SpotifyImportProgress) onProgress,
    bool Function() stop,
  ) async {
    final todo = [
      for (final s in state.sources)
        if (s.hasTracks &&
            !state.tracks.containsKey(s.key) &&
            !state.unreadable.containsKey(s.key))
          s,
    ];
    for (var i = 0; i < todo.length; i++) {
      if (stop()) return;
      final s = todo[i];
      onProgress(
        SpotifyImportProgress(
          phase: SpotifyImportPhase.reading,
          done: i,
          total: todo.length,
          current: s.name,
        ),
      );
      try {
        state.tracks[s.key] = await readTracks(s);
      } on SpotifyApiException catch (e) {
        if (!e.forbidden) rethrow;
        // Someone else's playlist: Spotify won't give it, the rest goes on.
        state.unreadable[s.key] =
            'Spotify only shares the songs of playlists you own or '
            'collaborate on.';
      }
      await save(state);
    }
  }

  /// One search, with the waits after a 429. Other errors (network) are
  /// retried twice; then the track stays to be searched, on the next round.
  Future<T?> _patiently<T>(
    Future<T> Function() call,
    void Function(DateTime until) onWait,
  ) async {
    var limited = 0;
    var failed = 0;
    while (true) {
      try {
        return await call();
      } catch (e) {
        if (_isRateLimit(e)) {
          if (limited >= backoff.length) throw const SpotifyRateLimited();
          final wait = backoff[limited++];
          onWait(now().add(wait));
          await sleep(wait);
        } else {
          if (++failed > 2) return null;
          await sleep(Duration(seconds: 2 * failed));
        }
      }
    }
  }

  Future<void> _matchSongs(
    SpotifyImportState state,
    void Function(SpotifyImportProgress) onProgress,
    bool Function() stop,
  ) async {
    final todo = state.pendingSongs;
    if (todo.isEmpty) return;
    final total = state.totalSongs;
    var next = 0;
    var unsaved = 0;
    String current = '';
    DateTime? waiting;

    void report() => onProgress(
      SpotifyImportProgress(
        phase: SpotifyImportPhase.matching,
        done: state.songs.length,
        total: total,
        current: current,
        waitingUntil: waiting,
      ),
    );

    // The first error that must stop everyone: a worker that sees it
    // records it and the others stop taking tracks.
    Object? fatal;

    Future<void> worker() async {
      while (fatal == null && !stop() && next < todo.length) {
        final t = todo[next++];
        current = '${t.name} — ${t.artist}';
        report();
        bool searched = false;
        Track? found;
        try {
          found = await _patiently<Track?>(
            () async {
              final r = await catalog.findSong(t);
              searched = true;
              return r;
            },
            (until) {
              waiting = until;
              report();
            },
          );
        } catch (e) {
          fatal ??= e;
          return;
        }
        waiting = null;
        // Repeated network error: not recorded, it will be retried.
        if (searched) {
          state.songs[t.key] = found;
          if (++unsaved >= 10) {
            unsaved = 0;
            await save(state);
          }
        }
        report();
        await sleep(pause);
      }
    }

    await Future.wait([for (var i = 0; i < concurrency; i++) worker()]);
    await save(state);
    if (fatal != null) throw fatal!;
  }

  Future<void> _matchAlbums(
    SpotifyImportState state,
    void Function(SpotifyImportProgress) onProgress,
    bool Function() stop,
  ) async {
    final todo = [
      for (final s in state.sources)
        if (s.kind == SpotifySourceKind.album &&
            !state.albums.containsKey(s.key))
          s,
    ];
    for (var i = 0; i < todo.length; i++) {
      if (stop()) return;
      final s = todo[i];
      onProgress(
        SpotifyImportProgress(
          phase: SpotifyImportPhase.albums,
          done: i,
          total: todo.length,
          current: '${s.name} — ${s.subtitle}',
        ),
      );
      var searched = false;
      final found = await _patiently<AlbumMatch?>(() async {
        final r = await catalog.findAlbum(s);
        searched = true;
        return r;
      }, (_) {});
      if (searched) state.albums[s.key] = found;
      await save(state);
      await sleep(pause);
    }
  }

  Future<void> _matchArtists(
    SpotifyImportState state,
    void Function(SpotifyImportProgress) onProgress,
    bool Function() stop,
  ) async {
    final todo = [
      for (final s in state.sources)
        if (s.kind == SpotifySourceKind.artist &&
            !state.artists.containsKey(s.key))
          s,
    ];
    for (var i = 0; i < todo.length; i++) {
      if (stop()) return;
      final s = todo[i];
      onProgress(
        SpotifyImportProgress(
          phase: SpotifyImportPhase.artists,
          done: i,
          total: todo.length,
          current: s.name,
        ),
      );
      var searched = false;
      final found = await _patiently<ArtistMatch?>(() async {
        final r = await catalog.findArtist(s);
        searched = true;
        return r;
      }, (_) {});
      if (searched) state.artists[s.key] = found;
      await save(state);
      await sleep(pause);
    }
  }

  /// Puts into Crocuta what has been found and hasn't entered yet.
  ///
  /// The liked songs and the tracks of records in one go, ordered by Spotify
  /// date: a record saved in March sits among the March liked songs, not at
  /// the bottom of all of them. Then the playlists, then the artists.
  Future<void> apply(SpotifyImportState state) async {
    final liked = <({DateTime at, int order, Track track})>[];
    final likedKeys = <String, Set<String>>{};
    var order = 0;
    for (final s in state.sources) {
      final done = state.applied[s.key] ?? const <String>{};
      if (s.kind == SpotifySourceKind.liked) {
        for (final t in state.tracks[s.key] ?? const <SpotifyTrack>[]) {
          final y = state.songs[t.key];
          if (y == null || done.contains(t.key)) continue;
          liked.add((
            at: t.addedAt ?? DateTime(1970),
            order: order++,
            track: y,
          ));
          likedKeys.putIfAbsent(s.key, () => {}).add(t.key);
        }
      } else if (s.kind == SpotifySourceKind.album) {
        final a = state.albums[s.key];
        if (a == null || done.isNotEmpty) continue;
        final at = s.addedAt ?? DateTime(1970);
        for (final t in a.tracks) {
          liked.add((at: at, order: order++, track: t));
        }
        likedKeys.putIfAbsent(s.key, () => {}).add('all');
      }
    }
    if (liked.isNotEmpty) {
      liked.sort((a, b) {
        final c = b.at.compareTo(a.at);
        return c != 0 ? c : a.order.compareTo(b.order);
      });
      await sink.addLiked([for (final l in liked) l.track]);
      for (final e in likedKeys.entries) {
        state.applied.putIfAbsent(e.key, () => {}).addAll(e.value);
      }
      await save(state);
    }

    for (final s in state.sources) {
      if (s.kind != SpotifySourceKind.playlist) continue;
      final list = state.tracks[s.key];
      if (list == null) continue;
      final done = state.applied.putIfAbsent(s.key, () => {});
      // In Spotify's order, once only: a playlist can have the same track
      // twice, Crocuta's can't.
      final ordered = <Track>[];
      final keysOf = <String, String>{};
      for (final t in list) {
        final y = state.songs[t.key];
        if (y == null || keysOf.containsKey(y.id)) continue;
        keysOf[y.id] = t.key;
        ordered.add(y);
      }
      final fresh = {
        for (final t in list)
          if (state.songs[t.key] case final y? when !done.contains(t.key)) y.id,
      };
      if (fresh.isEmpty && state.playlistIds.containsKey(s.key)) continue;
      if (ordered.isEmpty) continue;
      final id = state.playlistIds[s.key];
      if (id == null) {
        state.playlistIds[s.key] = await sink.createPlaylist(s.name, ordered);
      } else {
        // Removed by hand after the import: don't recreate it.
        await sink.addToPlaylist(id, ordered, fresh);
      }
      done.addAll([
        for (final t in list)
          if (state.songs[t.key] != null) t.key,
      ]);
      await save(state);
    }

    for (final s in state.sources) {
      if (s.kind != SpotifySourceKind.artist) continue;
      final a = state.artists[s.key];
      final done = state.applied[s.key] ?? const <String>{};
      if (a == null || done.isNotEmpty) continue;
      await sink.follow(a);
      state.applied.putIfAbsent(s.key, () => {}).add('all');
      await save(state);
    }
  }
}
