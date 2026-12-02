import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

import '../models/album.dart';
import '../models/artist.dart';
import '../models/explore.dart';
import '../models/lyrics.dart';
import '../models/playlist.dart';
import '../models/artist_names.dart';
import '../models/track.dart';
import 'stream_resolver.dart';

/// Shared, mutable cookie value read by [_CookieHttpClient] on every
/// request. Updating the login is just a string assignment — the client
/// is never recreated, so in-flight requests can't hit a closed client.
class _CookieState {
  String value = '';
}

/// An [http.BaseClient] that adds a YouTube cookie to every request.
///
/// YouTube serves full-length streams to signed-in sessions; anonymous
/// clients flagged by the anti-bot get ~1 MiB truncated streams (songs
/// stop after ~1 minute).
class _CookieHttpClient extends http.BaseClient {
  final _CookieState state;
  final http.Client _inner = http.Client();

  _CookieHttpClient(this.state);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (state.value.isNotEmpty && !request.headers.containsKey('Cookie')) {
      request.headers['Cookie'] = state.value;
    }
    return _inner.send(request);
  }
}

/// Searches YouTube Music and extracts playable audio streams.
///
/// Search goes through YouTube Music's InnerTube JSON API so that real
/// songs (like on Apple Music/Spotify) come first instead of random
/// videos. Artist/album/playlist pages use the `browse` endpoint and
/// "up next" suggestions use the `next` endpoint. Lyrics come from
/// LRCLIB (free, no key, LRC format with timestamps).
/// A structured search result, split into the sections used by the major
/// music apps: artists, songs, albums and playlists.
class SearchSections {
  final List<Track> songs;
  final List<AlbumCard> artists;
  final List<AlbumCard> albums;
  final List<AlbumCard> playlists;

  /// Videos: remixes and tracks released only on YouTube, which aren't among
  /// the songs (see [Track.isVideo]).
  final List<Track> videos;

  /// The top search result is a video: the page puts videos before songs,
  /// because that's where what you were looking for is.
  final bool topIsVideo;

  const SearchSections({
    this.songs = const [],
    this.artists = const [],
    this.albums = const [],
    this.playlists = const [],
    this.videos = const [],
    this.topIsVideo = false,
  });

  bool get isEmpty =>
      songs.isEmpty &&
      artists.isEmpty &&
      albums.isEmpty &&
      playlists.isEmpty &&
      videos.isEmpty;
}

class YouTubeService {
  final _CookieState _cookieState = _CookieState();

  YouTubeService({
    Map<String, Duration>? initialDurationCache,
    Future<void> Function(String id, Duration d)? onDurationResolved,
    Future<void> Function(List<Track> tracks)? onTracksSeen,
    Map<String, String>? initialAudioIds,
    Map<String, Track>? initialSongVersions,
    Future<void> Function(String id, String audioId, Track? song)?
    onAudioIdResolved,
    String? cookie,
  }) : _onDurationResolved = onDurationResolved,
       _onTracksSeen = onTracksSeen,
       _onAudioIdResolved = onAudioIdResolved {
    if (initialDurationCache != null) {
      _durationCache.addAll(initialDurationCache);
    }
    if (initialAudioIds != null) _audioIds.addAll(initialAudioIds);
    if (initialSongVersions != null) _songs.addAll(initialSongVersions);
    _cookieState.value = cookie?.trim() ?? '';
    // The client reads the shared cookie state on every request, so
    // changing the login never requires recreating (and closing) the
    // YoutubeExplode instance — that used to throw ClientClosedException
    // on requests that were in flight when the login changed.
    _yt = yt.YoutubeExplode(
      httpClient: yt.YoutubeHttpClient(_CookieHttpClient(_cookieState)),
    );
  }

  /// The login cookie used for stream requests (nullable when not set).
  String? get cookie => _cookieState.value.isEmpty ? null : _cookieState.value;

  /// Updates the login cookie without touching the underlying client.
  void setCookie(String? value) {
    _cookieState.value = value?.trim() ?? '';
  }

  late final yt.YoutubeExplode _yt;

  /// Resolves and validates playable audio URLs directly via the
  /// InnerTube player endpoints. Every candidate URL is probed with
  /// ranged GETs (offset 0 AND past the ~1 MiB anti-bot window) before
  /// being handed to the player, so flagged/truncating sources fall
  /// through to the next client instead of dying mid-song.
  late final StreamResolver _resolver = StreamResolver(
    cookieProvider: () => cookie,
    potProvider: _potProvider,
    webVisitorDataProvider: _webVdProvider,
  );

  /// poToken generator injected after the service is created (PotService
  /// needs flutter_riverpod and is wired up by the provider).
  Future<String?> Function(String contentBinding)? _potProvider;
  Future<String?> Function()? _webVdProvider;

  set potProvider(Future<String?> Function(String contentBinding)? fn) =>
      _potProvider = fn;

  set webVisitorDataProvider(Future<String?> Function()? fn) =>
      _webVdProvider = fn;

  /// Access to the resolver for the preloader (full download).
  StreamResolver get resolver => _resolver;

  /// Resolves a validated audio source for [videoId] (progressive URL
  /// or HLS manifest), or null when every client fails validation.
  Future<ResolvedStream?> resolveAudio(
    String videoId, {
    int attempt = 0,
    bool preferHls = false,
  }) {
    return _resolver.resolve(videoId, attempt: attempt, preferHls: preferHls);
  }

  /// The stream of the music video [videoId]: muted for the animated cover,
  /// or with its audio for watching it.
  Future<ResolvedStream?> resolveVideo(
    String videoId, {
    StreamKind kind = StreamKind.videoOnly,
  }) => _resolver.resolve(videoId, kind: kind);

  /// The official music video of a track, or null if there isn't one.
  ///
  /// If the track is already a video (a music video saved in favorites),
  /// that's it. Otherwise it's searched with the "Videos" filter: only
  /// official music videos (OMV), with the same title and the same artist —
  /// a "slowed + reverb" video or a lyric video from some random channel
  /// isn't the track's music video. Answers, even the "there isn't one"
  /// ones, are remembered for the session: the animated cover asks on every
  /// open.
  Future<String?> musicVideoFor(Track track) async {
    if (_musicVideos.containsKey(track.id)) return _musicVideos[track.id];
    // A video found among the videos is its own video.
    if (track.isVideo) return _musicVideos[track.id] = track.id;
    try {
      final audio = await audioIdFor(track.id);
      if (audio != track.id) return _musicVideos[track.id] = track.id;
      final artist = primaryArtist(track.author);
      final data = await _post(_musicSearchUrl, {
        'context': _context,
        'query':
            '$artist ${songTitleKey(track.title, artist: artist, raw: true)}',
        'params': _videosFilter,
      });
      final tabs =
          data['contents']?['tabbedSearchResultsRenderer']?['tabs'] as List?;
      final sections =
          (tabs == null || tabs.isEmpty
                  ? null
                  : (tabs[0]
                        as Map)['tabRenderer']?['content']?['sectionListRenderer']?['contents'])
              as List? ??
          const [];
      final want = songTitleKey(track.title, artist: artist, loose: true);
      final who = _plain(artist);
      for (final section in sections) {
        final items =
            (section as Map)['musicShelfRenderer']?['contents'] as List? ??
            const [];
        for (final item in items) {
          final r = (item as Map)['musicResponsiveListItemRenderer'];
          final id = r?['playlistItemData']?['videoId'] as String?;
          if (r == null || id == null || _musicVideoType(r) != _omv) continue;
          final title = _flexText(r, 0) ?? '';
          final by = _runs(
            ((r['flexColumns'] as List?)?.elementAtOrNull(1)
                as Map?)?['musicResponsiveListItemFlexColumnRenderer']?['text'],
          ).map((m) => (m as Map)['text'] ?? '').join();
          if (songTitleKey(title, artist: artist, loose: true) != want)
            continue;
          if (!_plain(by).contains(who)) continue;
          return _musicVideos[track.id] = id;
        }
      }
      return _musicVideos[track.id] = null;
    } catch (e) {
      developer.log('Music video not found for ${track.id}: $e');
      return null;
    }
  }

  final Map<String, String?> _musicVideos = {};

  /// Called whenever a duration is resolved, so the caller can persist it.
  final Future<void> Function(String id, Duration d)? _onDurationResolved;

  /// Called with every group of tracks just read from the network.
  ///
  /// What's in favorites and playlists is a copy taken the day you saved
  /// them: when the parsing improves — square covers instead of the frame,
  /// titles without the doubled feat, the full name of the guests — that
  /// copy stays behind forever. Here the tracks pass through anyway, so
  /// updating it costs no extra
  /// request.
  final Future<void> Function(List<Track> tracks)? _onTracksSeen;

  /// Reports the tracks read and returns them, so it can be slipped into a
  /// `return` without breaking the flow.
  List<Track> _seen(List<Track> tracks) {
    // A video already recognized goes out dressed as a song. Also toward the
    // saved copies: without that, every time a chart brought the video back,
    // its "(Official Video)" title took the place of the clean one.
    final out = _songs.isEmpty ? tracks : tracks.map(dressed).toList();
    if (out.isNotEmpty) unawaited(_onTracksSeen?.call(out) ?? Future.value());
    return out;
  }

  static const _musicSearchUrl = 'https://music.youtube.com/youtubei/v1/search';
  static const _browseUrl = 'https://music.youtube.com/youtubei/v1/browse';
  static const _playerUrl = 'https://music.youtube.com/youtubei/v1/player';
  static const _nextUrl = 'https://music.youtube.com/youtubei/v1/next';
  static const _suggestUrl =
      'https://suggestqueries-clients6.youtube.com/complete/search';
  static const _lrclibUrl = 'https://lrclib.net/api/search';

  static const _context = {
    'client': {
      'clientName': 'WEB_REMIX',
      'clientVersion': '1.20240801.01.00',
      // English language, country unchanged: 'hl' decides which language
      // YouTube Music writes plays, monthly listeners and subtitles in, 'gl'
      // decides *which* music it shows you. Changing the second one too
      // would move charts and releases to another market.
      'hl': 'en',
      'gl': 'IT',
    },
  };

  // ---------------------------------------------------------------------
  // Search
  // ---------------------------------------------------------------------

