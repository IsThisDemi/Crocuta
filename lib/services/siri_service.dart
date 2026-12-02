import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/track.dart';
import '../providers.dart';
import 'library_views.dart';
import 'follows_controller.dart';
import 'voice_assistant.dart';

/// The bridge with Siri, on iOS.
///
/// On iOS the App Intents run outside Flutter — sometimes before the Dart
/// engine even exists — so the round trip can't be a direct call. It works
/// like this, in two independent directions:
///
///  * **Outbound** we publish an index of the library (tracks, followed
///    artists, playlists). Siri phrases don't accept free text: the values
///    must be *enumerable*, and that index is the list of values. It's why
///    "play X on Crocuta" works for your own stuff and not for the whole
///    catalog.
///  * **Inbound** the intent doesn't talk to us: it just deposits the
///    command. We pick it up with `takeCommand`, which reads and deletes in
///    one go. That way the same command can't be executed twice, and one
///    that arrived while the app was off waits for us until we're ready.
///
/// On macOS and Windows the channel doesn't exist and every call is a no-op.
class SiriService {
  static const _channel = MethodChannel('crocuta/siri');

  /// How many tracks to publish. Siri generates a phrase for every value, so
  /// the list isn't free: past a thousand the indexing slows down and the
  /// recognition gets worse, because similar titles overlap.
  static const _maxSongs = 600;

  final Ref _ref;
  Timer? _debounce;
  bool _started = false;

  SiriService(this._ref);

  /// Attaches the listeners and publishes a first time.
  void start() {
    if (_started) return;
    _started = true;

    _channel.setMethodCallHandler((call) async {
      // The only message that reaches us is "there's something to pick up".
      // We go and fetch the content ourselves, so as not to have two copies
      // of the same command around.
      if (call.method == 'poke') await takePendingCommand();
    });

    // The library changes, the index follows. There are four sources because
    // four are the things Siri can name.
    for (final provider in [
      favoritesProvider,
      recentlyPlayedProvider,
      playlistsProvider,
      followsProvider,
    ]) {
      _ref.listen(provider, (_, _) => _schedulePublish());
    }

    _schedulePublish();
    unawaited(takePendingCommand());
    // And a second time shortly after. On a cold start it isn't guaranteed
    // that the intent has already deposited by the time we get here: the
    // system launches the app and runs `perform()` in no fixed order between
    // the two. The pickup is idempotent, so at worst it finds nothing.
    Timer(const Duration(seconds: 2), () => unawaited(takePendingCommand()));
  }

