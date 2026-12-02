import 'dart:io' show Platform;

import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';

import '../models/track.dart';
import 'listen_cap.dart';

/// Persists favorites and the last queue to disk via Hive.
class StorageService {
  static const _favoritesBoxName = 'favorites';
  static const _stateBoxName = 'state';
  static const _durationsBoxName = 'durations';
  static const _recentBoxName = 'recent';
  static const _historyBoxName = 'history';
  static const _statsBoxName = 'stats';
  static const _playlistsBoxName = 'playlists';
  static const _audioIdsBoxName = 'audio_ids';
  static const _songVersionsBoxName = 'song_versions';
  static const _playLogBoxName = 'play_log';
  static const _statTracksBoxName = 'stat_tracks';
  static const _loudnessBoxName = 'loudness';
  static const _beatsBoxName = 'beats';
  static const _lyricsBoxName = 'lyrics';
  static const _mixesBoxName = 'mixes';

  late final Box _favoritesBox;
  late final Box _stateBox;
  late final Box _durationsBox;
  late final Box _recentBox;
  late final Box _historyBox;
  late final Box _statsBox;
  late final Box _playlistsBox;
  late final Box _audioIdsBox;
  late final Box _songVersionsBox;
  late final Box _playLogBox;
  late final Box _statTracksBox;
  late final Box _loudnessBox;
  late final Box _mixesBox;
  late final Box _beatsBox;
  late final Box _lyricsBox;

  /// [path] opens the boxes in a specific directory instead of the app's
  /// support directory. Only tests pass it: `Hive.initFlutter` goes through
  /// path_provider, which needs a live platform channel.
  Future<void> init({String? path}) async {
    if (path != null) {
      Hive.init(path);
    } else if (Platform.isLinux) {
      // On Linux, in the app data (~/.local/share/dev.riccardo.crocuta),
      // not in Documents: xdg-user-dirs provides the Documents folder, which
      // many systems don't have, and without it the app wouldn't start.
      Hive.init((await getApplicationSupportDirectory()).path);
    } else {
      await Hive.initFlutter();
    }
    _favoritesBox = await Hive.openBox(_favoritesBoxName);
    _stateBox = await Hive.openBox(_stateBoxName);
    _durationsBox = await Hive.openBox(_durationsBoxName);
    _recentBox = await Hive.openBox(_recentBoxName);
    _historyBox = await Hive.openBox(_historyBoxName);
    _statsBox = await Hive.openBox(_statsBoxName);
    _playlistsBox = await Hive.openBox(_playlistsBoxName);
    _audioIdsBox = await Hive.openBox(_audioIdsBoxName);
    _songVersionsBox = await Hive.openBox(_songVersionsBoxName);
    _playLogBox = await Hive.openBox(_playLogBoxName);
    _statTracksBox = await Hive.openBox(_statTracksBoxName);
    _loudnessBox = await Hive.openBox(_loudnessBoxName);
    _mixesBox = await Hive.openBox(_mixesBoxName);
    _beatsBox = await Hive.openBox(_beatsBoxName);
    _lyricsBox = await Hive.openBox(_lyricsBoxName);
    await _prepareForSync();
    await _capListens();
  }

  /// Gives an id and a date to entries saved before they existed.
  ///
  /// Without it, the first sync would see a whole library with no dates
  /// and couldn't tell which of two devices is more recent. It uses the
  /// instant the file was first written, not "now": two devices migrating
  /// at different times would otherwise each credit the other with the
  /// newer version.
  Future<void> _prepareForSync() async {
    if (_stateBox.get('sync_ready') == true) return;

    // Playlists used to be addressed by position: a stable id is needed
    // because two devices can reorder them.
    final pls = playlists;
    var touched = false;
    for (final pl in pls) {
      if (pl['id'] != null) continue;
      final created = pl['createdAt'] as int? ?? 0;
      final name = (pl['name'] as String?) ?? '';
      pl['id'] =
          'pl_${created}_${name.hashCode.toUnsigned(16).toRadixString(16)}';
      touched = true;
    }
    if (touched) await savePlaylists(pls);

    final plMarks = marks('pl');
    for (final pl in pls) {
      final id = pl['id'] as String;
      plMarks.putIfAbsent(id, () => pl['createdAt'] as int? ?? 0);
    }
    await setMarks('pl', plMarks);

    // Favorites never had a date: we set zero, so an entry dated on
    // another device wins, which is the right behavior — that device is
    // the only one of the two that knows when it was born.
    final favMarks = marks('fav');
    for (final t in favorites) {
      favMarks.putIfAbsent(t.id, () => 0);
    }
    await setMarks('fav', favMarks);

    final recMarks = marks('recent');
    for (final t in recentlyPlayed) {
      recMarks.putIfAbsent(t.id, () => 0);
    }
    await setMarks('recent', recMarks);

    await _stateBox.put('sync_ready', true);
  }

  // --- Bulk replacements, used by sync ---
  //
  // They write without touching stamps and tombstones: the merge sets
  // those separately, and going through `addFavorite` here would put the
  // current date back on every entry, erasing exactly the information
  // needed to decide who is right between two devices.

  Future<void> replaceFavorites(List<Track> tracks) =>
      _favoritesBox.put('tracks', tracks.map((t) => t.toJson()).toList());

  Future<void> replaceRecentlyPlayed(List<Track> tracks) =>
      _recentBox.put('tracks', tracks.map((t) => t.toJson()).toList());