  /// Searches YouTube Music and splits the results into the sections used by
  /// major music apps: artists, songs, albums and playlists.
  Future<SearchSections> search(String query) async {
    // The videos apart, with the "Videos" filter, together with the search
    // for everything: that one brings one or two among the songs, the
    // filter about twenty.
    final moreVideos = searchVideos(query).catchError((Object e) {
      developer.log('Search videos not read: $e');
      return <Track>[];
    });
    final data = await _post(_musicSearchUrl, {
      'context': _context,
      'query': query,
    });
    final tabs =
        data['contents']?['tabbedSearchResultsRenderer']?['tabs'] as List?;
    final content = tabs == null || tabs.isEmpty
        ? null
        : (tabs[0] as Map)['tabRenderer']?['content'] as Map?;
    final sections =
        content?['sectionListRenderer']?['contents'] as List? ?? const [];

    final songs = <Track>[];
    final artists = <AlbumCard>[];
    final albums = <AlbumCard>[];
    final playlists = <AlbumCard>[];
    final videos = <Track>[];
    var topIsVideo = false;
    final seen = <String>{};

    void addCard(List<AlbumCard> list, AlbumCard card) {
      if (seen.add(card.browseId)) list.add(card);
    }

    for (final section in sections) {
      final s = section as Map;

      // The "top result" card: for artist queries it IS the artist (the
      // shelf carries the name, browseId and thumbnail; items are top songs).
      final card = s['musicCardShelfRenderer'];
      if (card != null) {
        // The top result can also be a track or a video to play: then it
        // has a watchEndpoint and not a browseEndpoint, and before it was
        // thrown away — for "ninja gaiden deko" it was exactly the video
        // being searched for.
        final watched = _cardTrack(card as Map);
        if (watched != null) {
          if (watched.isVideo) {
            videos.add(watched);
            topIsVideo = true;
          } else {
            songs.add(watched);
          }
          continue;
        }
        final browseId =
            card['onTap']?['browseEndpoint']?['browseId'] as String?;
        final cardTitle = _text(card['title']);
        if (browseId != null &&
            cardTitle != null &&
            cardTitle.trim().isNotEmpty) {
          // Shelf thumbnail, falling back to the first item's thumbnail.
          String? itemThumb;
          final cardItems = card['contents'] as List? ?? const [];
          for (final ci in cardItems) {
            final r = (ci as Map)['musicResponsiveListItemRenderer'];
            if (r != null) {
              itemThumb = _itemThumb(r);
              break;
            }
          }
          final thumb = _thumbUrl(card['thumbnail']) ?? itemThumb ?? '';
          if (seen.add(browseId)) {
            artists.insert(
              0,
              AlbumCard(
                browseId: browseId,
                title: cardTitle,
                subtitle: 'Artist',
                thumbnailUrl: thumb,
              ),
            );
          }
        }
        continue;
      }

      final itemSection = s['itemSectionRenderer'];
      if (itemSection == null) continue;
      final items = itemSection['contents'] as List? ?? const [];
      for (final item in items) {
        final r = (item as Map)['musicResponsiveListItemRenderer'];
        if (r == null) continue;

        final flex = r['flexColumns'] as List? ?? const [];
        final title = _flexText(r, 0) ?? '';
        final subtitleRuns = flex.length > 1
            ? _runs(
                (flex[1]
                    as Map)['musicResponsiveListItemFlexColumnRenderer']?['text'],
              )
            : const <dynamic>[];

        // The first meaningful run of the second column is the item type:
        // "Brano", "Artista", "Album", "Playlist", "Video", …
        String? type;
        for (final run in subtitleRuns) {
          final t = (run as Map)['text'] as String?;
          if (t != null && t.trim() != '•' && t.trim().isNotEmpty) {
            type = t.trim();
            break;
          }
        }
        final typeLower = (type ?? '').toLowerCase();

        final videoId = r['playlistItemData']?['videoId'] as String?;
        final browseId =
            r['navigationEndpoint']?['browseEndpoint']?['browseId'] as String?;

        // The type arrives translated: with hl='en' it's "Song", not "Brano".
        // Both languages are accepted because it costs nothing and an
        // answer in Italian — a cache, a fallback — must not silently make
        // half the results disappear.
        if ((typeLower.contains('song') || typeLower.contains('brano')) &&
            videoId != null) {
          // Second column is "Brano • Artista • Album • Anno": each run may
          // carry a browseEndpoint. The first navigable one is the artist
          // (author+artistId), the second is the album (albumName+albumId).
          String? author;
          String? artistId;
          String? albumName;
          String? albumId;
          var artistSeen = false;
          for (final run in subtitleRuns) {
            final rowRun = run as Map;
            final text = rowRun['text'] as String?;
            final bid =
                rowRun['navigationEndpoint']?['browseEndpoint']?['browseId']
                    as String?;
            if (text != null && text.trim() != '•' && text.trim().isNotEmpty) {
              if (bid != null && !artistSeen) {
                author = text.trim();
                artistId = bid;
                artistSeen = true;
              } else if (bid != null && artistSeen && albumId == null) {
                albumName = text.trim();
                albumId = bid;
              } else if (author == null) {
                author = text.trim();
              }
            }
          }
          _noteIfSong(r, videoId);
          songs.add(
            Track(
              id: videoId,
              title: _cleanTitle(title),
              author: author ?? 'Unknown',
              duration: _durationFromCache(videoId),
              thumbnailUrl:
                  _itemThumb(r) ??
                  'https://img.youtube.com/vi/$videoId/hqdefault.jpg',
              artistId: artistId,
              albumId: albumId,
              albumName: albumName,
              isExplicit: _isExplicit(r),
            ),
          );
        } else if (typeLower.startsWith('video') && videoId != null) {
          final v = _videoRow(r, videoId);
          if (v != null) videos.add(v);
        } else if ((typeLower.contains('artist') ||
                typeLower.contains('artista')) &&
            browseId != null) {
          addCard(
            artists,
            AlbumCard(
              browseId: browseId,
              title: title,
              subtitle: 'Artist',
              thumbnailUrl: _itemThumb(r) ?? '',
            ),
          );
        } else if (typeLower.contains('album') && browseId != null) {
          addCard(
            albums,
            AlbumCard(
              browseId: browseId,
              title: title,
              subtitle: _joinedRuns(subtitleRuns) ?? '',
              thumbnailUrl: _itemThumb(r) ?? '',
            ),
          );
        } else if (typeLower.contains('playlist') && browseId != null) {
          addCard(
            playlists,
            AlbumCard(
              browseId: browseId,
              title: title,
              subtitle: _joinedRuns(subtitleRuns) ?? '',
              thumbnailUrl: _itemThumb(r) ?? '',
            ),
          );
        }
      }
    }

    // First those from the search for everything, in its order, then the
    // others from the filter; only one per id.
    // Those already present take the duration from the filter, which the
    // search for everything doesn't write.
    final at = {for (final (i, v) in videos.indexed) v.id: i};
    for (final v in await moreVideos) {
      final i = at[v.id];
      if (i != null) {
        if (videos[i].duration == null && v.duration != null) {
          videos[i] = videos[i].copyWith(duration: v.duration);
        }
        continue;
      }
      if (videos.length >= _maxSearchVideos) continue;
      at[v.id] = videos.length;
      videos.add(v);
    }

    // Not dressed as songs like the others (see [_seen]): here the video
    // itself was being searched for, and it must stay itself in the row of
    // videos.
    if (videos.isNotEmpty) {
      unawaited(_onTracksSeen?.call(videos) ?? Future.value());
    }
    return SearchSections(
      songs: songs,
      artists: artists,
      albums: albums,
      playlists: playlists,
      videos: videos,
      topIsVideo: topIsVideo,
    );
  }

  /// How many videos the search shows: a scrolling row, not a page.
  static const _maxSearchVideos = 12;

  /// The videos for [query], from YouTube Music's "Videos" filter.
  Future<List<Track>> searchVideos(String query) async {
    final data = await _post(_musicSearchUrl, {
      'context': _context,
      'query': query,
      'params': _videosFilter,
    });
    final tabs =
        data['contents']?['tabbedSearchResultsRenderer']?['tabs'] as List?;
    final sections =
        (tabs == null || tabs.isEmpty
                ? null
                : (tabs[0]
                      as Map)['tabRenderer']?['content']?['sectionListRenderer']?['contents'])
            as List? ??
        const [];
    final out = <Track>[];
    for (final section in sections) {
      final items =
          (section as Map)['musicShelfRenderer']?['contents'] as List? ??
          const [];
      for (final item in items) {
        final r = (item as Map)['musicResponsiveListItemRenderer'];
        final id = r?['playlistItemData']?['videoId'] as String?;
        if (r == null || id == null) continue;
        final v = _videoRow(r as Map, id);
        if (v != null) out.add(v);
      }
    }
    return out;
  }

  /// A video row: the title in the first column, in the second the channel
  /// (or the artist, for official music videos), the views and the
  /// duration — "Video • De'Ko • 153K views" in the search for everything,
  /// "De'Ko • 153K views • 2:08" with the filter.
  Track? _videoRow(Map r, String videoId) {
    final title = _flexText(r, 0);
    if (title == null || title.trim().isEmpty) return null;
    final flex = r['flexColumns'] as List? ?? const [];
    final runs = [
      for (var c = 1; c < flex.length; c++)
        ..._runs(
          (flex[c]
              as Map)['musicResponsiveListItemFlexColumnRenderer']?['text'],
        ),
    ];
    return _videoTrack(
      videoId,
      title: title,
      runs: runs,
      thumbnail: _itemThumb(r),
      explicit: _isExplicit(r),
      official: _musicVideoType(r) == _omv,
    );
  }

  /// The track or video of the top result card, if it's one to play and not
  /// an artist or an album to open.
  Track? _cardTrack(Map card) {
    final watch = card['onTap']?['watchEndpoint'] as Map?;
    final videoId = watch?['videoId'] as String?;
    final title = _text(card['title']);
    if (videoId == null || title == null || title.trim().isEmpty) return null;
    final type =
        watch?['watchEndpointMusicSupportedConfigs']?['watchEndpointMusicConfig']?['musicVideoType']
            as String?;
    final runs = (card['subtitle']?['runs'] as List?) ?? const [];
    final thumb = _thumbUrl(card['thumbnail']);
    if (type == _atv) {
      _audioIds.putIfAbsent(videoId, () => videoId);
      final v = _videoTrack(
        videoId,
        title: title,
        runs: runs,
        thumbnail: thumb,
        official: true,
      );
      return v == null
          ? null
          : Track(
              id: v.id,
              title: v.title,
              author: v.author,
              duration: v.duration,
              thumbnailUrl: v.thumbnailUrl,
              artistId: v.artistId,
            );
    }
    return _videoTrack(
      videoId,
      title: title,
      runs: runs,
      thumbnail: thumb,
      official: type == _omv,
    );
  }

