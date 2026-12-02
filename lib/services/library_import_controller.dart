import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/track.dart';
import '../providers.dart';
import 'library_import.dart';
import 'spotify_api.dart';
import 'spotify_import.dart';
import 'storage_service.dart';

/// The library that was read, to pick from: Spotify's or Apple Music's.
class SpotifyLibrary {
  /// Who signed in to Spotify; null for Apple Music, which has no
  /// sign-in.
  final SpotifyUser? user;

  /// Where it comes from, for those without a sign-in: "Read from the Music app".
  final String? note;
  final SpotifySource liked;
  final List<SpotifySource> playlists;
  final List<SpotifySource> albums;
  final List<SpotifySource> artists;

  const SpotifyLibrary({
    this.user,
    this.note,
    required this.liked,
    required this.playlists,
    required this.albums,
    required this.artists,
  });

  List<SpotifySource> get all => [liked, ...playlists, ...albums, ...artists];
}

/// What the import page shows.
class SpotifyImportView {
  final String? clientId;
  final bool connected;
  final SpotifyLibrary? library;
  final bool loadingLibrary;
  final Set<String> selected;

  /// The import in progress, stopped or finished. The same object the importer
  /// updates: the view changes on every step to make it redraw.
  final SpotifyImportState? job;
  final bool running;
  final SpotifyImportProgress? progress;
  final String? error;

  const SpotifyImportView({
    this.clientId,
    this.connected = false,
    this.library,
    this.loadingLibrary = false,
    this.selected = const {},
    this.job,
    this.running = false,
    this.progress,
    this.error,
  });

  static const _keep = Object();

  SpotifyImportView copyWith({
    Object? clientId = _keep,
    bool? connected,
    Object? library = _keep,
    bool? loadingLibrary,
    Set<String>? selected,
    Object? job = _keep,
    bool? running,
    Object? progress = _keep,
    Object? error = _keep,
  }) => SpotifyImportView(
    clientId: identical(clientId, _keep) ? this.clientId : clientId as String?,
    connected: connected ?? this.connected,
    library: identical(library, _keep)
        ? this.library
        : library as SpotifyLibrary?,
    loadingLibrary: loadingLibrary ?? this.loadingLibrary,
    selected: selected ?? this.selected,
    job: identical(job, _keep) ? this.job : job as SpotifyImportState?,
    running: running ?? this.running,
    progress: identical(progress, _keep)
        ? this.progress
        : progress as SpotifyImportProgress?,
    error: identical(error, _keep) ? this.error : error as String?,
  );
}

/// A library import (Spotify, Apple Music): choose what, look it up
/// on YouTube Music, put it in Crocuta, resume after a pause.
///
/// All the work is in [SpotifyImporter]; subclasses only say how the
/// library is read ([loadLibrary], [readTracks]) and where the import
/// in progress is saved ([savedJob], [saveJob]).
abstract class LibraryImportController extends Notifier<SpotifyImportView> {
  bool _cancel = false;

  StorageService get storage => ref.read(storageServiceProvider);

  /// The saved import, as JSON (see SpotifyImportState.encode).
  String? get savedJob;
  Future<void> saveJob(String? json);

  /// Reads what's in the library, and puts it in the view to choose from.
  Future<void> loadLibrary();

  /// The songs of a collection, in their order.
  Future<List<SpotifyTrack>> readTracks(SpotifySource source);

  /// The message for an error during the import.
  Future<String> describeError(Object error) async => error.toString();

  /// The import stops after the searches in progress.
  void stopSoon() => _cancel = true;

  void showError(String message) => state = state.copyWith(error: message);

  void toggle(String key) {
    final next = {...state.selected};
    if (!next.remove(key)) next.add(key);
    state = state.copyWith(selected: next);
  }

  /// Selects or deselects everything, or everything of one type.
  void selectAll(bool on, {SpotifySourceKind? kind}) {
    final library = state.library;
    if (library == null) return;
    final keys = [
      for (final s in library.all)
        if (kind == null || s.kind == kind) s.key,
    ];
    final next = {...state.selected};
    on ? next.addAll(keys) : next.removeAll(keys);
    state = state.copyWith(selected: next);
  }

  /// Starts an import with the chosen items.
  Future<void> start() async {
    final library = state.library;
    if (library == null || state.running) return;
    final job = SpotifyImportState(
      sources: [
        for (final s in library.all)
          if (state.selected.contains(s.key)) s,
      ],
      startedAt: DateTime.now().millisecondsSinceEpoch,
    );
    if (job.sources.isEmpty) return;
    await saveJob(job.encode());
    state = state.copyWith(job: job);
    await _run();
  }