  /// Publishing on every single change would mean rewriting the index
  /// five times while you add five favorites.
  void _schedulePublish() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), publish);
  }

  /// Sends iOS the list of values Siri can name.
  Future<void> publish() async {
    try {
      await _channel.invokeMethod('publish', {'index': jsonEncode(_index())});
    } catch (_) {
      // Not on iOS, or the channel isn't there: no Siri, no harm.
    }
  }

  Map<String, dynamic> _index() => buildIndex(
    favorites: _ref.read(favoritesProvider),
    playlists: _ref.read(playlistsProvider),
    recents: _ref.read(recentlyPlayedProvider),
    artists: _ref.read(followsProvider),
  );

  /// The index as pure data, so that the order and the cut can be verified
  /// without iOS, without Hive and without a Flutter engine.
  ///
  /// The track order is the order of likelihood: what you put in your
  /// favorites is more likely to be asked for by voice than a track that
  /// played once on the radio. It matters because the list is cut at the
  /// tail, and what gets cut must be the least likely.
  static Map<String, dynamic> buildIndex({
    required List<Track> favorites,
    required List<UserPlaylist> playlists,
    required List<Track> recents,
    required List<FollowedArtist> artists,
    int maxSongs = _maxSongs,
  }) {
    final songs = <String, Track>{};
    void addAll(Iterable<Track> tracks) {
      for (final t in tracks) {
        if (songs.length >= maxSongs) return;
        if (t.title.trim().isEmpty) continue;
        songs.putIfAbsent(t.id, () => t);
      }
    }

    addAll(favorites);
    for (final p in playlists) {
      addAll(p.tracks);
    }
    addAll(recents);

    return {
      'songs': [
        for (final t in songs.values)
          {'id': t.id, 'title': t.title, 'artist': t.author},
      ],
      'artists': [
        for (final a in artists)
          if (a.name.trim().isNotEmpty) {'id': a.browseId, 'name': a.name},
      ],
      // An empty playlist can't be played: naming it to Siri would lead
      // to a command that does nothing.
      'playlists': [
        for (var i = 0; i < playlists.length; i++)
          if (playlists[i].tracks.isNotEmpty)
            {'id': '$i', 'name': playlists[i].name},
      ],
    };
  }

  /// Picks up and executes the command left by an App Intent, if any.
  ///
  /// It must also be called on return to the foreground: with the app off
  /// the intent just deposits, and the command stays there waiting for us.
  Future<void> takePendingCommand() async {
    Map<Object?, Object?>? command;
    try {
      command = await _channel.invokeMethod<Map<Object?, Object?>>(
        'takeCommand',
      );
    } catch (_) {
      return;
    }
    if (command == null) return;

    final action = command['action'] as String?;
    final value = command['value'] as String?;
    if (action == null) return;

    try {
      await _run(action, value);
    } catch (_) {
      // A failing command must not take the app down with it: Siri has
      // already said it was starting, at worst nothing starts.
    }
  }

  Future<void> _run(String action, String? value) async {
    final player = _ref.read(playerProvider.notifier);

    switch (action) {
      case 'song':
        final track = _findSong(value);
        if (track != null) await player.playTrack(track);

      case 'artist':
        if (value != null) await _playArtist(value);

      case 'playlist':
        final index = int.tryParse(value ?? '');
        final playlists = _ref.read(playlistsProvider);
        if (index != null && index >= 0 && index < playlists.length) {
          final tracks = playlists[index].tracks;
          if (tracks.isNotEmpty) {
            await player.playTrack(tracks.first, queue: List.of(tracks));
          }
        }

      case 'favorites':
        final favorites = _shuffled(_ref.read(favoritesProvider));
        if (favorites.isNotEmpty) {
          await player.playTrack(favorites.first, queue: favorites);
        }

      case 'search':
        if (value != null && value.trim().isNotEmpty) await _search(value);

      // "Start the radio of X": the track, then similar ones.
      case 'radio':
        final track = _findSong(value);
        if (track != null) await player.startRadio(track);

      // A smart playlist, from Siri or the "Play" widget.
      case 'smart':
        final list = _ref
            .read(smartPlaylistsProvider)
            .where((p) => p.id == value)
            .firstOrNull;
        if (list != null && list.tracks.isNotEmpty) {
          await player.playTrack(
            list.tracks.first,
            queue: List.of(list.tracks),
          );
        }

      // crocuta://listen, from the Action button: the internal voice assistant.
      case 'listen':
        voiceRequests.value++;

      // "Resume the music": only if it isn't already playing, otherwise it
      // would pause it.
      case 'resume':
        if (!_ref.read(playerProvider).isPlaying) await player.toggle();
    }
  }

  Track? _findSong(String? id) {
    if (id == null) return null;
    for (final t in _ref.read(favoritesProvider)) {
      if (t.id == id) return t;
    }
    for (final p in _ref.read(playlistsProvider)) {
      for (final t in p.tracks) {
        if (t.id == id) return t;
      }
    }
    for (final t in _ref.read(recentlyPlayedProvider)) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// "Play Yeat": their best tracks, shuffled.
  ///
  /// Shuffled and not in order because the spoken request is generic — it's
  /// the case where you aren't picking a piece — and always hearing the
  /// same most-played track start would make the phrase useless the second
  /// time you say it.
  Future<void> _playArtist(String browseId) async {
    final page = await _ref
        .read(youtubeServiceProvider)
        .getArtistPage(browseId);
    final songs = _shuffled(page.topSongs);
    if (songs.isEmpty) return;
    await _ref
        .read(playerProvider.notifier)
        .playTrack(songs.first, queue: songs);
    // With few top tracks the queue ends in a quarter of an hour: the radio
    // keeps it alive, which is what you expect from a spoken request.
    _ref.read(radioProvider.notifier).set(true);
  }

  /// The only place where the text is free: here the phrase doesn't carry
  /// the value, Siri asks for it by voice afterwards ("What are you looking for?").
  Future<void> _search(String query) async {
    final sections = await _ref.read(youtubeServiceProvider).search(query);
    final songs = sections.songs;
    if (songs.isEmpty) return;
    await _ref
        .read(playerProvider.notifier)
        .playTrack(songs.first, queue: List.of(songs));
  }

  List<Track> _shuffled(List<Track> tracks) {
    final out = List.of(tracks);
    out.shuffle(Random());
    return out;
  }

  void dispose() {
    _debounce?.cancel();
    _channel.setMethodCallHandler(null);
    _started = false;
  }
}

/// The bridge with Siri. Inert until `start()` is called.
final siriServiceProvider = Provider<SiriService>((ref) {
  final service = SiriService(ref);
  ref.onDispose(service.dispose);
  return service;
});