  /// A video [Track] from the text pieces under the title: the word "Video"
  /// and the dots are skipped, the first name (with its page, if it has
  /// one) is who published it, then views and duration.
  Track? _videoTrack(
    String videoId, {
    required String title,
    required List<dynamic> runs,
    String? thumbnail,
    bool explicit = false,

    /// An official music video: whoever published it is the artist, and
    /// their page opens. The channel of someone who uploaded any random
    /// video isn't an artist page.
    bool official = false,
  }) {
    String? author, artistId, views;
    Duration? duration;
    for (final run in runs) {
      final m = run as Map;
      final text = (m['text'] as String? ?? '').trim();
      if (text.isEmpty || text == '•') continue;
      final low = text.toLowerCase();
      if (author == null &&
          (low == 'video' || low == 'song' || low == 'brano')) {
        continue;
      }
      if (RegExp(r'^\d+(:\d{2}){1,2}$').hasMatch(text)) {
        duration = _parseDuration(text);
      } else if (RegExp(
        r'(views|visualizzazioni|plays|riproduzioni)$',
      ).hasMatch(low)) {
        views = text;
      } else if (author == null) {
        author = text;
        if (official) {
          artistId =
              m['navigationEndpoint']?['browseEndpoint']?['browseId']
                  as String?;
        }
      }
    }
    if (duration != null) _durationCache.putIfAbsent(videoId, () => duration!);
    return Track(
      id: videoId,
      title: _cleanTitle(title),
      author: author ?? 'Unknown',
      duration: duration ?? _durationFromCache(videoId),
      thumbnailUrl:
          thumbnail ?? 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
      artistId: artistId,
      plays: views,
      isExplicit: explicit,
      isVideo: true,
    );
  }

  // ---------------------------------------------------------------------
  // The song, not the music video

  /// The search's "Songs" filter: only tracks, no videos.
  static const _songsFilter = 'EgWKAQIIAWoKEAkQBRAKEAMQBA==';

  /// YouTube Music's search "Videos" filter: the same schema as the songs
  /// one, verified on a real request.
  static const _videosFilter = 'EgWKAQIQAWoKEAkQChAFEAMQBA==';

  /// For each id already checked, the id to take the audio from: itself if
  /// it's a song, its song version if it's a music video.
  final Map<String, String> _audioIds = {};

  /// For each music video with a song version, that version's data: title,
  /// performers, cover, album, duration. With the music video's id, so they
  /// can be laid over the saved track without it changing identity.
  final Map<String, Track> _songs = {};

  final Map<String, Future<String>> _audioIdsInflight = {};
  final Future<void> Function(String id, String audioId, Track? song)?
  _onAudioIdResolved;

  /// The already known audio id, without asking the network anything.
  String knownAudioId(String videoId) => _audioIds[videoId] ?? videoId;

  /// [track] dressed as a song, if it's an already recognized music video.
  ///
  /// Not just the audio: title and cover too. "Sfera Ebbasta - Lontano
  /// (Official Video)" with a frame cropped to a square becomes "Lontano"
  /// with the record's cover — and the real duration, which is that of the
  /// audio that will play.
  Track dressed(Track track) {
    final song = _songs[track.id];
    return song == null ? track : track.refreshedFrom(song);
  }

  /// The song version of [track], searching for it if it isn't known.
  ///
  /// Nothing if it isn't a music video, or if no equal song exists. For
  /// library cleanup: an already checked track costs nothing.
  Future<Track?> songVersionFor(Track track) async {
    if (_songs[track.id] != null) return dressed(track);
    final known = _audioIds[track.id];
    if (known == track.id) return null;
    // A match remembered before the song's data was saved too: it's redone,
    // once, to get them.
    if (known != null) _audioIds.remove(track.id);
    await audioIdFor(track.id);
    return _songs[track.id] == null ? null : dressed(track);
  }

  /// Where to take the audio of [videoId] from.
  ///
  /// YouTube Music has two versions of almost every track: the song (ATV,
  /// the record's audio) and the video — the music video (OMV) or a
  /// channel's upload (UGC, the various "Official Audio") — with intros,
  /// spoken scenes and effects that aren't on the record. Charts, user
  /// playlists and radios often carry the video: PinkPantheress's "Romeo"
  /// in favorites was "Romeo (Official Video)". The web app resolves it
  /// with the Song/Video switch, but the counterpart only reaches those
  /// who are signed in: here it's searched among the tracks with the same
  /// title and artist.
  ///
  /// The track's id doesn't change: favorites, playlists and statistics
  /// stay its own, only where the sound comes from changes. If something
  /// goes wrong, what's there is played, as before; and only certain
  /// answers are remembered, so a network error doesn't stay written
  /// forever.
  Future<String> audioIdFor(String videoId) {
    final known = _audioIds[videoId];
    if (known != null) return Future.value(known);
    return _audioIdsInflight[videoId] ??= _lookupAudioId(videoId)
        .timeout(const Duration(seconds: 6), onTimeout: () => videoId)
        // Braces, not an arrow: the arrow would return the removed value,
        // i.e. this very future, and whenComplete would wait for it —
        // a future waiting for itself never finishes.
        .whenComplete(() {
          _audioIdsInflight.remove(videoId);
        });
  }

  Future<String> _lookupAudioId(String videoId) async {
    try {
      final data = await _post(_nextUrl, {
        'context': _context,
        'videoId': videoId,
        'isAudioOnly': true,
      });
      final contents =
          data['contents']?['singleColumnMusicWatchNextResultsRenderer']?['tabbedRenderer']?['watchNextTabbedResultsRenderer']?['tabs']?[0]?['tabRenderer']?['content']?['musicQueueRenderer']?['content']?['playlistPanelRenderer']?['contents']
              as List? ??
          const [];
      Map? me;
      for (final item in contents) {
        final r = (item as Map)['playlistPanelVideoRenderer'];
        if (r != null && r['videoId'] == videoId) me = r;
      }
      if (me == null) return videoId;
      final type =
          me['navigationEndpoint']?['watchEndpoint']?['watchEndpointMusicSupportedConfigs']?['watchEndpointMusicConfig']?['musicVideoType'];
      if (type != _omv && type != _ugc) {
        await _rememberAudioId(videoId, videoId, null);
        return videoId;
      }
      final title = _runsText(me['title']) ?? '';
      final byline = me['shortBylineText'] ?? me['longBylineText'];
      final artist =
          (byline?['runs'] as List?)?.first?['text'] as String? ?? '';
      final song = await _songVersionOf(title, artist);
      developer.log('Video $videoId "$title" -> song ${song?.id ?? '-'}');
      if (song == null) {
        await _rememberAudioId(videoId, videoId, null);
        return videoId;
      }
      // The song's data, but with the video's id: that's what the saved
      // tracks have, and it's what must stay.
      final dressing = song.copyWith(id: videoId);
      await _rememberAudioId(videoId, song.id, dressing);
      // The saved copies are redressed right away, not at the next launch.
      unawaited(_onTracksSeen?.call([dressing]) ?? Future.value());
      return song.id;
    } catch (e) {
      developer.log('Song version not found for $videoId: $e');
      return videoId;
    }
  }

  Future<void> _rememberAudioId(String id, String audioId, Track? song) async {
    _audioIds[id] = audioId;
    if (song != null) _songs[id] = song;
    await _onAudioIdResolved?.call(id, audioId, song);
  }

  Future<Track?> _songVersionOf(String title, String artist) async {
    final (candidates, rows) = await _searchSongs(
      '$artist ${songTitleKey(title, artist: artist, raw: true)}',
    );
    final picked = pickSongVersion(title, artist, candidates);
    return picked == null ? null : rows[picked];
  }

  /// The YouTube Music track matching one from another catalog, for
  /// importing a library (Apple Music): null if there isn't one with
  /// certainty. See [pickCatalogSong] for what counts as "the same".
  Future<Track?> findCatalogSong(
    String title,
    String artist, {
    Duration? duration,
    String? query,
  }) async {
    final (candidates, rows) = await _searchSongs(
      query ?? '${primaryArtist(artist)} ${stripFeaturing(title)}',
    );
    final picked = pickCatalogSong(title, artist, duration, [
      for (final c in candidates)
        (candidate: c, duration: rows[c.id]?.duration),
    ]);
    return picked == null ? null : rows[picked];
  }

  /// The songs of a search with the Songs filter, in YouTube Music's order:
  /// for picking by hand when the automatic comparison isn't enough.
  Future<List<Track>> searchSongs(String query) async {
    final (candidates, rows) = await _searchSongs(query);
    return [for (final c in candidates) rows[c.id]!];
  }

  /// The "song" rows of a search with the Songs filter.
  Future<(List<SongCandidate>, Map<String, Track>)> _searchSongs(
    String query,
  ) async {
    final data = await _post(_musicSearchUrl, {
      'context': _context,
      'query': query,
      'params': _songsFilter,
    });
    final tabs =
        data['contents']?['tabbedSearchResultsRenderer']?['tabs'] as List?;
    final sections =
        (tabs == null || tabs.isEmpty
                ? null
                : (tabs[0]
                      as Map)['tabRenderer']?['content']?['sectionListRenderer']?['contents'])
            as List? ??
        const [];
    final candidates = <SongCandidate>[];
    final rows = <String, Track>{};
    for (final section in sections) {
      final items =
          (section as Map)['musicShelfRenderer']?['contents'] as List? ??
          const [];
      for (final item in items) {
        final r = (item as Map)['musicResponsiveListItemRenderer'];
        final id = r?['playlistItemData']?['videoId'] as String?;
        if (r == null || id == null) continue;
        if (_musicVideoType(r) != _atv) continue;
        final song = _songRow(r, id);
        rows[id] = song;
        candidates.add((id: id, title: song.title, artists: song.author));
      }
    }
    return (candidates, rows);
  }

  /// The title without the guests: "After the Storm (feat. Tyler, The
  /// Creator)" becomes "After the Storm".
  ///
  /// Apple writes them in the title, YouTube Music often only among the
  /// performers: comparing the full titles the same track wouldn't be
  /// recognized.
  static String stripFeaturing(String title) => title
      .replaceAll(
        RegExp(
          r'\s*[\(\[]\s*(feat\.?|ft\.?|featuring|with)\s[^\)\]]*[\)\]]',
          caseSensitive: false,
        ),
        '',
      )
      .replaceAll(RegExp(r'\s+(feat\.?|ft\.?)\s.*$', caseSensitive: false), '')
      .trim();

  /// The first performer: "Yeat & BNYX®" -> "Yeat".
  static String primaryArtist(String artist) => artist
      .split(RegExp(r'\s*(?:,|&|\bx\b|\bfeat\.?|\bwith\b)\s*'))
      .first
      .trim();

  /// Which candidate is the same track as one from another catalog.
  ///
  /// Same title (without guests or editions like "Radio Edit"), same first
  /// performer, and — when both state it — duration within [tolerance]:
  /// the duration is what rules out live, extended versions and remixes
  /// with the same name. The exact title first, then the one without
  /// edition.
  static String? pickCatalogSong(
    String title,
    String artist,
    Duration? duration,
    List<({SongCandidate candidate, Duration? duration})> candidates, {
    Duration tolerance = const Duration(seconds: 10),
  }) {
    final who = _plain(primaryArtist(artist));
    bool closeEnough(Duration? d) =>
        duration == null || d == null || (d - duration).abs() <= tolerance;
    for (final loose in [false, true]) {
      final want = songTitleKey(stripFeaturing(title), loose: loose);
      if (want.isEmpty) return null;
      for (final (:candidate, duration: d) in candidates) {
        final key = songTitleKey(stripFeaturing(candidate.title), loose: loose);
        if (key != want) continue;
        // Both ways: "Marina and The Diamonds" on Apple is "MARINA" on
        // YouTube Music, the same artist renamed. The reverse direction
        // only holds for names that aren't very short, and the duration
        // checks.
        final theirs = _plain(primaryArtist(candidate.artists));
        final sameArtist =
            who.isEmpty ||
            _plain(candidate.artists).contains(who) ||
            (theirs.length >= 4 && who.contains(theirs) && d != null);
        if (!sameArtist) continue;
        if (!closeEnough(d)) continue;
        return candidate.id;
      }
    }
    return null;
  }