  Future<void> resume() => _run();

  /// Stops the import after the searches in progress; it stays saved.
  void cancel() => stopSoon();

  /// Puts the not-found ones back in the queue and restarts.
  Future<void> retryMissing() async {
    final job = state.job;
    if (job == null || state.running) return;
    job.forgetMissing();
    await saveJob(job.encode());
    await _run();
  }

  /// A song picked by hand for one the search hadn't found:
  /// it goes straight into the liked songs and the playlists it was in.
  Future<void> pick(String key, Track track) async {
    final job = state.job;
    if (job == null || state.running) return;
    job.songs[key] = track;
    job.manual.add(key);
    await _importer().apply(job);
    await saveJob(job.encode());
    state = state.copyWith(job: job);
  }

  /// Closes the import (finished or not) so another can be made.
  Future<void> discard() async {
    if (state.running) return;
    await saveJob(null);
    state = state.copyWith(job: null, progress: null, error: null);
    if (state.connected && state.library == null) unawaited(loadLibrary());
  }

  SpotifyImporter _importer() => SpotifyImporter(
    catalog: YouTubeSpotifyCatalog(ref.read(youtubeServiceProvider)),
    sink: _StorageSink(ref),
    readTracks: readTracks,
    save: (job) => saveJob(job.encode()),
  );

  Future<void> _run() async {
    final job = state.job;
    if (job == null || state.running) return;
    _cancel = false;
    state = state.copyWith(running: true, error: null, progress: null);
    try {
      await _importer().run(
        job,
        onProgress: (p) => state = state.copyWith(progress: p, job: job),
        cancelled: () => _cancel,
      );
    } catch (e) {
      state = state.copyWith(error: await describeError(e));
    } finally {
      state = state.copyWith(running: false, job: job);
    }
  }
}

/// Where the import writes: the storage, and the providers to reload so
/// the library pages see it right away.
class _StorageSink implements SpotifyLibrarySink {
  final Ref ref;

  _StorageSink(this.ref);

  StorageService get _storage => ref.read(storageServiceProvider);

  @override
  Future<void> addLiked(List<Track> newestFirst) async {
    final storage = _storage;
    final plan = planLibraryImport(
      existing: storage.favorites,
      existingAddedAt: storage.marks('fav'),
      incoming: newestFirst,
      now: DateTime.now().millisecondsSinceEpoch,
    );
    if (plan.tracks.isNotEmpty || plan.datedExisting.isNotEmpty) {
      await storage.importFavorites(
        plan.tracks,
        plan.addedAt,
        dates: plan.datedExisting,
      );
    }
    ref.invalidate(favoritesProvider);
  }

  @override
  Future<String> createPlaylist(String name, List<Track> tracks) async {
    final storage = _storage;
    final list = storage.playlists;
    final ids = {for (final p in list) p['id']};
    var now = DateTime.now().millisecondsSinceEpoch;
    // The same schema as StorageService.createPlaylist, but with the songs
    // inside in a single write.
    String idAt(int t) =>
        'pl_${t}_${name.hashCode.toUnsigned(16).toRadixString(16)}';
    while (ids.contains(idAt(now))) {
      now++;
    }
    final id = idAt(now);
    list.add({
      'id': id,
      'name': name,
      'tracks': [for (final t in tracks) t.toJson()],
      'createdAt': now,
    });
    await storage.savePlaylists(list);
    await storage.mark('pl', id);
    ref.invalidate(playlistsProvider);
    return id;
  }

  @override
  Future<bool> addToPlaylist(
    String id,
    List<Track> ordered,
    Set<String> fresh,
  ) async {
    final storage = _storage;
    final index = storage.playlists.indexWhere((p) => p['id'] == id);
    if (index < 0) return false;
    final merged = mergeIntoPlaylist(
      storage.getPlaylistTracks(index),
      ordered,
      fresh,
    );
    await storage.setPlaylistTracks(index, merged);
    ref.invalidate(playlistsProvider);
    return true;
  }

  @override
  Future<void> follow(ArtistMatch artist) async {
    final storage = _storage;
    if (storage.isFollowing(artist.browseId)) return;
    // Like the "Follow" button: the releases of right now are marked as seen.
    await storage.follow(
      browseId: artist.browseId,
      name: artist.name,
      thumbnailUrl: artist.thumbnailUrl,
    );
    await storage.setSeenReleases(artist.browseId, artist.releases.toSet());
    ref.invalidate(followsProvider);
  }
}