  Future<void> replaceAllPlayStats(Map<String, dynamic> stats) =>
      _statsBox.put('plays', stats);

  // --- Sync metadata ---
  //
  // Kept apart and not inside the tracks: when you added a favorite is
  // a fact about your library, not about the track, and putting it in
  // `Track` would make it travel where it isn't needed.
  //
  // Deletions are recorded instead of vanishing: without that, the device
  // that fell behind would send back what you removed on the other one,
  // and the deleted favorite would come back on its own. It's the part
  // people forget when writing a sync, and the one that gets noticed.

  static const _marks = 'sync_marks';
  static const _graves = 'sync_graves';

  Map<String, int> _bucket(String key, String kind) {
    final raw = _stateBox.get(key, defaultValue: <dynamic, dynamic>{}) as Map;
    final all = Map<String, dynamic>.from(raw);
    return Map<String, int>.from(
      Map<String, dynamic>.from((all[kind] as Map?) ?? {}),
    );
  }

  Future<void> _putBucket(String key, String kind, Map<String, int> v) async {
    final raw = _stateBox.get(key, defaultValue: <dynamic, dynamic>{}) as Map;
    final all = Map<String, dynamic>.from(raw);
    all[kind] = v;
    await _stateBox.put(key, all);
  }

  /// When each entry was added or modified on this device.
  Map<String, int> marks(String kind) => _bucket(_marks, kind);

  /// When each entry was deleted.
  Map<String, int> graves(String kind) => _bucket(_graves, kind);

  Future<void> mark(String kind, String id, [int? at]) async {
    final m = marks(kind)..[id] = at ?? DateTime.now().millisecondsSinceEpoch;
    final g = graves(kind)..remove(id);
    await _putBucket(_marks, kind, m);
    await _putBucket(_graves, kind, g);
  }

  Future<void> bury(String kind, String id, [int? at]) async {
    final g = graves(kind)..[id] = at ?? DateTime.now().millisecondsSinceEpoch;
    final m = marks(kind)..remove(id);
    await _putBucket(_graves, kind, g);
    await _putBucket(_marks, kind, m);
  }

  Future<void> setMarks(String kind, Map<String, int> v) =>
      _putBucket(_marks, kind, v);

  Future<void> setGraves(String kind, Map<String, int> v) =>
      _putBucket(_graves, kind, v);