  /// A "Songs" search row: "Title" and below it
  /// "Performers • Album • 2:35", each name with its link.
  Track _songRow(Map r, String id) {
    final flex = r['flexColumns'] as List? ?? const [];
    final runs = flex.length > 1
        ? _runs(
            (flex[1]
                as Map)['musicResponsiveListItemFlexColumnRenderer']?['text'],
          )
        : const <dynamic>[];
    // The pieces separated by " • ": the first is the performers (also
    // several runs, "A & B"), then the album, last the duration.
    final parts = <List<Map>>[[]];
    for (final run in runs) {
      final m = run as Map;
      if ((m['text'] as String?)?.trim() == '•') {
        parts.add([]);
      } else {
        parts.last.add(m);
      }
    }
    String? idOf(Map run) =>
        run['navigationEndpoint']?['browseEndpoint']?['browseId'] as String?;
    String? artistId;
    String? albumId;
    String? albumName;
    for (final run in parts.first) {
      artistId ??= idOf(run);
    }
    for (final part in parts.skip(1)) {
      for (final run in part) {
        final bid = idOf(run);
        if (bid != null && bid.startsWith('MPRE')) {
          albumId = bid;
          albumName = (run['text'] as String?)?.trim();
        }
      }
    }
    final last = parts.length > 1
        ? parts.last.map((m) => m['text'] ?? '').join().trim()
        : null;
    final author = parts.first.map((m) => m['text'] ?? '').join().trim();
    return Track(
      id: id,
      title: _cleanTitle(_flexText(r, 0)),
      author: author.isEmpty ? 'Unknown' : author,
      duration: _parseDuration(last),
      thumbnailUrl:
          _itemThumb(r) ?? 'https://img.youtube.com/vi/$id/hqdefault.jpg',
      artistId: artistId,
      albumId: albumId,
      albumName: albumName,
      isExplicit: _isExplicit(r),
    );
  }

  static const _omv = 'MUSIC_VIDEO_TYPE_OMV';
  static const _ugc = 'MUSIC_VIDEO_TYPE_UGC';
  static const _atv = 'MUSIC_VIDEO_TYPE_ATV';

  /// The type of a list row, from the play button on the cover.
  String? _musicVideoType(Map r) =>
      r['overlay']?['musicItemThumbnailOverlayRenderer']?['content']?['musicPlayButtonRenderer']?['playNavigationEndpoint']?['watchEndpoint']?['watchEndpointMusicSupportedConfigs']?['watchEndpointMusicConfig']?['musicVideoType']
          as String?;

  /// A row that declares itself a song needs no checks: it's marked right
  /// away, and its first play costs no request.
  void _noteIfSong(Map r, String videoId) {
    if (_musicVideoType(r) == _atv)
      _audioIds.putIfAbsent(videoId, () => videoId);
  }

  /// The song matching the music video, among the search results.
  ///
  /// The same title, minus what describes the video, and the same artist.
  /// Equal and not "similar": "Romeo + Rachel Chinouriri" is another
  /// track, and playing the wrong version would be worse than the video.
  static String? pickSongVersion(
    String videoTitle,
    String artist,
    List<SongCandidate> candidates,
  ) {
    final who = _plain(artist);
    // First the identical title; only if there isn't one, the same song in
    // an edition of it — "Vento di passione (Radio edit)" by Mina, which has
    // even the music video's duration. In the reverse order, where there
    // are both "Romeo" and "Romeo (Radio Edit)", the cut one would win.
    for (final loose in [false, true]) {
      final want = songTitleKey(videoTitle, artist: artist, loose: loose);
      for (final c in candidates) {
        if (songTitleKey(c.title, artist: artist, loose: loose) != want) {
          continue;
        }
        if (!_plain(c.artists).contains(who)) continue;
        return c.id;
      }
    }
    return null;
  }

  /// The title without what describes the video: "(Official Video)",
  /// "[4K]", "Lyric Video", and the artist's name in front when the
  /// channel writes it as "Artist - Title".
  ///
  /// With [raw] it stays readable, for search; without, it's reduced to
  /// lowercase letters and digits, for comparison.
  static String songTitleKey(
    String title, {
    String artist = '',
    bool raw = false,
    bool loose = false,
  }) {
    var t = title.replaceAll(
      RegExp(
        r'\s*[\(\[][^\)\]]*\b(video|visuali[sz]er|lyrics?|audio|official|mv|4k|hd|clip)\b[^\)\]]*[\)\]]',
        caseSensitive: false,
      ),
      '',
    );
    // With [loose] the edition drops too: it's the same song, shortened for
    // radio or taken from the single. Not "remix", "live", "sped up":
    // those are something else to listen to.
    if (loose) {
      t = t.replaceAll(
        RegExp(
          r'\s*[\(\[]\s*(radio edit|radio version|single version|album version)\s*[\)\]]',
          caseSensitive: false,
        ),
        '',
      );
    }
    if (artist.isNotEmpty) {
      t = t.replaceFirst(
        RegExp(
          '^\\s*${RegExp.escape(artist)}\\s*[-–—:]\\s*',
          caseSensitive: false,
        ),
        '',
      );
    }
    return raw ? t.trim() : _plain(t);
  }

