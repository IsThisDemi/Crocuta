import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'library_import_controller.dart';
import 'spotify_api.dart';
import 'spotify_auth.dart';
import 'spotify_import.dart';
import 'storage_service.dart';

export 'library_import_controller.dart';

/// A Spotify Client ID: 32 hexadecimal digits.
bool isSpotifyClientId(String s) =>
    RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(s.trim());

/// A login in progress: the verifier stays here until Spotify sends back
/// the code.
typedef SpotifyLogin = ({Uri url, String verifier, String state});

/// The Spotify import, alive as long as the app is: you can leave the
/// page and the import continues.
final spotifyImportProvider =
    NotifierProvider<SpotifyImportController, SpotifyImportView>(
      SpotifyImportController.new,
    );

class SpotifyImportController extends LibraryImportController {
  http.Client? _client;
  SpotifySession? _session;

  StorageService get _storage => storage;

  http.Client get _http => _client ??= http.Client();

  @override
  SpotifyImportView build() {
    ref.onDispose(() => _client?.close());
    final storage = _storage;
    return SpotifyImportView(
      clientId: storage.spotifyClientId,
      connected: _tokens() != null,
      job: SpotifyImportState.decode(storage.spotifyImport),
    );
  }

  SpotifyTokens? _tokens() {
    final raw = _storage.spotifyTokens;
    if (raw == null) return null;
    try {
      return SpotifyTokens.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  SpotifyAuth _auth(String clientId) =>
      SpotifyAuth(client: _http, clientId: clientId);

  SpotifyApi? _api() {
    final clientId = state.clientId;
    final tokens = _tokens();
    if (clientId == null || tokens == null) return null;
    final session = _session ??= SpotifySession(
      auth: _auth(clientId),
      tokens: tokens,
      onTokens: (t) => _storage.setSpotifyTokens(jsonEncode(t.toJson())),
    );
    return SpotifyApi(client: _http, accessToken: session.accessToken);
  }

  Future<void> setClientId(String id) async {
    final clean = id.trim();
    if (clean == state.clientId) return;
    await _storage.setSpotifyClientId(clean);
    // Another Spotify app: the old one's tokens are not valid.
    await _storage.setSpotifyTokens(null);
    _session = null;
    state = state.copyWith(clientId: clean, connected: false, library: null);
  }

  /// Prepares the consent page.
  SpotifyLogin startLogin() {
    final verifier = pkceVerifier();
    final st = randomState();
    return (
      url: spotifyAuthorizeUrl(
        clientId: state.clientId!,
        challenge: pkceChallenge(verifier),
        state: st,
      ),
      verifier: verifier,
      state: st,
    );
  }

  /// Exchanges the code for the tokens, then reads the library.
  Future<void> finishLogin(String code, String verifier) async {
    state = state.copyWith(error: null, loadingLibrary: true);
    try {
      final tokens = await _auth(state.clientId!).exchangeCode(code, verifier);
      await _storage.setSpotifyTokens(jsonEncode(tokens.toJson()));
      _session = null;
      state = state.copyWith(connected: true);
    } catch (e) {
      state = state.copyWith(error: e.toString(), loadingLibrary: false);
      return;
    }
    await loadLibrary();
  }

  Future<void> disconnect() async {
    stopSoon();
    await _storage.setSpotifyTokens(null);
    _session = null;
    state = state.copyWith(connected: false, library: null, selected: {});
  }

  /// Reads what is in the Spotify library: the liked (only the count), the
  /// playlists, the albums, the artists.
  @override
  Future<void> loadLibrary() async {
    final api = _api();
    if (api == null) return;
    state = state.copyWith(loadingLibrary: true, error: null);
    try {
      final user = await api.me();
      final liked = await api.likedCount();
      final playlists = await api.playlists();
      final albums = await api.savedAlbums();
      final artists = await api.followedArtists();
      final library = SpotifyLibrary(
        user: user,
        liked: SpotifySource.liked(liked),
        playlists: [
          for (final p in playlists) SpotifySource.playlist(p, user.id),
        ],
        albums: [for (final a in albums) SpotifySource.album(a)],
        artists: [for (final a in artists) SpotifySource.artist(a)],
      );
      state = state.copyWith(
        library: library,
        loadingLibrary: false,
        // By default everything that can be read: other people's playlists
        // can be chosen, but Spotify probably will not give them.
        selected: {
          for (final s in library.all)
            if (!s.restricted &&
                (s.kind != SpotifySourceKind.liked || liked > 0))
              s.key,
        },
      );
    } on SpotifyAuthException catch (e) {
      if (e.needsLogin) await disconnect();
      state = state.copyWith(error: e.message, loadingLibrary: false);
    } catch (e) {
      state = state.copyWith(error: e.toString(), loadingLibrary: false);
    }
  }

  @override
  String? get savedJob => _storage.spotifyImport;

  @override
  Future<void> saveJob(String? json) => _storage.setSpotifyImport(json);

  @override
  Future<List<SpotifyTrack>> readTracks(SpotifySource s) async {
    final api = _api();
    if (api == null) {
      throw const SpotifyAuthException(
        'Connect to Spotify again to read the rest of your library.',
        needsLogin: true,
      );
    }
    return s.kind == SpotifySourceKind.liked
        ? api.likedSongs()
        : api.playlistTracks(s.id);
  }

  @override
  Future<String> describeError(Object error) async {
    if (error is SpotifyAuthException) {
      if (error.needsLogin) await disconnect();
      return error.message;
    }
    return error.toString();
  }
}