  /// When the last successful sync happened.
  DateTime? get lastSync {
    final ms = _stateBox.get('last_sync') as int?;
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> setLastSync(DateTime when) =>
      _stateBox.put('last_sync', when.millisecondsSinceEpoch);

  /// Sync address and secret, chosen in Settings. `null` if they were
  /// never written: empty instead if sync was turned off on purpose.
  String? get syncUrl => _stateBox.get('sync_url') as String?;
  String? get syncSecret => _stateBox.get('sync_secret') as String?;

  Future<void> setSyncConfig(String url, String secret) async {
    await _stateBox.put('sync_url', url);
    await _stateBox.put('sync_secret', secret);
  }

  /// Updates the saved copies of tracks just seen again from the network.
  ///
  /// Favorites, playlists and recents keep a copy taken the day you saved
  /// them. Keeping only the id would make the library depend on the
  /// network — five favorites, five requests to open it, and nothing
  /// offline — so the copy stays, but stops being the truth: every time
  /// that track passes through a search, an album or the radio, the copy
  /// is realigned. No extra requests: it's data we were already
  /// downloading.
  ///
  /// Returns true if something changed, so the caller reloads only when
  /// needed.
  Future<bool> refreshCachedTracks(List<Track> fresh) async {
    if (fresh.isEmpty) return false;
    final byId = {for (final t in fresh) t.id: t};
    var changed = false;

    List<Track> apply(List<Track> stored) => [
      for (final t in stored)
        if (byId[t.id] case final f?) t.refreshedFrom(f) else t,
    ];

    bool differs(List<Track> a, List<Track> b) {
      for (var i = 0; i < a.length; i++) {
        if (a[i].title != b[i].title ||
            a[i].author != b[i].author ||
            a[i].thumbnailUrl != b[i].thumbnailUrl ||
            a[i].albumId != b[i].albumId ||
            a[i].plays != b[i].plays ||
            a[i].duration != b[i].duration) {
          return true;
        }
      }
      return false;
    }

    final favs = favorites;
    final newFavs = apply(favs);
    if (differs(favs, newFavs)) {
      await _favoritesBox.put(
        'tracks',
        newFavs.map((t) => t.toJson()).toList(),
      );
      changed = true;
    }

    final rec = recentlyPlayed;
    final newRec = apply(rec);
    if (differs(rec, newRec)) {
      await _recentBox.put('tracks', newRec.map((t) => t.toJson()).toList());
      changed = true;
    }

    final pls = playlists;
    var plsChanged = false;
    for (final pl in pls) {
      final stored = ((pl['tracks'] as List?) ?? [])
          .map((e) => Track.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final updated = apply(stored);
      if (differs(stored, updated)) {
        pl['tracks'] = updated.map((t) => t.toJson()).toList();
        plsChanged = true;
      }
    }
    if (plsChanged) {
      await savePlaylists(pls);
      changed = true;
    }

    return changed;
  }

  /// Whether to push the next track along by downloading it.
  ///
  /// On by default: it costs one track at a time and starts the next one
  /// instantly. Off, only what you choose gets downloaded.
  bool get autoPreload => _stateBox.get('auto_preload') as bool? ?? true;

  Future<void> setAutoPreload(bool value) =>
      _stateBox.put('auto_preload', value);

  // --- Updates (app_update.dart) ---

  /// When we last checked whether a new version exists.
  DateTime? get lastUpdateCheck {
    final ms = _stateBox.get('update_checked') as int?;
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> setLastUpdateCheck(DateTime at) =>
      _stateBox.put('update_checked', at.millisecondsSinceEpoch);

  /// The version for which "not now" was answered: it isn't asked again.
  String? get skippedUpdate => _stateBox.get('update_skipped') as String?;

  Future<void> setSkippedUpdate(String version) =>
      _stateBox.put('update_skipped', version);

  // --- Followed artists ---
  //
  // We keep the card, not just the id: the list must show name and photo
  // even before the artist's page is downloaded again.
  //
  // Releases already seen are recorded per artist: "new" means new
  // *to you*, not recently published — it's the only honest way to say it,
  // since YouTube Music gives the year and not the date.

  List<Map<String, dynamic>> get followed {
    final raw =
        _stateBox.get('followed', defaultValue: <dynamic>[]) as List<dynamic>;
    return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<void> saveFollowed(List<Map<String, dynamic>> list) =>
      _stateBox.put('followed', list);

  bool isFollowing(String browseId) =>
      followed.any((a) => a['browseId'] == browseId);

  Future<void> follow({
    required String browseId,
    required String name,
    String? thumbnailUrl,
  }) async {
    if (isFollowing(browseId)) return;
    final list = followed
      ..add({'browseId': browseId, 'name': name, 'thumbnailUrl': thumbnailUrl});
    await saveFollowed(list);
    await mark('artist', browseId);
  }

  Future<void> unfollow(String browseId) async {
    await saveFollowed(
      followed.where((a) => a['browseId'] != browseId).toList(),
    );
    await bury('artist', browseId);
    final seen = Map<String, dynamic>.from(
      _stateBox.get('seen_releases', defaultValue: <dynamic, dynamic>{}) as Map,
    )..remove(browseId);
    await _stateBox.put('seen_releases', seen);
  }

  /// Release dates already found, per album or single: they don't change,
  /// and finding them costs two requests each.
  DateTime? releaseDate(String browseId) {
    final all = _stateBox.get('release_dates') as Map?;
    final ms = all?[browseId] as int?;
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> setReleaseDates(Map<String, DateTime> dates) async {
    if (dates.isEmpty) return;
    final all = Map<String, dynamic>.from(
      _stateBox.get('release_dates', defaultValue: <dynamic, dynamic>{}) as Map,
    );
    for (final e in dates.entries) {
      all[e.key] = e.value.millisecondsSinceEpoch;
    }
    await _stateBox.put('release_dates', all);
  }

  /// An artist's releases already seen.
  Set<String> seenReleases(String browseId) {
    final all =
        _stateBox.get('seen_releases', defaultValue: <dynamic, dynamic>{})
            as Map;
    final mine = (all[browseId] as List?) ?? const [];
    return mine.map((e) => e.toString()).toSet();
  }

  Future<void> setSeenReleases(String browseId, Set<String> ids) async {
    final all = Map<String, dynamic>.from(
      _stateBox.get('seen_releases', defaultValue: <dynamic, dynamic>{}) as Map,
    );
    all[browseId] = ids.toList();
    await _stateBox.put('seen_releases', all);
  }

  /// When we last checked whether there were new releases.
  DateTime? get lastReleaseCheck {
    final ms = _stateBox.get('last_release_check') as int?;
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> setLastReleaseCheck(DateTime when) =>
      _stateBox.put('last_release_check', when.millisecondsSinceEpoch);

  // --- Chosen downloads ---
  //
  // The track's card is saved too, not just the id: a downloaded track
  // must show up in the list with title and cover even without a network,
  // which is when it's needed. The audio files live elsewhere, in
  // `downloads/`, and the disk is the authority: the list here is the
  // label.
  //
  // They aren't synced between devices: a download list on a device
  // that doesn't have the files would say something false.

  List<Track> get downloads {
    final raw =
        _stateBox.get('downloads', defaultValue: <dynamic>[]) as List<dynamic>;
    return raw
        .map((e) => Track.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<void> addDownload(Track track) async {
    final list = downloads;
    if (list.any((t) => t.id == track.id)) return;
    list.add(track);
    await _stateBox.put('downloads', list.map((t) => t.toJson()).toList());
  }

  Future<void> removeDownload(String id) async {
    final list = downloads.where((t) => t.id != id).toList();
    await _stateBox.put('downloads', list.map((t) => t.toJson()).toList());
  }

  /// Aligns the list with what is actually on disk.
  Future<void> reconcileDownloads(
    Set<String> onDisk, {
    String Function(String id)? audioIdOf,
  }) async {
    // The file carries the audio id, which for a music video is that of
    // its song version: we look at both.
    final list = downloads
        .where(
          (t) =>
              onDisk.contains(t.id) ||
              onDisk.contains(audioIdOf?.call(t.id) ?? t.id),
        )
        .toList();
    if (list.length == downloads.length) return;
    await _stateBox.put('downloads', list.map((t) => t.toJson()).toList());
  }

  // --- Favorites ---

  List<Track> get favorites {
    final raw =
        _favoritesBox.get('tracks', defaultValue: <dynamic>[]) as List<dynamic>;
    return raw
        .map((e) => Track.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  bool isFavorite(String id) =>
      _favoritesBox.containsKey('tracks') && (favorites.any((t) => t.id == id));

  Future<void> addFavorite(Track track) async {
    final list = favorites;
    if (list.any((t) => t.id == track.id)) return;
    list.add(track);
    await _favoritesBox.put('tracks', list.map((t) => t.toJson()).toList());
    await mark('fav', track.id);
  }

  Future<void> removeFavorite(String id) async {
    final list = favorites.where((t) => t.id != id).toList();
    await _favoritesBox.put('tracks', list.map((t) => t.toJson()).toList());
    await bury('fav', id);
  }

  /// Puts a track removed from favorites back where it was, with its date.
  ///
  /// It's the "Undo" after removing it: going through [addFavorite] would
  /// put it at the bottom and with the current date, i.e. at the top of
  /// "Recently Added" as if it had just been added.
  Future<void> restoreFavorite(Track track, int index, int? addedAt) async {
    final list = favorites;
    if (list.any((t) => t.id == track.id)) return;
    list.insert(index.clamp(0, list.length), track);
    await _favoritesBox.put('tracks', list.map((t) => t.toJson()).toList());
    await mark('fav', track.id, addedAt);
  }

  /// Adds in bulk liked tracks imported from outside, each with its own
  /// date, at the head of the list: the list grows at the tail, so the
  /// head is the place for the oldest. One write for the list and one
  /// for the dates, not eight hundred.
  ///
  /// [dates] fixes the date of liked tracks that were already there.
  Future<void> importFavorites(
    List<Track> tracks,
    List<int> addedAt, {
    Map<String, int> dates = const {},
  }) async {
    final list = favorites;
    final have = {for (final t in list) t.id};
    final fresh = <Track>[];
    final marksNow = marks('fav')..addAll(dates);
    final gravesNow = graves('fav');
    for (var i = 0; i < tracks.length; i++) {
      if (!have.add(tracks[i].id)) continue;
      fresh.add(tracks[i]);
      marksNow[tracks[i].id] = addedAt[i];
      gravesNow.remove(tracks[i].id);
    }
    // The oldest at the head, as if they had been added in order.
    await _favoritesBox.put('tracks', [
      for (final t in fresh.reversed) t.toJson(),
      for (final t in list) t.toJson(),
    ]);
    await setMarks('fav', marksNow);
    await setGraves('fav', gravesNow);
  }

  /// How a collection is sorted: the name of a `SongSort`.
  ///
  /// [collection] is "liked" for liked tracks, the playlist id for
  /// playlists: each remembers its own, as in Apple's app.
  String? songSort(String collection) =>
      (_stateBox.get('song_sort') as Map?)?[collection] as String?;

  Future<void> setSongSort(String collection, String value) {
    final all = Map<String, dynamic>.from(
      (_stateBox.get('song_sort') as Map?) ?? const {},
    )..[collection] = value;
    return _stateBox.put('song_sort', all);
  }

  /// Updates the stored duration of a favorite track (keeps the list
  /// in sync when the player learns the real duration of a song).
  Future<void> updateFavoriteDuration(String id, Duration duration) async {
    final list = favorites;
    var changed = false;
    for (var i = 0; i < list.length; i++) {
      if (list[i].id == id && list[i].duration != duration) {
        list[i] = list[i].copyWith(duration: duration);
        changed = true;
      }
    }
    if (changed) {
      await _favoritesBox.put('tracks', list.map((t) => t.toJson()).toList());
    }
  }

  // --- Duration cache (persistent, survives restarts) ---

  /// Known track durations keyed by video id.
  Map<String, Duration> get durationCache {
    final raw = _durationsBox.toMap();
    return raw.map((k, v) => MapEntry(k, Duration(seconds: v as int)));
  }

  Future<void> saveDuration(String id, Duration duration) async {
    if (_durationsBox.get(id) == duration.inSeconds) return;
    await _durationsBox.put(id, duration.inSeconds);
  }

  // --- Where to get the audio (persistent) ---

  /// For each music video already checked, its song version (or itself,
  /// when there isn't one).
  Map<String, String> get audioIds =>
      _audioIdsBox.toMap().map((k, v) => MapEntry(k as String, v as String));

  /// The version of the rule that matches videos with songs.
  ///
  /// A "no song" result holds for the rule that decided it: when the
  /// rule learns to recognize more cases — the radio edits — the videos
  /// discarded before must be retried, not left discarded forever.
  /// Only those are forgotten: the matches found stay.
  Future<void> retireUnmatchedBefore(int version) async {
    if ((_stateBox.get('song_matcher') as int? ?? 1) >= version) return;
    final stale = [
      for (final e in _audioIdsBox.toMap().entries)
        if (e.key == e.value) e.key,
    ];
    await _audioIdsBox.deleteAll(stale);
    await _stateBox.put('song_matcher', version);
  }

  /// The song-version data of each recognized video, with the video's
  /// id: used to re-dress the saved tracks.
  Map<String, Track> get songVersions => _songVersionsBox.toMap().map(
    (k, v) => MapEntry(
      k as String,
      Track.fromJson(Map<String, dynamic>.from(v as Map)),
    ),
  );

  Future<void> saveAudioId(String id, String audioId, [Track? song]) async {
    if (song != null) await _songVersionsBox.put(id, song.toJson());
    if (_audioIdsBox.get(id) == audioId) return;
    await _audioIdsBox.put(id, audioId);
  }

  // --- YouTube cookie (login) ---

  /// YouTube login cookie. When present, stream requests are sent with it:
  /// a signed-in session is trusted by YouTube and serves full-length
  /// streams instead of the ~1 MiB truncated ones handed to anonymous
  /// clients flagged by the anti-bot.
  String? get youtubeCookie {
    final v = _stateBox.get('youtube_cookie');
    return v is String && v.isNotEmpty ? v : null;
  }

  Future<void> setYoutubeCookie(String? cookie) async {
    if (cookie == null || cookie.trim().isEmpty) {
      await _stateBox.delete('youtube_cookie');
    } else {
      await _stateBox.put('youtube_cookie', cookie.trim());
    }
  }

  // --- Recently played ---

  List<Track> get recentlyPlayed {
    final raw =
        _recentBox.get('tracks', defaultValue: <dynamic>[]) as List<dynamic>;
    return raw
        .map((e) => Track.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<void> addRecentlyPlayed(Track track) async {
    final list = recentlyPlayed;
    list.removeWhere((t) => t.id == track.id);
    list.insert(0, track);
    if (list.length > 30) list.removeRange(30, list.length);
    await _recentBox.put('tracks', list.map((t) => t.toJson()).toList());
    await mark('recent', track.id);
  }

  // --- Search history ---

  List<String> get searchHistory {
    final raw =
        _historyBox.get('queries', defaultValue: <dynamic>[]) as List<dynamic>;
    return raw.cast<String>();
  }

  Future<void> addSearchQuery(String query) async {
    if (query.trim().isEmpty) return;
    final list = searchHistory;
    list.remove(query);
    list.insert(0, query);
    if (list.length > 20) list.removeRange(20, list.length);
    await _historyBox.put('queries', list);
  }

  Future<void> removeSearchQuery(String query) async {
    final list = searchHistory..remove(query);
    await _historyBox.put('queries', list);
  }

  Future<void> clearSearchHistory() => _historyBox.put('queries', <String>[]);

  /// Once only: brings every listen already recorded under the duration
  /// of its track. Before, time was counted from the clock, pauses
  /// included, and listens of tens of hours came out of it. Each track's
  /// total loses exactly what its listens lose, and never exceeds
  /// how many listens times the duration.
  Future<void> _capListens() async {
    if (_stateBox.get('listens_capped') == true) return;
    final durations = durationCache;
    final known = statTracksJson;
    int capOf(String id) => listenCap(
      durations[id]?.inSeconds ?? (known[id]?['duration'] as num?)?.toInt(),
    );

    final excess = <String, int>{};
    final rows = <List<Object>>[];
    var changed = false;
    for (final v in _playLogBox.values) {
      if (v is! List || v.length < 3) continue;
      final id = v[0] as String;
      final secs = v[2] as int;
      final cap = capOf(id);
      if (secs > cap) {
        excess[id] = (excess[id] ?? 0) + secs - cap;
        changed = true;
      }
      rows.add([id, v[1] as int, secs > cap ? cap : secs]);
    }
    if (changed) {
      await _playLogBox.clear();
      await _playLogBox.addAll(rows);
    }

    final plays = Map<String, dynamic>.from(
      _statsBox.get('plays', defaultValue: <dynamic, dynamic>{}) as Map,
    );
    for (final e in plays.entries.toList()) {
      final entry = Map<String, dynamic>.from(e.value as Map);
      final count = entry['count'] as int? ?? 0;
      var total = (entry['totalSeconds'] as int? ?? 0) - (excess[e.key] ?? 0);
      final ceiling = count * capOf(e.key);
      if (total > ceiling) total = ceiling;
      if (total < 0) total = 0;
      if (total != entry['totalSeconds']) {
        entry['totalSeconds'] = total;
        plays[e.key] = entry;
        changed = true;
      }
    }
    if (changed) await _statsBox.put('plays', plays);
    await _stateBox.put('listens_capped', true);
  }

  // --- Statistics ---
  /// Increments the play count for a track and records the listen duration.
  Future<void> recordPlay(
    String trackId, {
    Duration? listenDuration,
    Track? track,
  }) async {
    // Every listen also with its moment, in a separate log: the totals
    // below say how much overall, but not when, and without the when
    // there's no "this month". An append-only box, so recording
    // costs the same at the first listen and at the twenty-thousandth.
    // Never more than the track's duration: see listenCap.
    final cap = listenCap(
      track?.duration?.inSeconds ?? durationCache[trackId]?.inSeconds,
    );
    final heard = listenDuration?.inSeconds ?? 0;
    listenDuration = Duration(seconds: heard > cap ? cap : heard);
    await _playLogBox.add([
      trackId,
      DateTime.now().millisecondsSinceEpoch ~/ 1000,
      listenDuration.inSeconds,
    ]);
    // And what the track looked like: statistics only looked for it among
    // recents and favorites, and a track that left both vanished from the
    // ranking while still being in the totals.
    if (track != null) await _statTracksBox.put(track.id, track.toJson());
    // Must clone the map so Hive detects the change (same-reference puts
    // are silently ignored by Hive).
    final raw = _statsBox.get('plays') as Map? ?? {};
    final plays = Map<String, dynamic>.from(raw);
    final entry = Map<String, dynamic>.from((plays[trackId] as Map?) ?? {});
    entry['count'] = (entry['count'] as int? ?? 0) + 1;
    entry['lastPlayed'] = DateTime.now().millisecondsSinceEpoch;
    entry['totalSeconds'] =
        (entry['totalSeconds'] as int? ?? 0) + listenDuration.inSeconds;
    plays[trackId] = entry;
    await _statsBox.put('plays', plays);
  }

  /// The listens one by one: (id, when, seconds).
  List<(String, DateTime, int)> get playLog => [
    for (final v in _playLogBox.values)
      if (v is List && v.length >= 3)
        (
          v[0] as String,
          DateTime.fromMillisecondsSinceEpoch((v[1] as int) * 1000),
          v[2] as int,
        ),
  ];

  /// The log as sync carries it: per track, one
  /// [when, seconds] pair per listen. Grouped because the id, which
  /// is the long part, is written once instead of on every row.
  Map<String, List<List<int>>> get playLogByTrack {
    final out = <String, List<List<int>>>{};
    for (final v in _playLogBox.values) {
      if (v is! List || v.length < 3) continue;
      (out[v[0] as String] ??= []).add([v[1] as int, v[2] as int]);
    }
    return out;
  }

  int get playLogLength => _playLogBox.length;

  /// Replaces the log with the merged one. Only from sync.
  Future<void> replacePlayLog(Map<String, List<List<int>>> log) async {
    final rows = [
      for (final e in log.entries)
        for (final p in e.value) [e.key, p[0], p[1]],
    ]..sort((a, b) => (a[1] as int).compareTo(b[1] as int));
    await _playLogBox.clear();
    await _playLogBox.addAll(rows);
  }

  /// Adds the tracks the other device knew. Those already known
  /// here stay as they are: this device saw them last.
  Future<void> addStatTracks(Map<String, Map<String, dynamic>> tracks) async {
    final missing = {
      for (final e in tracks.entries)
        if (!_statTracksBox.containsKey(e.key)) e.key: e.value,
    };
    if (missing.isNotEmpty) await _statTracksBox.putAll(missing);
  }

  Map<String, Map<String, dynamic>> get statTracksJson =>
      _statTracksBox.toMap().map(
        (k, v) => MapEntry(k as String, Map<String, dynamic>.from(v as Map)),
      );

  /// The tracks listened to, as they were the last time they played.
  Map<String, Track> get statTracks => _statTracksBox.toMap().map(
    (k, v) => MapEntry(
      k as String,
      Track.fromJson(Map<String, dynamic>.from(v as Map)),
    ),
  );

  Map<String, dynamic> getPlayStats(String trackId) {
    final plays =
        _statsBox.get('plays', defaultValue: <dynamic, dynamic>{}) as Map;
    return Map<String, dynamic>.from(plays[trackId] ?? {});
  }

  Map<String, dynamic> getAllPlayStats() {
    final plays =
        _statsBox.get('plays', defaultValue: <dynamic, dynamic>{}) as Map;
    return plays.map((k, v) => MapEntry(k, Map<String, dynamic>.from(v)));
  }

  // --- User Playlists ---

  List<Map<String, dynamic>> get playlists {
    final raw =
        _playlistsBox.get('user_playlists', defaultValue: <dynamic>[])
            as List<dynamic>;
    return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  /// Marks the playlist as modified now.
  Future<void> _touch(Map<String, dynamic> pl) async {
    final id = pl['id'] as String?;
    if (id != null) await mark('pl', id);
  }

  Future<void> savePlaylists(List<Map<String, dynamic>> pls) async {
    await _playlistsBox.put('user_playlists', pls);
  }

  Future<void> createPlaylist(String name) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    // A stable id: playlists used to be addressed by position, and a
    // position doesn't survive two devices reordering.
    final id = 'pl_${now}_${name.hashCode.toUnsigned(16).toRadixString(16)}';
    final list = playlists;
    list.add({'id': id, 'name': name, 'tracks': <dynamic>[], 'createdAt': now});
    await savePlaylists(list);
    await mark('pl', id);
  }

  Future<void> deletePlaylist(int index) async {
    final list = playlists;
    if (index >= 0 && index < list.length) {
      final id = list[index]['id'] as String?;
      list.removeAt(index);
      await savePlaylists(list);
      if (id != null) await bury('pl', id);
    }
  }

  Future<void> renamePlaylist(int index, String newName) async {
    final list = playlists;
    if (index >= 0 && index < list.length) {
      list[index]['name'] = newName;
      await savePlaylists(list);
      await _touch(list[index]);
    }
  }

  Future<void> addTrackToPlaylist(int index, Track track) async {
    final list = playlists;
    if (index >= 0 && index < list.length) {
      final tracks = (list[index]['tracks'] as List?) ?? [];
      final ids = tracks.map((t) => (t as Map)['id']).toList();
      if (!ids.contains(track.id)) {
        tracks.add(track.toJson());
        list[index]['tracks'] = tracks;
        await savePlaylists(list);
        await _touch(list[index]);
      }
    }
  }

  Future<void> removeTrackFromPlaylist(int index, String trackId) async {
    final list = playlists;
    if (index >= 0 && index < list.length) {
      final tracks = (list[index]['tracks'] as List?) ?? [];
      tracks.removeWhere((t) => (t as Map)['id'] == trackId);
      list[index]['tracks'] = tracks;
      await savePlaylists(list);
      await _touch(list[index]);
    }
  }

  /// Puts a track removed from the playlist back at its position: the
  /// "Undo" after removing it, which would otherwise move it to the end.
  Future<void> insertTrackInPlaylist(int index, Track track, int at) async {
    final list = playlists;
    if (index < 0 || index >= list.length) return;
    final tracks = (list[index]['tracks'] as List?) ?? [];
    if (tracks.any((t) => (t as Map)['id'] == track.id)) return;
    tracks.insert(at.clamp(0, tracks.length), track.toJson());
    list[index]['tracks'] = tracks;
    await savePlaylists(list);
    await _touch(list[index]);
  }

  /// Rewrites the playlist's tracks in a new order: reordering by
  /// drag, and its "Undo".
  Future<void> setPlaylistTracks(int index, List<Track> tracks) async {
    final list = playlists;
    if (index < 0 || index >= list.length) return;
    list[index]['tracks'] = [for (final t in tracks) t.toJson()];
    await savePlaylists(list);
    await _touch(list[index]);
  }

  /// The playlist's stable id, to remember its sort order.
  String? playlistId(int index) {
    final list = playlists;
    return index >= 0 && index < list.length
        ? list[index]['id'] as String?
        : null;
  }

  List<Track> getPlaylistTracks(int index) {
    final list = playlists;
    if (index >= 0 && index < list.length) {
      final raw = (list[index]['tracks'] as List?) ?? [];
      return raw
          .map((e) => Track.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return [];
  }

  // --- Queue persistence ---

  List<Track> get savedQueue {
    final raw =
        _stateBox.get('queue', defaultValue: <dynamic>[]) as List<dynamic>;
    return raw
        .map((e) => Track.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<void> saveQueue(List<Track> queue) async {
    await _stateBox.put('queue', queue.map((t) => t.toJson()).toList());
  }

  // --- Playback session ---
  //
  // Everything needed to put the player back where it was, except a stream
  // URL: YouTube's carry an `expire` parameter measured in hours, and the
  // local proxy binds a fresh ephemeral port on every launch. Restoring must
  // always resolve the audio again.

  Map<String, dynamic> get playbackSession {
    final raw = _stateBox.get('session');
    if (raw is! Map) return {};
    return Map<String, dynamic>.from(raw);
  }

  Future<void> savePlaybackSession({
    required int index,
    required Duration position,
    required Duration duration,
    required bool shuffle,
    required String repeat,
    required Duration crossfade,
    required bool radio,
    bool automix = false,
  }) async {
    await _stateBox.put('session', {
      'index': index,
      'positionMs': position.inMilliseconds,
      'durationMs': duration.inMilliseconds,
      'shuffle': shuffle,
      'repeat': repeat,
      'crossfadeMs': crossfade.inMilliseconds,
      'radio': radio,
      'automix': automix,
    });
  }

  Future<void> clearPlaybackSession() async {
    await _stateBox.delete('session');
    await _stateBox.delete('queue');
  }

  // --- Track volume, for AutoMix ---

  /// YouTube's `loudnessDb` for every track already resolved. Also needed
  /// for those playing from a file, for which YouTube isn't asked anything.
  /// The transitions set by hand in the mix editor, by pair key
  /// ("outId>inId"), each with when it was changed (`t`, ms since epoch).
  /// A pair reset to Auto stays as just its time, so sync knows the reset
  /// is newer than an older choice on another device.
  Map<String, Map<String, dynamic>> get mixChoices => {
    for (final e in _mixesBox.toMap().entries)
      e.key.toString(): Map<String, dynamic>.from(e.value as Map),
  };

  Future<void> putMixChoice(String pair, Map<String, dynamic> entry) =>
      _mixesBox.put(pair, entry);

  /// Replaces them all, after a sync.
  Future<void> replaceMixChoices(Map<String, Map<String, dynamic>> all) async {
    await _mixesBox.clear();
    await _mixesBox.putAll(all);
  }

  double? loudnessOf(String id) => (_loudnessBox.get(id) as num?)?.toDouble();

  Future<void> saveLoudness(String id, double db) async {
    if (_loudnessBox.get(id) == db) return;
    await _loudnessBox.put(id, db);
  }

  // --- Beat grids, for AutoMix ---

  /// A track's rhythm analysis, already done: it's done only once.
  Map<String, dynamic>? beatGridJson(String id) {
    final raw = _beatsBox.get(id);
    return raw is Map ? Map<String, dynamic>.from(raw) : null;
  }

  Future<void> saveBeatGrid(String id, Map<String, dynamic> json) =>
      _beatsBox.put(id, json);

  // --- Equalizer ---

  List<double> get eqGains {
    final raw = _stateBox.get('eq_gains');
    if (raw is! List) return const [];
    return raw.map((e) => (e as num).toDouble()).toList();
  }

  Future<void> saveEqGains(List<double> gains) async {
    await _stateBox.put('eq_gains', gains);
  }

  double get eqPreamp => (_stateBox.get('eq_preamp') as num?)?.toDouble() ?? 0;

  Future<void> saveEqPreamp(double db) => _stateBox.put('eq_preamp', db);

  bool get eqEnabled => _stateBox.get('eq_enabled') as bool? ?? true;

  Future<void> saveEqEnabled(bool on) => _stateBox.put('eq_enabled', on);

  /// The presets you saved: name and gains.
  List<Map<String, dynamic>> get eqPresets => [
    for (final p in (_stateBox.get('eq_presets') as List?) ?? const [])
      Map<String, dynamic>.from(p as Map),
  ];

  Future<void> saveEqPresets(List<Map<String, dynamic>> presets) =>
      _stateBox.put('eq_presets', presets);

  /// Lyrics already downloaded, by title and artist: they're read even
  /// without a network. Lyrics weigh a few kilobytes, and a track has only one.
  Map? cachedLyrics(String key) {
    final raw = _lyricsBox.get(key);
    return raw is Map ? raw : null;
  }

  Future<void> saveLyrics(String key, Map<String, Object> json) =>
      _lyricsBox.put(key, json);

  /// Discover Weekly and the Daily Mixes already computed, with the week
  /// and the day they're valid for: they're redone only when they expire.
  Map? get discovery {
    final raw = _stateBox.get('discovery');
    return raw is Map ? raw : null;
  }

  Future<void> saveDiscovery(Map<String, Object?> data) =>
      _stateBox.put('discovery', data);

  /// The animated cover in the player: on by default.
  /// The raised covers (see depthCoverProvider).
  bool get depthCover => _stateBox.get('depth_cover') as bool? ?? true;

  Future<void> setDepthCover(bool on) => _stateBox.put('depth_cover', on);

  bool get motionCover => _stateBox.get('motion_cover') as bool? ?? true;

  Future<void> setMotionCover(bool value) =>
      _stateBox.put('motion_cover', value);

  /// How much the blobs move with the music playing: 0 off, 1
  /// the default effect, up to 2 double.
  double get spotsMusic =>
      (_stateBox.get('spots_music_level') as num?)?.toDouble() ?? 1;

  Future<void> setSpotsMusic(double value) =>
      _stateBox.put('spots_music_level', value);

  /// Also the lyrics that grow on the music's beats: off by default.
  bool get textPulse => _stateBox.get('text_pulse') as bool? ?? false;

  Future<void> setTextPulse(bool value) => _stateBox.put('text_pulse', value);

  /// This device's identity for Crocuta Connect: fixed, so
  /// the others recognize it even if its address changes.
  String? get connectId => _stateBox.get('connect_id') as String?;

  Future<void> setConnectId(String id) => _stateBox.put('connect_id', id);

  /// The name chosen for this device in Crocuta Connect.
  String? get connectName => _stateBox.get('connect_name') as String?;

  Future<void> setConnectName(String name) =>
      _stateBox.put('connect_name', name);

  /// Crocuta Connect on: yes by default.
  bool get connectEnabled => _stateBox.get('connect_enabled') as bool? ?? true;

  Future<void> setConnectEnabled(bool value) =>
      _stateBox.put('connect_enabled', value);

  /// The sort order of the library pages that aren't track
  /// collections — "albums", "artists", "playlists" — as written by
  /// `LibraryView.encodeSort`. Tracks use [songSort].
  String? librarySort(String page) =>
      (_stateBox.get('library_sort') as Map?)?[page] as String?;

  Future<void> setLibrarySort(String page, String value) {
    final all = Map<String, dynamic>.from(
      (_stateBox.get('library_sort') as Map?) ?? const {},
    )..[page] = value;
    return _stateBox.put('library_sort', all);
  }

  /// The active filters of a page ("liked", "downloads"): the names of
  /// the `SongFilter`s. They persist after a restart, like the sort.
  Set<String> libraryFilters(String page) {
    final list = (_stateBox.get('library_filters') as Map?)?[page] as List?;
    return {for (final f in list ?? const []) f.toString()};
  }

  Future<void> setLibraryFilters(String page, Set<String> filters) {
    final all = Map<String, dynamic>.from(
      (_stateBox.get('library_filters') as Map?) ?? const {},
    )..[page] = filters.toList();
    return _stateBox.put('library_filters', all);
  }

  // --- Spotify import ---
  //
  // Only on this device: sync doesn't carry them elsewhere
  // (the tokens are valid for the Spotify app of whoever requested them), and
  // the import state is a single JSON, so it's rewritten whole after every step.

  /// The Client ID of the Spotify app that each person creates.
  String? get spotifyClientId => _stateBox.get('spotify_client_id') as String?;

  Future<void> setSpotifyClientId(String? id) => id == null
      ? _stateBox.delete('spotify_client_id')
      : _stateBox.put('spotify_client_id', id);

  /// Spotify's tokens (access and refresh), as JSON.
  String? get spotifyTokens => _stateBox.get('spotify_tokens') as String?;

  Future<void> setSpotifyTokens(String? json) => json == null
      ? _stateBox.delete('spotify_tokens')
      : _stateBox.put('spotify_tokens', json);

  /// The voice assistant's microphone on Windows: the SAPI token id
  /// and the name. Null: the system one. Only for this device.
  String? get voiceMicrophoneId => _stateBox.get('voice_mic_id') as String?;
  String? get voiceMicrophoneName => _stateBox.get('voice_mic_name') as String?;

  Future<void> setVoiceMicrophone({String? id, String? name}) async {
    if (id == null) {
      await _stateBox.delete('voice_mic_id');
      await _stateBox.delete('voice_mic_name');
    } else {
      await _stateBox.put('voice_mic_id', id);
      await _stateBox.put('voice_mic_name', name ?? id);
    }
  }

  /// The import in progress or the last finished, as JSON: see
  /// SpotifyImportState.
  String? get spotifyImport => _stateBox.get('spotify_import') as String?;

  Future<void> setSpotifyImport(String? json) => json == null
      ? _stateBox.delete('spotify_import')
      : _stateBox.put('spotify_import', json);

  /// The Apple Music import in progress or the last finished, as
  /// SpotifyImportState: the same job, another source.
  String? get appleMusicImport =>
      _stateBox.get('apple_music_import') as String?;

  Future<void> setAppleMusicImport(String? json) => json == null
      ? _stateBox.delete('apple_music_import')
      : _stateBox.put('apple_music_import', json);
}