  static String _plain(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

  // Cache of video durations, populated lazily (the search API omits them)
  // and persisted through [_onDurationResolved] so it survives restarts.
  final Map<String, Duration> _durationCache = {};

  Duration? _durationFromCache(String videoId) => _durationCache[videoId];

  /// Fetches missing durations for [tracks] and returns an updated list.
  ///
  /// The YTM search API omits durations, so we resolve them from the video
  /// pages after the list is shown. Requests are issued in small batches (3
  /// at a time) with a short pause between batches: firing 10 parallel
  /// requests at once trips YouTube's rate limiting on the device, which
  /// left music-type tracks stuck at "--:--" while direct video lookups
  /// still worked.
  Future<List<Track>> enrichDurations(List<Track> tracks) async {
    final missing = tracks
        .where((t) => t.duration == null)
        .where((t) => !_durationCache.containsKey(t.id))
        .take(15)
        .toList();
    const batchSize = 3;
    for (var i = 0; i < missing.length; i += batchSize) {
      final batch = missing.sublist(
        i,
        (i + batchSize).clamp(0, missing.length),
      );
      await Future.wait(
        batch.map((t) async {
          try {
            final v = await _yt.videos.get(t.id);
            final d = v.duration;
            if (d != null) {
              _durationCache[t.id] = d;
              await _onDurationResolved?.call(t.id, d);
            }
          } catch (e) {
            developer.log('Duration not available for ${t.id}: $e');
          }
        }),
      );
      if (i + batchSize < missing.length) {
        await Future.delayed(const Duration(milliseconds: 350));
      }
    }
    // Single exit point of search, artist tracks and radio queue: reporting
    // them here covers all three.
    return _seen(
      tracks.map((t) {
        final d = _durationCache[t.id];
        return d != null ? t.copyWith(duration: d) : t;
      }).toList(),
    );
  }

  /// Finds REPLACEMENT videoIds for [track]: Google flags individual
  /// videoIds (serves only ~1 MiB or a 403 from byte 0) in a VARYING and
  /// temporary way; each track however almost always has other copies
  /// (album, audio-only, official videos...) some of which serve the whole
  /// stream. Measured in the field: the same song (even the same
  /// artist) has WHOLE copies and CUT copies at the same time.
  Future<List<Track>> alternateVideos(Track track) async {
    try {
      final sections = await search('${track.author} ${track.title}');
      return sections.songs.where((t) => t.id != track.id).take(4).toList();
    } catch (e) {
      developer.log('ALTERNATE error for ${track.title}: $e');
      return const [];
    }
  }

  /// Returns YouTube search suggestions for [query].
  Future<List<String>> getSuggestions(String query) async {
    final uri = Uri.parse(_suggestUrl).replace(
      queryParameters: {
        'client': 'youtube',
        'ds': 'yt',
        'hl': 'en',
        'gl': 'IT',
        'q': query,
      },
    );
    final resp = await http.get(uri).timeout(const Duration(seconds: 8));
    if (resp.statusCode != 200) return const [];

    // The endpoint replies in JSONP form: window.google.ac.h([...]).
    var body = resp.body.trim();
    const prefix = 'window.google.ac.h(';
    if (body.startsWith(prefix)) {
      body = body.substring(prefix.length);
      if (body.endsWith(')')) body = body.substring(0, body.length - 1);
    }

    final decoded = jsonDecode(body) as List<dynamic>;
    final suggestions = decoded.length > 1 ? decoded[1] as List? : null;
    if (suggestions == null) return const [];
    return suggestions
        .map((s) => s is List && s.isNotEmpty ? s[0].toString() : null)
        .whereType<String>()
        .toList();
  }

  // ---------------------------------------------------------------------
  // Pages: artist / album / playlist
  // ---------------------------------------------------------------------

  /// Fetches an artist page (top songs + album/single/playlist carousels).
  Future<ArtistPage> getArtistPage(String browseId) async {
    final data = await _browse(browseId);

    final header =
        data['header']?['musicImmersiveHeaderRenderer'] ?? data['header'];
    final name = _runsText(header?['title']);
    final thumbUrl = _thumbUrl(header?['thumbnail']);

    // "49,7 Mln ascoltatori mensili": it's the only number that says how
    // big an artist is, and we already have it at hand.
    final monthlyListeners = _runsText(header?['monthlyListenerCount']);

    final sections = _sections(data);
    final topSongs = <Track>[];
    final albums = <AlbumCard>[];
    final singles = <AlbumCard>[];
    final playlists = <AlbumCard>[];
    final similar = <AlbumCard>[];
    SectionLink? topSongsMore;
    SectionLink? albumsMore;
    SectionLink? singlesMore;

    for (final section in sections) {
      final shelf = section['musicShelfRenderer'];
      if (shelf != null) {
        topSongsMore ??= _moreLink(
          shelf,
          _runsText(shelf['title']) ?? 'Top songs',
          songs: true,
        );
        final items = shelf['contents'] as List? ?? const [];
        for (final item in items) {
          final r = (item as Map)['musicResponsiveListItemRenderer'];
          if (r == null) continue;
          final videoId = r['playlistItemData']?['videoId'] as String?;
          if (videoId == null) continue;
          final fixed = r['fixedColumns'] as List? ?? const [];
          final durText = _runsText(
            fixed.isNotEmpty
                ? ((fixed[0]
                      as Map)['musicResponsiveListItemFixedColumnRenderer']?['text'])
                : null,
          );
          topSongs.add(
            Track(
              id: videoId,
              title: _cleanTitle(_flexText(r, 0)),
              // Column 1 really names who plays, guests included; the
              // page's name lost all of them except the main one.
              author: _flexTextFull(r, 1) ?? name ?? 'Unknown',
              duration: _parseDuration(durText),
              // The row's cover, not the video's frame: here every track
              // comes from a different record, so it has its own.
              thumbnailUrl:
                  _itemThumb(r) ??
                  'https://img.youtube.com/vi/$videoId/hqdefault.jpg',
              artistId: browseId,
              albumName: _albumNameFrom(r),
              plays: _playsFrom(r),
              isExplicit: _isExplicit(r),
            ),
          );
        }
        continue;
      }

      final carousel = section['musicCarouselShelfRenderer'];
      if (carousel == null) continue;
      final carTitle = _runsText(
        carousel['header']?['musicCarouselShelfBasicHeaderRenderer']?['title'],
      );
      final items = carousel['contents'] as List? ?? const [];
      final cards = <AlbumCard>[];
      // The page type the cards point to, not the section's title:
      // "Ai fan potrebbe anche piacere" changes with the language, while
      // MUSIC_PAGE_TYPE_ARTIST doesn't.
      var pageType = '';
      for (final item in items) {
        final row = (item as Map)['musicTwoRowItemRenderer'];
        if (row == null) continue;
        final nav = row['navigationEndpoint'];
        final browseId = nav?['browseEndpoint']?['browseId'] as String?;
        if (browseId == null) continue;
        pageType =
            nav?['browseEndpoint']?['browseEndpointContextSupportedConfigs']?['browseEndpointContextMusicConfig']?['pageType']
                as String? ??
            pageType;
        cards.add(
          AlbumCard(
            browseId: browseId,
            title: _runsText(row['title']) ?? '',
            subtitle: _runsText(row['subtitle']) ?? '',
            thumbnailUrl: _thumbUrl(row['thumbnailRenderer']) ?? '',
          ),
        );
      }
      final lower = (carTitle ?? '').toLowerCase();
      final header =
          carousel['header']?['musicCarouselShelfBasicHeaderRenderer'];
      if (pageType.contains('ARTIST')) {
        similar.addAll(cards);
      } else if (lower.contains('album')) {
        albums.addAll(cards);
        albumsMore ??= _moreLink(header, carTitle ?? 'Albums');
        // No comparison on a bare 'ep': it was needed when the section
        // was called "Singoli ed EP", but both languages already say
        // "single"/"singol", and in English two letters so common would
        // catch section titles that have nothing to do with it.
      } else if (lower.contains('single') || lower.contains('singol')) {
        singles.addAll(cards);
        singlesMore ??= _moreLink(header, carTitle ?? 'Singles');
      } else if (lower.contains('playlist')) {
        playlists.addAll(cards);
      }
    }

    // The artist browse response omits durations — resolve them lazily.
    final enriched = await enrichDurations(topSongs);

    return ArtistPage(
      browseId: browseId,
      name: name ?? 'Artist',
      thumbnailUrl: thumbUrl,
      topSongs: enriched,
      albums: albums,
      singles: singles,
      playlists: playlists,
      similar: similar,
      monthlyListeners: monthlyListeners,
      topSongsMore: topSongsMore,
      albumsMore: albumsMore,
      singlesMore: singlesMore,
    );
  }

  /// Finds the album containing [videoId] by browsing the artist's albums.
  /// Returns (browseId, title) or null if not found.
  Future<(String, String)?> getAlbumForSong(String videoId) async {
    // Before, the artist's page was downloaded and then EVERY album and
    // single of theirs, looking for the track inside each: dozens of
    // requests, and impossible without an artistId — which radio tracks
    // don't have, and that's why the album never showed up there. The
    // watch-next queue already carries the link in the track's own byline.
    try {
      final data = await _post(_nextUrl, {
        'context': _context,
        'videoId': videoId,
        'playlistId': 'RDAMVM$videoId',
        'isAudioOnly': true,
      });
      final contents =
          data['contents']?['singleColumnMusicWatchNextResultsRenderer']?['tabbedRenderer']?['watchNextTabbedResultsRenderer']?['tabs']?[0]?['tabRenderer']?['content']?['musicQueueRenderer']?['content']?['playlistPanelRenderer']?['contents']
              as List? ??
          const [];
      for (final item in contents) {
        final r = (item as Map)['playlistPanelVideoRenderer'];
        if (r == null) continue;
        final id =
            r['videoId'] as String? ??
            r['navigationEndpoint']?['watchEndpoint']?['videoId'] as String?;
        if (id != videoId) continue;
        return _albumFromByline(r['longBylineText']);
      }
    } catch (e) {
      developer.log('getAlbumForSong failed: $e');
    }
    return null;
  }

  /// Fetches an album page with its track list.
  /// The day an album or a single was released.
  ///
  /// The artist page gives the year at most, and for singles not even
  /// that. The exact date is in the track: the publication of its first
  /// piece on the artist's channel, which is the release day. Two
  /// requests — the record's page and the first track's player — so
  /// whoever uses it keeps it.
  Future<DateTime?> releaseDateOf(String albumBrowseId) async {
    final album = await getAlbumPage(albumBrowseId);
    final first = album.tracks.firstOrNull;
    if (first == null) return null;
    final data = await _post(_playerUrl, {
      'context': _context,
      'videoId': first.id,
    });
    final raw =
        data['microformat']?['microformatDataRenderer']?['publishDate'] ??
        data['microformat']?['microformatDataRenderer']?['uploadDate'];
    return raw is String ? DateTime.tryParse(raw) : null;
  }

  Future<Album> getAlbumPage(String browseId) async {
    final data = await _browse(browseId);

    final mf = data['microformat']?['microformatDataRenderer'];
    final title = _text(mf?['title']) ?? 'Album';
    final description = (mf?['description'] as String?) ?? '';
    final descParts = description
        .split('•')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    // description looks like "Album • Tame Impala": artist is the last part.
    final artist = descParts.isNotEmpty ? descParts.last : '';
    var thumbUrl = _thumbUrl(mf?['thumbnail']) ?? '';

    // Header detail (year, track count)
    final headerSec =
        data['contents']?['twoColumnBrowseResultsRenderer']?['tabs']?[0]?['tabRenderer']?['content']?['sectionListRenderer']?['contents']?[0]?['musicResponsiveHeaderRenderer'];
    final subtitle = _runsJoined(headerSec?['subtitle']);
    // "14 brani • 1 ora e 1 minuto": the total duration is already there,
    // written and translated by YouTube Music. We only showed the track
    // count, which is the less interesting half of the two.
    final secondLine = _runsJoined(headerSec?['secondSubtitle']);
    String? year;
    String? kind;
    if (subtitle != null) {
      final parts = subtitle.split('•').map((s) => s.trim()).toList();
      if (parts.first.isNotEmpty) kind = parts.first;
      if (parts.length > 1) year = parts[1];
    }
    if (headerSec != null && thumbUrl.isEmpty) {
      thumbUrl = _thumbUrl(headerSec?['thumbnail']) ?? '';
    }

    // Tracks
    final shelf =
        data['contents']?['twoColumnBrowseResultsRenderer']?['secondaryContents']?['sectionListRenderer']?['contents']?[0]?['musicShelfRenderer'];
    final tracks = _tracksFromShelf(
      shelf,
      fallbackArtist: artist,
      artistId: null,
      // Every track of the record has the record's cover.
      fallbackThumb: thumbUrl.isEmpty ? null : thumbUrl,
    );

    // The artist's id, when the byline links it: with this the name on the
    // album page opens the right page instead of having to search for it
    // by name.
    final artistLink =
        _artistFromByline(headerSec?['subtitle']) ??
        _artistFromByline(headerSec?['straplineTextOne']);

    return Album(
      browseId: browseId,
      title: title,
      artist: artistLink?.$2 ?? artist,
      artistId: artistLink?.$1,
      year: year,
      kind: kind,
      summary: secondLine,
      thumbnailUrl: thumbUrl,
      tracks: _seen(tracks),
      shelves: _albumShelves(data),
    );
  }

  /// The shelves at the bottom of an album page, wherever they are.
  ///
  /// They're searched in the whole response and not at a fixed path: the
  /// album page has two columns, and the shelves are in the second one,
  /// behind the track list.
  List<(String, List<AlbumCard>)> _albumShelves(Map<String, dynamic> data) {
    final out = <(String, List<AlbumCard>)>[];
    void visit(dynamic node) {
      if (node is Map) {
        final shelf = node['musicCarouselShelfRenderer'];
        if (shelf is Map) {
          final title = _runsText(
            shelf['header']?['musicCarouselShelfBasicHeaderRenderer']?['title'],
          );
          final cards = <AlbumCard>[];
          for (final item in shelf['contents'] as List? ?? const []) {
            final card = _cardFrom(
              (item as Map)['musicTwoRowItemRenderer'],
              '',
            );
            if (card != null) cards.add(card);
          }
          if (title != null && cards.isNotEmpty) out.add((title, cards));
          return;
        }
        node.values.forEach(visit);
      } else if (node is List) {
        node.forEach(visit);
      }
    }

    visit(data['contents']);
    return out;
  }

  /// Fetches a playlist page with its track list.
  Future<Playlist> getPlaylistPage(String browseId) async {
    final data = await _browse(browseId);
    final mf = data['microformat']?['microformatDataRenderer'];
    final title = _text(mf?['title']) ?? 'Playlist';
    final thumbUrl = _thumbUrl(mf?['thumbnail']) ?? '';

    final shelf =
        data['contents']?['twoColumnBrowseResultsRenderer']?['secondaryContents']?['sectionListRenderer']?['contents']?[0]?['musicPlaylistShelfRenderer'];

    final tracks = <Track>[];
    final items = shelf?['contents'] as List? ?? const [];
    for (final item in items) {
      final r = (item as Map)['musicResponsiveListItemRenderer'];
      if (r == null) continue;
      final videoId = r['playlistItemData']?['videoId'] as String?;
      if (videoId == null) continue;
      tracks.add(
        _trackFromItem(
          r,
          videoId,
          fallbackArtist: '',
          fallbackThumb: thumbUrl.isEmpty ? null : thumbUrl,
        ),
      );
    }

    return Playlist(
      browseId: browseId,
      title: title,
      thumbnailUrl: thumbUrl,
      tracks: _seen(tracks),
    );
  }

  /// Fetches suggested songs for a video: the "up next" queue panel when
  /// present, otherwise a fallback search by artist.
  Future<List<Track>> getUpNext(String videoId, {String? artist}) async {
    final tracks = <Track>[];
    try {
      // The videoId alone isn't enough: the `next` endpoint returns the
      // queue only if explicitly asked for the radio built around that
      // track. Without a playlistId it came back empty and the fallback
      // always kicked in, which searches by artist name — and that's why
      // among the "suggested" there were tracks with the same TITLE by
      // different artists instead of related tracks.
      final data = await _post(_nextUrl, {
        'context': _context,
        'videoId': videoId,
        'playlistId': 'RDAMVM$videoId',
        'isAudioOnly': true,
        'enablePersistentPlaylistPanel': true,
        'params': 'wAEB',
      });
      final contents =
          data['contents']?['singleColumnMusicWatchNextResultsRenderer']?['tabbedRenderer']?['watchNextTabbedResultsRenderer']?['tabs']?[0]?['tabRenderer']?['content']?['musicQueueRenderer']?['content']?['playlistPanelRenderer']?['contents']
              as List? ??
          const [];
      for (final item in contents) {
        // Guard for each SINGLE item. Before, the try wrapped the whole loop:
        // a single entry with a field in an unexpected format was enough to
        // abort the parsing and return only the tracks already accumulated.
        // The radio sends 50 and only one arrived.
        try {
          final r = (item as Map)['playlistPanelVideoRenderer'];
          if (r == null) continue;
          final vidRaw =
              r['videoId'] as String? ??
              r['navigationEndpoint']?['watchEndpoint']?['videoId'] as String?;
          if (vidRaw == null || vidRaw == videoId) continue;
          final vid = vidRaw; // skip the current song
          final thumbs = r['thumbnail']?['thumbnails'];
          final thumb = thumbs is List && thumbs.isNotEmpty
              ? (thumbs.last as Map)['url'] as String?
              : null;
          // Duration: the watch-next panel exposes lengthSeconds (int) or
          // a "3:32" text in timeText/lengthText. Without it, it stays --:--.
          // Here the panel doesn't send `lengthSeconds`: the duration
          // arrives as `lengthText`, which is an InnerTube text node
          // (runs/simpleText), not a string. The direct cast to String
          // threw.
          Duration? dur;
          final lenSec = r['lengthSeconds'];
          if (lenSec is num && lenSec > 0) {
            dur = Duration(seconds: lenSec.toInt());
          } else {
            dur = _parseDuration(
              _plainText(r['lengthText']) ?? _plainText(r['timeText']),
            );
          }
          // The album is already in here: taking it now avoids having to
          // search for it later with an extra request.
          final album = _albumFromByline(r['longBylineText']);
          tracks.add(
            Track(
              id: vid,
              title: _cleanTitle(_runsText(r['title'])),
              author: _runsText(r['longBylineText']) ?? 'Unknown',
              albumId: album?.$1,
              albumName: album?.$2,
              isExplicit: _isExplicit(r as Map),
              duration: dur,
              thumbnailUrl:
                  thumb ?? 'https://img.youtube.com/vi/$vid/hqdefault.jpg',
            ),
          );
        } catch (e) {
          developer.log('getUpNext: item skipped: $e');
        }
      }
    } catch (e) {
      developer.log('getUpNext queue failed: $e');
    }

    // Fallback: songs by the same artist.
    if (tracks.isEmpty && artist != null && artist.trim().isNotEmpty) {
      try {
        developer.log('getUpNext: empty queue, falling back to artist search');
        final name = artist.trim().toLowerCase();
        final byArtist = (await search(artist.trim())).songs;
        // Only the tracks BY that artist are kept. Without the filter the
        // search returned anything with a title similar to their name.
        final own = byArtist.where(
          (t) => t.id != videoId && t.author.toLowerCase().contains(name),
        );
        tracks.addAll(
          own.isNotEmpty ? own : byArtist.where((t) => t.id != videoId),
        );
      } catch (e) {
        developer.log('getUpNext search failed: $e');
      }
    }
    // Safety guard: even if lengthSeconds is missing, fill in the missing
    // durations in the background from the video page (same path as search/favorites).
    return enrichDurations(tracks);
  }

  // ---------------------------------------------------------------------
  // Lyrics (LRCLIB for synced LRC, Genius as free fallback)
  // ---------------------------------------------------------------------

  /// Fetches lyrics for a track. Returns null when not found.
  ///
  /// Tries LRCLIB first (free, no key, synced LRC timestamps); when the
  /// song is missing there it falls back to Genius (free web scraping),
  /// which returns plain-text lyrics.
  Future<Lyrics?> getLyrics({
    required String title,
    required String artist,
  }) async {
    try {
      final lrc = await _lrclibLyrics(title: title, artist: artist);
      if (lrc != null) return lrc;
    } catch (e) {
      developer.log('LRCLIB failed: $e');
    }
    try {
      return await _geniusLyrics(title: title, artist: artist);
    } catch (e) {
      developer.log('Genius failed: $e');
      return null;
    }
  }

  Future<Lyrics?> _lrclibLyrics({
    required String title,
    required String artist,
  }) async {
    final uri = Uri.parse(
      _lrclibUrl,
    ).replace(queryParameters: {'track_name': title, 'artist_name': artist});
    final resp = await http.get(uri).timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) return null;
    final list = jsonDecode(resp.body) as List;
    if (list.isEmpty) return null;

    for (final entry in list) {
      final e = entry as Map;
      final raw = e['syncedLyrics'] as String? ?? e['plainLyrics'] as String?;
      if (raw == null || raw.isEmpty) continue;
      return Lyrics.parse(
        raw,
        title: e['trackName'] as String? ?? title,
        artist: e['artistName'] as String? ?? artist,
      );
    }
    return null;
  }

