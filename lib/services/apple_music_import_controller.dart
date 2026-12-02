import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'apple_music_library.dart';
import 'library_import_controller.dart';
import 'spotify_api.dart';
import 'spotify_import.dart';

export 'library_import_controller.dart';

/// The Apple Music import: the same as Spotify's (see
/// [LibraryImportController]), only where it reads from changes.
///
/// On the Mac and the iPhone from the Music app's library, with the
/// system's permission; everywhere from a file exported by Music or iTunes
/// ("Export Library…"). No access and no server: the library read stays
/// in memory as long as it is needed.
final appleMusicImportProvider =
    NotifierProvider<AppleMusicImportController, SpotifyImportView>(
      AppleMusicImportController.new,
    );

class AppleMusicImportController extends LibraryImportController {
  AppleMusicLibrary? _library;

  @override
  SpotifyImportView build() =>
      SpotifyImportView(job: SpotifyImportState.decode(savedJob));

  @override
  String? get savedJob => storage.appleMusicImport;

  @override
  Future<void> saveJob(String? json) => storage.setAppleMusicImport(json);

  /// Reads the Music app's library on this device.
  @override
  Future<void> loadLibrary() async {
    if (!AppleMusicReader.isSupported) return;
    state = state.copyWith(loadingLibrary: true, error: null);
    try {
      _use(await AppleMusicReader.read());
    } catch (e) {
      state = state.copyWith(error: e.toString(), loadingLibrary: false);
    }
  }

  /// Reads an exported file. [read] reads it from disk: here only the text,
  /// so the tests pass a string.
  Future<void> loadFile(String name, Future<String> Function() read) async {
    state = state.copyWith(loadingLibrary: true, error: null);
    try {
      final text = await read();
      // A library of years is tens of MB of XML: off the UI thread.
      final library = await compute(
        (String t) => parseAppleMusicFile(t, name: name),
        text,
      );
      _use(library);
    } catch (e) {
      state = state.copyWith(error: e.toString(), loadingLibrary: false);
    }
  }

  void _use(AppleMusicLibrary library) {
    if (library.isEmpty) {
      state = state.copyWith(
        error: 'There are no songs or playlists in ${library.origin}.',
        loadingLibrary: false,
      );
      return;
    }
    _library = library;
    final view = libraryViewOf(library);
    state = state.copyWith(
      connected: true,
      library: view,
      loadingLibrary: false,
      selected: {
        for (final s in view.all)
          if (s.count > 0) s.key,
      },
    );
  }

  /// Goes back to the choice of what to read.
  Future<void> disconnect() async {
    stopSoon();
    _library = null;
    state = state.copyWith(connected: false, library: null, selected: {});
  }

  @override
  Future<List<SpotifyTrack>> readTracks(SpotifySource source) async {
    var library = _library;
    // An import resumed after closing Crocuta: the library is no longer in
    // memory. On the Mac and the iPhone it is reread from the Music app,
    // even if it had come from a file: the tracks' ids are the same as in
    // Music's XML. Elsewhere the file must be reopened.
    if (library == null && AppleMusicReader.isSupported) {
      library = _library = await AppleMusicReader.read();
    }
    if (library == null) {
      throw const AppleMusicFormatException(
        'Open your library again to read the rest of it.',
      );
    }
    if (source.kind == SpotifySourceKind.liked) return library.songs;
    for (final p in library.playlists) {
      if (p.id == source.id) return p.tracks;
    }
    // A playlist that is no longer there: empty, and the import goes on.
    return const [];
  }
}

/// The library to choose from: the tracks (which become the favorites, like
/// Spotify's liked) and the playlists.
SpotifyLibrary libraryViewOf(AppleMusicLibrary library) => SpotifyLibrary(
  note: 'Read from ${library.origin}.',
  liked: SpotifySource(
    kind: SpotifySourceKind.liked,
    id: 'liked',
    name: 'Library Songs',
    count: library.songs.length,
  ),
  playlists: [
    for (final p in library.playlists)
      SpotifySource(
        kind: SpotifySourceKind.playlist,
        id: p.id,
        name: p.name,
        count: p.tracks.length,
      ),
  ],
  albums: const [],
  artists: const [],
);