  static const _geniusSearchUrl = 'https://genius.com/api/search/multi';
  static const _browserUA =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36';

  /// Fetches plain-text lyrics from Genius (free, unofficial web scraping).
  Future<Lyrics?> _geniusLyrics({
    required String title,
    required String artist,
  }) async {
    final searchUri = Uri.parse(
      _geniusSearchUrl,
    ).replace(queryParameters: {'q': '$title $artist'});
    final searchResp = await http
        .get(
          searchUri,
          headers: {'User-Agent': _browserUA, 'Accept': 'application/json'},
        )
        .timeout(const Duration(seconds: 10));
    if (searchResp.statusCode != 200) return null;

    final data = jsonDecode(searchResp.body) as Map;
    final sections = (data['response']?['sections'] as List?) ?? const [];

    // Pick the best song hit: exact artist match wins, else the first song.
    String? path;
    String? bestTitle;
    String? bestArtist;
    var bestScore = -1;
    for (final sec in sections) {
      final type = (sec as Map)['type'];
      if (type != 'song' && type != 'top_hit') continue;
      final hits = (sec['hits'] as List?) ?? const [];
      for (final h in hits) {
        final r = (h as Map)['result'] as Map;
        final t = (r['title'] as String?) ?? '';
        final a = (r['primary_artist']?['name'] as String?) ?? '';
        final p = r['path'] as String?;
        if (p == null) continue;
        var score = 0;
        if (a.toLowerCase().contains(artist.toLowerCase()) ||
            artist.toLowerCase().contains(a.toLowerCase())) {
          score += 2;
        }
        if (t.toLowerCase().contains(title.toLowerCase()) ||
            title.toLowerCase().contains(t.toLowerCase())) {
          score += 1;
        }
        if (score > bestScore) {
          bestScore = score;
          path = p;
          bestTitle = t;
          bestArtist = a;
        }
      }
    }
    if (path == null || bestScore < 0) return null;

    final pageResp = await http
        .get(
          Uri.parse('https://genius.com$path'),
          headers: {'User-Agent': _browserUA, 'Accept': 'text/html'},
        )
        .timeout(const Duration(seconds: 12));
    if (pageResp.statusCode != 200) return null;

    final html = _geniusLyricsHtml(pageResp.body);
    if (html == null) return null;
    final text = _stripHtml(html);
    if (text.isEmpty) return null;

    final lines = text
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    return Lyrics(
      title: bestTitle ?? title,
      artist: bestArtist ?? artist,
      lines: [for (final l in lines) LyricsLine(time: Duration.zero, text: l)],
    );
  }

  /// Extracts the lyrics HTML from a Genius song page's preloaded state
  /// (`window.__PRELOADED_STATE__ = JSON.parse('...')`).
  String? _geniusLyricsHtml(String pageBody) {
    const marker = '__PRELOADED_STATE__';
    final markerIdx = pageBody.indexOf(marker);
    if (markerIdx < 0) return null;
    const open = "JSON.parse('";
    final start = pageBody.indexOf(open, markerIdx);
    if (start < 0) return null;
    final jsonStart = start + open.length;
    final end = pageBody.indexOf("');", jsonStart);
    if (end < 0) return null;
    final raw = pageBody.substring(jsonStart, end);

    try {
      final jsonText = _jsUnescape(raw);
      final pre = jsonDecode(jsonText) as Map<String, dynamic>;
      return (pre['songPage']?['lyricsData']?['body']?['html'] as String?);
    } catch (e) {
      developer.log('Genius preloaded state not decodable: $e');
      return null;
    }
  }

  /// Unescapes a JavaScript single-quoted string literal.
  String _jsUnescape(String s) {
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      final c = s[i];
      if (c == r'\' && i + 1 < s.length) {
        final n = s[i + 1];
        if (n == 'n') {
          b.write('\n');
          i++;
        } else if (n == 't') {
          b.write('\t');
          i++;
        } else if (n == 'r') {
          b.write('\r');
          i++;
        } else if (n == r'\') {
          b.write(r'\');
          i++;
        } else if (n == '"') {
          b.write('"');
          i++;
        } else if (n == "'") {
          b.write("'");
          i++;
        } else if (n == 'u' && i + 5 < s.length) {
          b.writeCharCode(int.parse(s.substring(i + 2, i + 6), radix: 16));
          i += 5;
        } else {
          b.write(n);
          i++;
        }
      } else {
        b.write(c);
      }
    }
    return b.toString();
  }

  /// Converts the Genius lyrics HTML (with <br> and <a> tags) to plain text.
  String _stripHtml(String html) {
    var text = html
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '');
    text = _htmlUnescape(text);
    return text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }

  /// Decodes the HTML entities Genius emits (&quot;, &#x27;, &amp;, …).
  String _htmlUnescape(String s) {
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      final c = s[i];
      if (c == '&') {
        final semi = s.indexOf(';', i);
        if (semi > i && semi - i <= 10) {
          final ent = s.substring(i + 1, semi);
          String? rep;
          if (ent == 'quot') {
            rep = '"';
          } else if (ent == 'amp') {
            rep = '&';
          } else if (ent == 'apos' || ent == '#39') {
            rep = "'";
          } else if (ent == 'lt') {
            rep = '<';
          } else if (ent == 'gt') {
            rep = '>';
          } else if (ent == 'nbsp') {
            rep = ' ';
          } else if (ent == 'hellip') {
            rep = '…';
          } else if (ent == 'mdash') {
            rep = '—';
          } else if (ent == 'ndash') {
            rep = '–';
          } else if (ent == 'rsquo') {
            rep = '’';
          } else if (ent == 'lsquo') {
            rep = '‘';
          } else if (ent == 'ldquo') {
            rep = '“';
          } else if (ent == 'rdquo') {
            rep = '”';
          } else if (ent.startsWith('#x')) {
            final cp = int.tryParse(ent.substring(2), radix: 16);
            if (cp != null) rep = String.fromCharCode(cp);
          } else if (ent.startsWith('#')) {
            final cp = int.tryParse(ent.substring(1));
            if (cp != null) rep = String.fromCharCode(cp);
          }
          if (rep != null) {
            b.write(rep);
            i = semi;
            continue;
          }
        }
      }
      b.write(c);
    }
    return b.toString();
  }

  // ---------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------

  /// The album cited in a track's byline, as (browseId, title).
  ///
  /// YouTube Music writes the byline as "Artist • Album • Year" and puts
  /// the link on the right piece: it's recognized from the endpoint's
  /// pageType, not from the position, which changes when a field is
  /// missing.
  (String, String)? _albumFromByline(dynamic node) =>
      _linkFromRuns(node, 'ALBUM');

  /// The artist linked in a byline, as (browseId, name).
  (String, String)? _artistFromByline(dynamic node) =>
      _linkFromRuns(node, 'ARTIST');

  /// The first run that points to a page of the given type.
  ///
  /// It's recognized from the endpoint's pageType and not from the
  /// position, which changes when a field is missing.
  (String, String)? _linkFromRuns(dynamic node, String pageTypeFragment) {
    for (final run in _runs(node)) {
      final endpoint = (run as Map)['navigationEndpoint']?['browseEndpoint'];
      if (endpoint == null) continue;
      final pageType =
          endpoint['browseEndpointContextSupportedConfigs']?['browseEndpointContextMusicConfig']?['pageType']
              as String?;
      if (pageType == null || !pageType.contains(pageTypeFragment)) continue;
      final id = endpoint['browseId'] as String?;
      final title = run['text'] as String?;
      if (id != null && title != null && title.trim().isNotEmpty) {
        return (id, title.trim());
      }
    }
    return null;
  }

  /// The plays declared by a row, when there are any.
  ///
  /// The column is searched by content and not by index: in playlists the
  /// third column is the album name, and writing it in place of a number
  /// would be worse than writing nothing.
  static final _playsRe = RegExp(
    r'riprodu|ascolt|visualizzaz|plays|views',
    caseSensitive: false,
  );

  String? _playsFrom(Map r) {
    final flex = r['flexColumns'] as List? ?? const [];
    for (var i = 1; i < flex.length; i++) {
      final t = _flexText(r, i);
      if (t == null) continue;
      if (_playsRe.hasMatch(t) && RegExp(r'\d').hasMatch(t)) return t;
    }
    return null;
  }

  /// The album name cited in a row, when the row carries it.
  String? _albumNameFrom(Map r) {
    final flex = r['flexColumns'] as List? ?? const [];
    for (var i = 2; i < flex.length; i++) {
      final t = _flexText(r, i);
      if (t == null || t.isEmpty) continue;
      if (_playsRe.hasMatch(t)) continue;
      return t;
    }
    return null;
  }

  /// Whether the row carries the explicit content badge.
  bool _isExplicit(Map r) {
    for (final b in (r['badges'] as List?) ?? const []) {
      final icon =
          (b as Map)['musicInlineBadgeRenderer']?['icon']?['iconType']
              as String?;
      if (icon != null && icon.contains('EXPLICIT')) return true;
    }
    return false;
  }

  /// The title ready to show.
  ///
  /// Normalized here, where the track is born, and not in the thirty
  /// places that draw it: that way it also applies to saved favorites, to
  /// the metadata sent to the system and to the lyrics search, which on a
  /// doubled title found fewer matches.
  String _cleanTitle(String? raw) {
    final t = (raw ?? '').trim();
    if (t.isEmpty) return 'Unknown';
    return ArtistNames.dedupeFeatGroups(t);
  }

  Future<Map<String, dynamic>> _post(
    String url,
    Map<String, dynamic> body,
  ) async {
    final resp = await http.post(
      Uri.parse(url),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    if (resp.statusCode != 200) {
      throw Exception('YouTube Music answered with code ${resp.statusCode}');
    }
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  /// The `params` aren't optional for fun: the complete sections of the
  /// artist page aren't served with the browseId alone, and without them
  /// they come back empty instead of giving an error.
  Future<Map<String, dynamic>> _browse(String browseId, {String? params}) =>
      _post(_browseUrl, {
        'context': _context,
        'browseId': browseId,
        if (params != null) 'params': params,
      });

  /// The "show all" of a shelf, when there is one.
  ///
  /// The button sits in two different places depending on the shelf type:
  /// `moreContentButton` on cover carousels, `bottomEndpoint` on the
  /// tracks shelf. They're two names for the same thing.
  SectionLink? _moreLink(dynamic node, String title, {bool songs = false}) {
    final endpoint =
        node?['moreContentButton']?['buttonRenderer']?['navigationEndpoint'] ??
        node?['bottomEndpoint'];
    final browse = endpoint?['browseEndpoint'];
    final id = browse?['browseId'] as String?;
    if (id == null) return null;
    return SectionLink(
      title: title,
      browseId: id,
      params: browse?['params'] as String?,
      songs: songs,
    );
  }

  /// What to show to someone who opens search without having typed yet.
  ///
  /// Two requests, not one: "trending" and the new releases are in
  /// `FEmusic_explore`, the charts in `FEmusic_charts`. They start together
  /// because one doesn't depend on the other, and if one of the two fails
  /// it mustn't take the other's content down with it.
  ///
  /// The country's charts come out right without asking anything: it's the
  /// context's `gl` that decides. The worldwide ones instead want the
  /// country chosen by hand, and not as `params`: the country menu is a
  /// form, and it's filled in with `formData.selectedValues`. The world
  /// code is `ZZ` — it's written, in clear, inside the base64 key of the
  /// menu's "Global" option, next to the `IT` of the Italian one.
  Future<ExplorePage> getExplore() async {
    final results = await Future.wait([
      _browse('FEmusic_explore').catchError((_) => <String, dynamic>{}),
      _browse('FEmusic_charts').catchError((_) => <String, dynamic>{}),
      _charts('ZZ').catchError((_) => <String, dynamic>{}),
    ]);

    final trending = <Track>[];
    final newReleases = <AlbumCard>[];
    final charts = <AlbumCard>[];
    final globalCharts = <AlbumCard>[];

    // They're recognized by content, not by the section's title: "In
    // tendenza" changes with the language, while a videoId or a
    // MUSIC_PAGE_TYPE_PLAYLIST doesn't. And we just changed the language.
    for (final section in _sections(results[0])) {
      final items =
          section['musicCarouselShelfRenderer']?['contents'] as List? ??
          const [];
      for (final item in items) {
        final map = item as Map;
        final row = map['musicResponsiveListItemRenderer'];
        if (row != null) {
          final videoId = row['playlistItemData']?['videoId'] as String?;
          if (videoId != null) {
            trending.add(
              _withPlaysSplit(_trackFromItem(row, videoId, fallbackArtist: '')),
            );
          }
          continue;
        }
        final card = _cardFrom(map['musicTwoRowItemRenderer'], 'ALBUM');
        if (card != null) newReleases.add(card);
      }
    }

    for (final (i, into) in [(1, charts), (2, globalCharts)]) {
      for (final section in _sections(results[i])) {
        final items =
            section['musicCarouselShelfRenderer']?['contents'] as List? ??
            const [];
        for (final item in items) {
          final card = _cardFrom(
            (item as Map)['musicTwoRowItemRenderer'],
            'PLAYLIST',
          );
          if (card != null) into.add(card);
        }
      }
    }

    // "In tendenza" on YouTube Music is almost all music videos: titles like
    // "Sfera Ebbasta - Lontano (Official Video)" over a frame. The first
    // ones, those the page shows, are redressed as songs, all together and
    // with a cap: a slow search mustn't hold the page still, at worst that
    // track stays as it was.
    final withDurations = await enrichDurations(trending);
    final shown = withDurations.take(8).toList();
    final dressedShown = await Future.wait([
      for (final t in shown)
        songVersionFor(t).then((s) => s ?? t).catchError((_) => t),
    ]).timeout(const Duration(seconds: 5), onTimeout: () => shown);

    return ExplorePage(
      trending: [...dressedShown, ...withDurations.skip(8)],
      charts: charts,
      globalCharts: globalCharts,
      newReleases: newReleases,
    );
  }

  /// Moods and genres, with their color.
  Future<List<CategoryGroup>> getCategories() async {
    final data = await _browse('FEmusic_moods_and_genres');
    final out = <CategoryGroup>[];
    for (final section in _sections(data)) {
      final grid = section['gridRenderer'];
      if (grid == null) continue;
      final items = <BrowseCategory>[];
      for (final item in (grid['items'] as List?) ?? const []) {
        final b = (item as Map)['musicNavigationButtonRenderer'];
        final params =
            b?['clickCommand']?['browseEndpoint']?['params'] as String?;
        final title = _runsText(b?['buttonText']);
        if (params == null || title == null) continue;
        items.add(
          BrowseCategory(
            title: title,
            color: b['solid']?['leftStripeColor'] as int? ?? 0xFF3A3A46,
            params: params,
          ),
        );
      }
      if (items.isEmpty) continue;
      out.add(
        CategoryGroup(
          title:
              _runsText(grid['header']?['gridHeaderRenderer']?['title']) ?? '',
          items: items,
        ),
      );
    }
    return out;
  }

  /// The playlists of a category, in the rows YouTube Music groups them
  /// into: "Coffee shop blends", "Unwind + explore".
  Future<List<(String, List<AlbumCard>)>> getCategory(String params) async {
    final data = await _browse(
      'FEmusic_moods_and_genres_category',
      params: params,
    );
    final out = <(String, List<AlbumCard>)>[];
    for (final section in _sections(data)) {
      final shelf =
          section['musicCarouselShelfRenderer'] ?? section['gridRenderer'];
      if (shelf == null) continue;
      final cards = <AlbumCard>[
        for (final item
            in (shelf['contents'] ?? shelf['items']) as List? ?? const [])
          ?_cardFrom((item as Map)['musicTwoRowItemRenderer'], 'PLAYLIST'),
      ];
      if (cards.isEmpty) continue;
      final title =
          _runsText(
            shelf['header']?['musicCarouselShelfBasicHeaderRenderer']?['title'],
          ) ??
          _runsText(shelf['header']?['gridHeaderRenderer']?['title']) ??
          '';
      out.add((title, cards));
    }
    return out;
  }

  /// The charts of a country. `ZZ` is the world.
  Future<Map<String, dynamic>> _charts(String country) => _post(_browseUrl, {
    'context': _context,
    'browseId': 'FEmusic_charts',
    'formData': {
      'selectedValues': [country],
    },
  });

  /// Splits the artist from the count, when they arrive in the same column.
  ///
  /// The "trending" rows write "Geolier • 3,1 Mln views" all inside the
  /// author column, while elsewhere the count has a column of its own.
  /// Left as it is it would end up on screen as the artist's name;
  /// separated it also becomes a datum the row already knows how to
  /// show.
  static final _playsTail = RegExp(
    r'^[\d.,]+\s*\S*\s*(?:views|plays|visualizzazioni|riproduzioni)\b',
    caseSensitive: false,
  );

  Track _withPlaysSplit(Track t) {
    final parts = t.author.split(' • ');
    if (parts.length < 2) return t;
    final tail = parts.last.trim();
    if (!_playsTail.hasMatch(tail)) return t;
    return t.copyWith(
      author: parts.sublist(0, parts.length - 1).join(' • ').trim(),
      plays: t.plays ?? tail,
    );
  }

  /// A card, but only if it points to the requested page type.
  ///
  /// The filter isn't pedantry: video shelves carry cards that have no
  /// browseId at all — they open on a watch endpoint — and they'd end up
  /// in the grid as tiles that can't be tapped.
  AlbumCard? _cardFrom(dynamic row, String pageType) {
    final nav = row?['navigationEndpoint']?['browseEndpoint'];
    final id = nav?['browseId'] as String?;
    if (id == null) return null;
    final type =
        nav?['browseEndpointContextSupportedConfigs']?['browseEndpointContextMusicConfig']?['pageType']
            as String? ??
        '';
    if (!type.contains(pageType)) return null;
    return AlbumCard(
      browseId: id,
      title: _runsText(row['title']) ?? '',
      subtitle: cardSubtitle(_runsJoined(row['subtitle']) ?? ''),
      thumbnailUrl: _thumbUrl(row['thumbnailRenderer']) ?? '',
    );
  }

  /// A card's subtitle, whole and with the artist in front.
  ///
  /// Only the first piece was read, and for a record the first piece is the
  /// type: the search's new releases said just "Single", without the
  /// artist. YouTube writes "Single • Elysia Vale"; here it becomes
  /// "Elysia Vale · Single", because who made it is the thing you look for.
  static String cardSubtitle(String raw) {
    final parts = raw
        .split('•')
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.length < 2) return parts.join();
    const kinds = {'album', 'single', 'ep'};
    if (kinds.contains(parts.first.toLowerCase())) {
      return [...parts.skip(1), parts.first].join(' · ');
    }
    return parts.join(' · ');
  }

  /// A complete section made of covers: all the singles, all the albums.
  /// It comes back as a grid instead of a carousel.
  Future<List<AlbumCard>> getSectionGrid(
    String browseId, {
    String? params,
  }) async {
    final data = await _browse(browseId, params: params);
    final sections = _sections(data);
    final out = <AlbumCard>[];
    for (final section in sections) {
      final items =
          (section['gridRenderer']?['items'] ??
                  section['musicCarouselShelfRenderer']?['contents'])
              as List? ??
          const [];
      for (final item in items) {
        final row = (item as Map)['musicTwoRowItemRenderer'];
        final id =
            row?['navigationEndpoint']?['browseEndpoint']?['browseId']
                as String?;
        if (id == null) continue;
        out.add(
          AlbumCard(
            browseId: id,
            title: _runsText(row['title']) ?? '',
            subtitle: _runsText(row['subtitle']) ?? '',
            thumbnailUrl: _thumbUrl(row['thumbnailRenderer']) ?? '',
          ),
        );
      }
    }
    return out;
  }

  /// A complete section made of tracks: the whole "top songs".
  ///
  /// Behind it there's a playlist, but it can't be passed to
  /// [getPlaylistPage]: that reads the two-column layout, while with
  /// `params` the same request comes back single-column.
  Future<List<Track>> getSectionSongs(String browseId, {String? params}) async {
    final data = await _browse(browseId, params: params);
    final tracks = <Track>[];
    for (final section in _sections(data)) {
      final items =
          (section['musicPlaylistShelfRenderer']?['contents'] ??
                  section['musicShelfRenderer']?['contents'])
              as List? ??
          const [];
      for (final item in items) {
        final r = (item as Map)['musicResponsiveListItemRenderer'];
        if (r == null) continue;
        final videoId = r['playlistItemData']?['videoId'] as String?;
        if (videoId == null) continue;
        tracks.add(_trackFromItem(r, videoId, fallbackArtist: ''));
      }
    }
    return enrichDurations(tracks);
  }

  /// The section list of a browse response (both layouts).
  List<Map> _sections(Map<String, dynamic> data) {
    final contents = data['contents'];
    final single =
        contents?['singleColumnBrowseResultsRenderer']?['tabs']?[0]?['tabRenderer']?['content']?['sectionListRenderer']?['contents'];
    if (single is List) return single.cast<Map>();
    return const [];
  }

  List<Track> _tracksFromShelf(
    dynamic shelf, {
    String? artistId,
    String fallbackArtist = '',
    String? fallbackThumb,
  }) {
    final tracks = <Track>[];
    final items = shelf?['contents'] as List? ?? const [];
    for (final item in items) {
      final r = (item as Map)['musicResponsiveListItemRenderer'];
      if (r == null) continue;
      final videoId = r['playlistItemData']?['videoId'] as String?;
      if (videoId == null) continue;
      tracks.add(
        _trackFromItem(
          r,
          videoId,
          fallbackArtist: fallbackArtist,
          artistId: artistId,
          fallbackThumb: fallbackThumb,
        ),
      );
    }
    return tracks;
  }

  Track _trackFromItem(
    Map r,
    String videoId, {
    required String fallbackArtist,
    String? artistId,
    String? fallbackThumb,
  }) {
    _noteIfSong(r, videoId);
    final artist = _flexTextFull(r, 1) ?? fallbackArtist;

    // Duration lives in fixedColumns (e.g. "4:59").
    final fixed = r['fixedColumns'] as List? ?? const [];
    final durText = _runsText(
      fixed.isNotEmpty
          ? ((fixed[0]
                as Map)['musicResponsiveListItemFixedColumnRenderer']?['text'])
          : null,
    );

    return Track(
      id: videoId,
      title: _cleanTitle(_flexText(r, 0)),
      author: artist.isEmpty ? 'Unknown' : artist,
      duration: _parseDuration(durText),
      // The track's cover, then the page's, and only last the video's
      // frame. That frame is 16:9: cropped to a square it shows a scene of
      // the music video with black bands, not the cover — and it was what
      // you saw in every album, because there the tracks carry no cover of
      // their own (the record has it).
      thumbnailUrl:
          _itemThumb(r) ??
          fallbackThumb ??
          'https://img.youtube.com/vi/$videoId/hqdefault.jpg',
      artistId: artistId,
      plays: _playsFrom(r),
      isExplicit: _isExplicit(r),
    );
  }

  /// First text run of the given flex column (0 = title, 1 = subtitle).
  String? _flexText(Map r, int index) {
    final flex = r['flexColumns'] as List? ?? const [];
    if (flex.length <= index) return null;
    return _runsText(
      ((flex[index]
          as Map)['musicResponsiveListItemFlexColumnRenderer']?['text']),
    );
  }

  /// A column read whole, not just its first run.
  ///
  /// Needed for performers: "Shiva e Kid Yugi" arrives as three runs
  /// ("Shiva", " e ", "Kid Yugi") because the names are linked one by
  /// one, and taking only the first of a track with a feat left just one
  /// name.
  String? _flexTextFull(Map r, int index) {
    final flex = r['flexColumns'] as List? ?? const [];
    if (flex.length <= index) return null;
    return _runsJoined(
      ((flex[index]
          as Map)['musicResponsiveListItemFlexColumnRenderer']?['text']),
    );
  }

  /// Joins the "text" fields of a "runs" array.
  List<dynamic> _runs(dynamic node) {
    if (node is! Map) return const [];
    final runs = node['runs'];
    if (runs is! List) return const [];
    return runs;
  }

  /// Extracts the first "text" from a runs node (or null).
  /// The text of an InnerTube node, in whichever of the three forms it
  /// arrives in: bare string, `{runs: [...]}` or `{simpleText: ...}`.
  /// The three coexist in the same response, so reading only one
  /// means throwing on the other two.
  String? _plainText(dynamic node) {
    if (node is String) return node;
    final fromRuns = _runsText(node);
    if (fromRuns != null) return fromRuns;
    if (node is Map) return node['simpleText'] as String?;
    return null;
  }

  String? _runsText(dynamic node) {
    final runs = _runs(node);
    if (runs.isEmpty) return null;
    return (runs.first as Map)['text'] as String?;
  }

  /// Text from either a plain string or a "runs" node.
  String? _text(dynamic node) {
    if (node is String) return node;
    return _runsText(node);
  }

  /// Joins all run texts of a "runs" node (e.g. "Album • 2025").
  String? _runsJoined(dynamic node) {
    final runs = _runs(node);
    if (runs.isEmpty) return null;
    return runs.map((r) => (r as Map)['text'] as String? ?? '').join();
  }

  /// Joins a runs list into "Text • Text" form.
  String? _joinedRuns(List<dynamic> runs) {
    if (runs.isEmpty) return null;
    final parts = runs
        .map((r) => (r as Map)['text'] as String? ?? '')
        .where((t) => t.trim().isNotEmpty && t.trim() != '•')
        .toList();
    return parts.isEmpty ? null : parts.join(' • ');
  }

  /// Thumbnail URL of a musicResponsiveListItemRenderer (or null).
  String? _itemThumb(Map r) {
    final thumbs =
        r['thumbnail']?['musicThumbnailRenderer']?['thumbnail']?['thumbnails']
            as List?;
    if (thumbs is List && thumbs.isNotEmpty) {
      return (thumbs.last as Map)['url'] as String?;
    }
    return null;
  }

  /// Last thumbnail URL from a thumbnail renderer node.
  String? _thumbUrl(dynamic node) {
    final thumbs = node?['musicThumbnailRenderer']?['thumbnail']?['thumbnails'];
    if (thumbs is List && thumbs.isNotEmpty) {
      return (thumbs.last as Map)['url'] as String?;
    }
    return null;
  }

  /// Parses "4:59" or "1:02:33" into a Duration.
  Duration? _parseDuration(String? text) {
    if (text == null) return null;
    final parts = text.split(':').map(int.tryParse).toList();
    if (parts.any((p) => p == null)) return null;
    final nums = parts.map((p) => p!).toList();
    if (nums.length == 3) {
      return Duration(hours: nums[0], minutes: nums[1], seconds: nums[2]);
    }
    if (nums.length == 2) {
      return Duration(minutes: nums[0], seconds: nums[1]);
    }
    return null;
  }

  void dispose() {
    _resolver.dispose();
    _yt.close();
  }
}

/// A "Songs" search result, reduced to what's needed to
/// recognize a music video's song version.
typedef SongCandidate = ({String id, String title, String artists});
