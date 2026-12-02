import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:crocuta/models/artist.dart';
import 'package:crocuta/models/track.dart';
import 'package:crocuta/services/spotify_api.dart';
import 'package:crocuta/services/spotify_auth.dart';
import 'package:crocuta/services/spotify_import.dart';

// No real network: Spotify is a MockClient, YouTube Music a fake
// catalogue.

Track _y(String id, String title, String author, [int? secs]) => Track(
  id: id,
  title: title,
  author: author,
  thumbnailUrl: '',
  duration: secs == null ? null : Duration(seconds: secs),
);

SpotifyTrack _s(
  String id,
  String name,
  List<String> artists, {
  int? ms,
  String? added,
}) => SpotifyTrack(
  id: id,
  name: name,
  artists: artists,
  durationMs: ms,
  addedAt: added == null ? null : DateTime.parse(added),
);

http.Response _json(Object body, [int status = 200, Map<String, String>? h]) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json', ...?h},
    );

void main() {
  group('PKCE', () {
    test('the RFC 7636 test vector (appendix B)', () {
      expect(
        pkceChallenge('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'),
        'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
      );
    });

    test('the verifier: 64 unreserved characters, different every time', () {
      final a = pkceVerifier();
      expect(a.length, 64);
      expect(RegExp(r'^[A-Za-z0-9\-._~]+$').hasMatch(a), isTrue);
      expect(pkceVerifier(), isNot(a));
    });

    test("the consent URL has everything Spotify asks for", () {
      final url = spotifyAuthorizeUrl(
        clientId: 'abc',
        challenge: 'ch',
        state: 'st',
      );
      expect(url.host, 'accounts.spotify.com');
      expect(url.path, '/authorize');
      expect(url.queryParameters, {
        'client_id': 'abc',
        'response_type': 'code',
        'redirect_uri': 'http://127.0.0.1:8888/callback',
        'code_challenge_method': 'S256',
        'code_challenge': 'ch',
        'state': 'st',
        'scope':
            'user-library-read playlist-read-private '
            'playlist-read-collaborative user-follow-read',
      });
    });
  });

  group('return from Spotify', () {
    test('other pages are not the return', () {
      expect(
        parseSpotifyRedirect(
          'https://accounts.spotify.com/login',
          expectedState: 's',
        ),
        isNull,
      );
      // Same host, different port.
      expect(
        parseSpotifyRedirect(
          'http://127.0.0.1:9999/callback?code=x&state=s',
          expectedState: 's',
        ),
        isNull,
      );
    });

    test('the code, and the errors', () {
      final ok = parseSpotifyRedirect(
        'http://127.0.0.1:8888/callback?code=AQB&state=s',
        expectedState: 's',
      )!;
      expect(ok.code, 'AQB');
      expect(ok.error, isNull);

      final wrongState = parseSpotifyRedirect(
        'http://127.0.0.1:8888/callback?code=AQB&state=other',
        expectedState: 's',
      )!;
      expect(wrongState.code, isNull);
      expect(wrongState.error, isNotNull);

      final denied = parseSpotifyRedirect(
        'http://127.0.0.1:8888/callback?error=access_denied&state=s',
        expectedState: 's',
      )!;
      expect(denied.error, contains('not allowed'));
    });
  });

  group('token', () {
    final now = DateTime(2026, 11, 18, 12);

    test('the code exchange sends verifier and Client ID, no secret', () async {
      late Map<String, String> sent;
      final auth = SpotifyAuth(
        clientId: 'cid',
        now: () => now,
        client: MockClient((req) async {
          expect(req.url.toString(), 'https://accounts.spotify.com/api/token');
          expect(req.headers['authorization'], isNull);
          sent = Uri.splitQueryString(req.body);
          return _json({
            'access_token': 'A1',
            'token_type': 'Bearer',
            'expires_in': 3600,
            'refresh_token': 'R1',
            'scope': 'user-library-read',
          });
        }),
      );
      final t = await auth.exchangeCode('CODE', 'VERIFIER');
      expect(sent, {
        'grant_type': 'authorization_code',
        'code': 'CODE',
        'redirect_uri': 'http://127.0.0.1:8888/callback',
        'client_id': 'cid',
        'code_verifier': 'VERIFIER',
      });
      expect(t.accessToken, 'A1');
      expect(t.refreshToken, 'R1');
      expect(t.expiresAt, now.add(const Duration(hours: 1)));
      // And it reads back identical from what gets saved.
      final back = SpotifyTokens.fromJson(t.toJson());
      expect(back.refreshToken, 'R1');
      expect(back.expiresAt, t.expiresAt);
    });

    test('renewing without a new refresh token keeps the old one', () async {
      final auth = SpotifyAuth(
        clientId: 'cid',
        now: () => now,
        client: MockClient((req) async {
          expect(Uri.splitQueryString(req.body), {
            'grant_type': 'refresh_token',
            'refresh_token': 'R1',
            'client_id': 'cid',
          });
          return _json({'access_token': 'A2', 'expires_in': 3600});
        }),
      );
      final t = await auth.refresh(
        SpotifyTokens(accessToken: 'A1', refreshToken: 'R1', expiresAt: now),
      );
      expect(t.accessToken, 'A2');
      expect(t.refreshToken, 'R1');
    });

    test('a revoked refresh token asks to reconnect', () async {
      final auth = SpotifyAuth(
        clientId: 'cid',
        client: MockClient((_) async => _json({'error': 'invalid_grant'}, 400)),
      );
      await expectLater(
        auth.refresh(
          SpotifyTokens(accessToken: 'A', refreshToken: 'R', expiresAt: now),
        ),
        throwsA(
          isA<SpotifyAuthException>().having(
            (e) => e.needsLogin,
            'login',
            true,
          ),
        ),
      );
    });

    test(
      'expired: a single renewal even for two simultaneous requests',
      () async {
        var refreshes = 0;
        final saved = <String>[];
        final session = SpotifySession(
          auth: SpotifyAuth(
            clientId: 'cid',
            now: () => now,
            client: MockClient((_) async {
              refreshes++;
              await Future<void>.delayed(const Duration(milliseconds: 5));
              return _json({'access_token': 'A2', 'expires_in': 3600});
            }),
          ),
          tokens: SpotifyTokens(
            accessToken: 'A1',
            refreshToken: 'R1',
            // In thirty seconds: within the one-minute margin.
            expiresAt: now.add(const Duration(seconds: 30)),
          ),
          onTokens: (t) async => saved.add(t.accessToken),
        );
        final both = await Future.wait([
          session.accessToken(),
          session.accessToken(),
        ]);
        expect(both, ['A2', 'A2']);
        expect(refreshes, 1);
        expect(saved, ['A2']);
        // Now it is valid: no renewal.
        expect(await session.accessToken(), 'A2');
        expect(refreshes, 1);
      },
    );
  });

  group('API', () {
    SpotifyApi api(
      Future<http.Response> Function(http.Request) handler, {
      List<Duration>? slept,
      List<bool>? forced,
    }) => SpotifyApi(
      client: MockClient(handler),
      accessToken: ({bool force = false}) async {
        forced?.add(force);
        return force ? 'fresh' : 'tok';
      },
      sleep: (d) async => slept?.add(d),
    );

    test('liked songs, page after page following next', () async {
      final seen = <String>[];
      final songs = await api((req) async {
        seen.add(req.url.toString());
        expect(req.headers['authorization'], 'Bearer tok');
        if (req.url.queryParameters['offset'] == null) {
          return _json({
            'total': 3,
            'next': 'https://api.spotify.com/v1/me/tracks?offset=2&limit=2',
            'items': [
              {
                'added_at': '2026-10-01T10:00:00Z',
                'track': {
                  'type': 'track',
                  'id': 't1',
                  'name': 'Hope',
                  'duration_ms': 110000,
                  'artists': [
                    {'name': 'XXXTENTACION'},
                  ],
                  'album': {'name': '?'},
                },
              },
              // A track removed from the catalogue: no object.
              {'added_at': '2026-09-01T10:00:00Z', 'track': null},
            ],
          });
        }
        return _json({
          'total': 3,
          'next': null,
          'items': [
            {
              'added_at': '2026-08-01T10:00:00Z',
              'track': {
                'type': 'track',
                'id': 't3',
                'name': 'Passion',
                'artists': [
                  {'name': 'PinkPantheress'},
                ],
              },
            },
          ],
        });
      }).likedSongs();
      expect(seen.first, 'https://api.spotify.com/v1/me/tracks?limit=50');
      expect(songs.map((s) => s.id), ['t1', 't3']);
      expect(songs.first.duration, const Duration(seconds: 110));
      expect(songs.first.artist, 'XXXTENTACION');
      expect(songs.first.addedAt, DateTime.utc(2026, 10, 1, 10));
    });

    test(
      'playlist: /items, the new item field and the old track one',
      () async {
        final songs = await api((req) async {
          expect(req.url.path, '/v1/playlists/p1/items');
          return _json({
            'next': null,
            'items': [
              {
                'item': {
                  'type': 'track',
                  'id': 'a',
                  'name': 'Uno',
                  'artists': [
                    {'name': 'X'},
                  ],
                },
              },
              {
                'track': {
                  'type': 'track',
                  'id': 'b',
                  'name': 'Due',
                  'artists': [
                    {'name': 'Y'},
                  ],
                },
              },
              // A podcast episode: not a track.
              {
                'item': {'type': 'episode', 'id': 'e', 'name': 'Puntata'},
              },
              // A local file: with no id, the name identifies it.
              {
                'is_local': true,
                'item': {
                  'type': 'track',
                  'id': null,
                  'is_local': true,
                  'name': 'Demo',
                  'artists': [
                    {'name': 'Me'},
                  ],
                },
              },
            ],
          });
        }).playlistTracks('p1');
        expect(songs.map((s) => s.name), ['Uno', 'Due', 'Demo']);
        expect(songs.last.id, isNull);
        expect(songs.last.key, 'local:demo|me');
      },
    );

    test('429: waits for Retry-After and retries', () async {
      var calls = 0;
      final slept = <Duration>[];
      final n = await api((req) async {
        if (calls++ == 0) return _json({}, 429, {'retry-after': '3'});
        return _json({'total': 42, 'items': []});
      }, slept: slept).likedCount();
      expect(n, 42);
      expect(slept, [const Duration(seconds: 4)]);
    });

    test('401: a new token, once', () async {
      var calls = 0;
      final forced = <bool>[];
      final me = await api((req) async {
        calls++;
        if (req.headers['authorization'] == 'Bearer tok') {
          return _json({}, 401);
        }
        return _json({'id': 'u1', 'display_name': 'Alex'});
      }, forced: forced).me();
      expect(me.name, 'Alex');
      expect(calls, 2);
      expect(forced, [false, true]);
    });

    test('403 arrives as forbidden', () async {
      await expectLater(
        api(
          (_) async => _json({
            'error': {'status': 403, 'message': 'Forbidden'},
          }, 403),
        ).playlistTracks('x'),
        throwsA(
          isA<SpotifyApiException>().having((e) => e.forbidden, 'f', true),
        ),
      );
    });

    test(
      'library playlists: items.total, or tracks.total of the old ones',
      () async {
        final list = await api(
          (_) async => _json({
            'next': null,
            'items': [
              {
                'id': 'p1',
                'name': 'Gym',
                'owner': {'id': 'me', 'display_name': 'Alex'},
                'items': {'total': 12},
                'images': [
                  {'url': 'big', 'width': 640},
                  {'url': 'mid', 'width': 300},
                  {'url': 'small', 'width': 60},
                ],
              },
              {
                'id': 'p2',
                'name': 'Today’s Top Hits',
                'owner': {'id': 'spotify', 'display_name': 'Spotify'},
                'tracks': {'total': 50},
                'images': [],
              },
            ],
          }),
        ).playlists();
        expect(list.map((p) => p.total), [12, 50]);
        expect(list.first.imageUrl, 'mid');
        expect(list.first.readableBy('me'), isTrue);
        expect(list.last.readableBy('me'), isFalse);
        final s = SpotifySource.playlist(list.last, 'me');
        expect(s.restricted, isTrue);
      },
    );

    test('followed artists: cursor-based, inside artists', () async {
      final artists = await api((req) async {
        if (req.url.queryParameters['after'] == null) {
          expect(req.url.queryParameters['type'], 'artist');
          return _json({
            'artists': {
              'items': [
                {'id': 'a1', 'name': 'Yeat'},
              ],
              'next':
                  'https://api.spotify.com/v1/me/following?type=artist&after=a1&limit=50',
              'cursors': {'after': 'a1'},
            },
          });
        }
        return _json({
          'artists': {
            'items': [
              {'id': 'a2', 'name': 'MARINA'},
            ],
            'next': null,
          },
        });
      }).followedArtists();
      expect(artists.map((a) => a.name), ['Yeat', 'MARINA']);
    });

    test(
      'a next outside api.spotify.com is not followed (the token stays there)',
      () async {
        var calls = 0;
        final albums = await api((_) async {
          calls++;
          return _json({
            'next': 'https://evil.example.com/steal',
            'items': [
              {
                'added_at': '2026-01-01T00:00:00Z',
                'album': {
                  'id': 'al1',
                  'name': 'Currents',
                  'artists': [
                    {'name': 'Tame Impala'},
                  ],
                  'total_tracks': 13,
                },
              },
            ],
          });
        }).savedAlbums();
        expect(calls, 1);
        expect(albums.single.name, 'Currents');
        expect(albums.single.totalTracks, 13);
      },
    );
  });

  group('from Spotify to YouTube Music', () {
    test('the title without the catalogue additions', () {
      expect(spotifyPlainTitle('Heroes - 2017 Remaster'), 'Heroes');
      expect(spotifyPlainTitle('Let It Be - Remastered 2009'), 'Let It Be');
      expect(spotifyPlainTitle('Romeo - Radio Edit'), 'Romeo');
      expect(spotifyPlainTitle('Song (Remastered)'), 'Song');
      // Live and remix are a different thing to listen to.
      expect(
        spotifyPlainTitle('Song - Live at Wembley'),
        'Song - Live at Wembley',
      );
      expect(spotifyPlainTitle('Song - Remix'), 'Song - Remix');
    });

    test('the searches: first performer, then all of them', () {
      expect(
        spotifySongQueries(
          _s('1', 'After the Storm (feat. Tyler, The Creator)', [
            'Kali Uchis',
            'Tyler, The Creator',
          ]),
        ),
        [
          'Kali Uchis After the Storm',
          'Kali Uchis Tyler, The Creator After the Storm',
        ],
      );
      expect(spotifySongQueries(_s('2', 'Hope', ['XXXTENTACION'])), [
        'XXXTENTACION Hope',
      ]);
    });

    test('the right track: title, performer, duration', () {
      final t = _s('1', 'Heroes - 2017 Remaster', ['David Bowie'], ms: 371000);
      expect(
        pickSpotifyMatch(t, [
          _y('live', 'Heroes (Live)', 'David Bowie', 400),
          _y('short', 'Heroes', 'David Bowie', 211), // the single version
          _y('ok', 'Heroes', 'David Bowie', 370),
        ]),
        'ok',
      );
      expect(
        pickSpotifyMatch(t, [_y('other', 'Heroes', 'Someone Else', 371)]),
        isNull,
      );
    });

    test('the record: same title, even with a different edition', () {
      final album = SpotifySource(
        kind: SpotifySourceKind.album,
        id: 'al',
        name: 'Currents (Deluxe Edition)',
        subtitle: 'Tame Impala',
      );
      expect(
        pickAlbumMatch(album, const [
          AlbumCard(
            browseId: 'MPREwrong',
            title: 'Currents',
            subtitle: 'Album • Someone • 2015',
            thumbnailUrl: '',
          ),
          AlbumCard(
            browseId: 'MPREok',
            title: 'Currents',
            subtitle: 'Album • Tame Impala • 2015',
            thumbnailUrl: '',
          ),
        ]),
        'MPREok',
      );
    });

    test("the artist: the same name, not one that resembles it", () {
      const cards = [
        AlbumCard(
          browseId: 'UC1',
          title: 'Marina and the Diamonds',
          subtitle: 'Artist',
          thumbnailUrl: '',
        ),
        AlbumCard(
          browseId: 'UC2',
          title: 'MARINA',
          subtitle: 'Artist',
          thumbnailUrl: '',
        ),
      ];
      expect(pickArtistMatch('Marina', cards), 'UC2');
      expect(pickArtistMatch('Grimes', cards), isNull);
    });

    test('a track found again goes back to its place in the playlist', () {
      final a = _y('a', 'A', 'X');
      final b = _y('b', 'B', 'X');
      final c = _y('c', 'C', 'X');
      final d = _y('d', 'D', 'X');
      final mine = _y('m', 'Mio', 'X');
      // On Spotify: a b c d. In Crocuta there were a d, plus one added by
      // hand at the end; now b and c have been found.
      expect(
        mergeIntoPlaylist([a, d, mine], [a, b, c, d], {
          'b',
          'c',
        }).map((t) => t.id),
        ['a', 'b', 'c', 'd', 'm'],
      );
      // The first of the playlist goes at the head.
      expect(mergeIntoPlaylist([b], [a, b], {'a'}).map((t) => t.id), [
        'a',
        'b',
      ]);
    });
  });

  group('import', () {
    late _FakeCatalog catalog;
    late _FakeSink sink;
    late Map<String, List<SpotifyTrack>> spotify;
    late List<String> saved;

    final liked = SpotifySource.liked(3);
    const gym = SpotifySource(
      kind: SpotifySourceKind.playlist,
      id: 'gym',
      name: 'Gym',
      count: 3,
    );
    const theirs = SpotifySource(
      kind: SpotifySourceKind.playlist,
      id: 'top',
      name: 'Top Hits',
      restricted: true,
    );
    final album = SpotifySource(
      kind: SpotifySourceKind.album,
      id: 'cur',
      name: 'Currents',
      subtitle: 'Tame Impala',
      addedAt: DateTime.utc(2026, 9, 15),
    );
    const artist = SpotifySource(
      kind: SpotifySourceKind.artist,
      id: 'yeat',
      name: 'Yeat',
    );

    setUp(() {
      catalog = _FakeCatalog();
      sink = _FakeSink();
      saved = [];
      spotify = {
        liked.key: [
          _s('t1', 'Hope', ['XXXTENTACION'], added: '2026-10-01T00:00:00Z'),
          _s('t2', 'Nope', ['Nobody'], added: '2026-09-01T00:00:00Z'),
          _s('t3', 'Passion', [
            'PinkPantheress',
          ], added: '2026-08-01T00:00:00Z'),
        ],
        gym.key: [
          _s('t3', 'Passion', ['PinkPantheress']),
          _s('t4', 'ON NOTHING', ['Yeat']),
          _s('t2', 'Nope', ['Nobody']),
        ],
      };
      catalog.songs = {
        't1': _y('y1', 'Hope', 'XXXTENTACION'),
        't3': _y('y3', 'Passion', 'PinkPantheress'),
        't4': _y('y4', 'ON NOTHING', 'Yeat'),
      };
      catalog.albums = {
        album.key: (
          browseId: 'MPREcur',
          title: 'Currents',
          tracks: [_y('c1', 'Let It Happen', 'Tame Impala')],
        ),
      };
      catalog.artists = {
        artist.key: (
          browseId: 'UCyeat',
          name: 'Yeat',
          thumbnailUrl: null,
          releases: ['MPRE1'],
        ),
      };
    });

    SpotifyImporter importer({List<Duration>? slept}) => SpotifyImporter(
      catalog: catalog,
      sink: sink,
      readTracks: (s) async {
        if (s.restricted) {
          throw const SpotifyApiException(403, 'Forbidden');
        }
        return spotify[s.key]!;
      },
      save: (state) async => saved.add(state.encode()),
      sleep: (d) async => slept?.add(d),
      concurrency: 2,
      pause: Duration.zero,
    );

    SpotifyImportState fresh() => SpotifyImportState(
      sources: [liked, gym, theirs, album, artist],
      startedAt: 1,
    );

    test(
      'everything: liked songs, playlist, record, artist, with the not found',
      () async {
        final state = fresh();
        final phases = <SpotifyImportPhase>{};
        await importer().run(state, onProgress: (p) => phases.add(p.phase));

        expect(phases, containsAll(SpotifyImportPhase.values));
        expect(state.finished, isTrue);
        // Each track searched only once, even if it is in two collections.
        expect(catalog.songCalls..sort(), ['t1', 't2', 't3', 't4']);

        // Liked songs and record together, by Spotify date: the record saved
        // in mid-September sits between Hope (October) and Passion (August).
        expect(sink.liked.single.map((t) => t.id), ['y1', 'c1', 'y3']);
        expect(sink.playlists, {
          'Gym': ['y3', 'y4'],
        });
        expect(sink.followed.single.browseId, 'UCyeat');

        expect(state.unreadable.keys, [theirs.key]);
        expect(state.missing.single.track.id, 't2');
        expect(state.missing.single.sources, ['Liked Songs', 'Gym']);
        expect(saved, isNotEmpty);
      },
    );

    test(
      'it resumes from where it stopped, without redoing the searches',
      () async {
        final first = fresh();
        // Stopped after two tracks.
        await importer().run(
          first,
          onProgress: (_) {},
          cancelled: () => catalog.songCalls.length >= 2,
        );
        expect(first.finished, isFalse);
        expect(sink.liked, isEmpty);

        // App reopened: the state comes back from the save.
        final resumed = SpotifyImportState.decode(saved.last)!;
        final before = catalog.songCalls.length;
        await importer().run(resumed, onProgress: (_) {});
        final searchedAgain = catalog.songCalls.skip(before).toSet();
        expect(searchedAgain.intersection(first.songs.keys.toSet()), isEmpty);
        expect(resumed.finished, isTrue);
        expect(sink.playlists.length, 1);

        // Another round after the import is finished creates nothing new.
        await importer().run(resumed, onProgress: (_) {});
        expect(sink.liked.length, 1);
        expect(sink.created, 1);
        expect(sink.followed.length, 1);
      },
    );

    test(
      '429: waits and retries; if it does not stop, it stops and saves',
      () async {
        final slept = <Duration>[];
        catalog.limitedFor = 2;
        final state = fresh();
        await importer(slept: slept).run(state, onProgress: (_) {});
        expect(state.finished, isTrue);
        // Each of the two workers got a 429 and waited.
        expect(slept.where((d) => d > Duration.zero), [
          const Duration(seconds: 10),
          const Duration(seconds: 10),
        ]);

        catalog.limitedFor = 1000;
        final other = SpotifyImportState(sources: [liked], startedAt: 1);
        await expectLater(
          importer().run(other, onProgress: (_) {}),
          throwsA(isA<SpotifyRateLimited>()),
        );
        // Tracks read, none marked "not found" because of the 429.
        expect(other.tracks[liked.key], hasLength(3));
        expect(other.songs, isEmpty);
        expect(SpotifyImportState.decode(saved.last)!.tracks, hasLength(1));
      },
    );

    test('retrying the not found puts them in their place', () async {
      final state = fresh();
      await importer().run(state, onProgress: (_) {});
      expect(state.missing, hasLength(1));

      catalog.songs['t2'] = _y('y2', 'Nope', 'Nobody');
      state.forgetMissing();
      await importer().run(state, onProgress: (_) {});
      expect(state.missing, isEmpty);
      expect(sink.liked.last.map((t) => t.id), ['y2']);
      // At the end of Gym, where it is on Spotify, in the same playlist.
      expect(sink.created, 1);
      expect(sink.playlists['Gym'], ['y3', 'y4', 'y2']);
    });

    test('a track picked by hand goes in where it was', () async {
      final state = fresh();
      await importer().run(state, onProgress: (_) {});
      state.songs['t2'] = _y('manual', 'Nope (Live)', 'Nobody');
      state.manual.add('t2');
      await importer().apply(state);
      expect(sink.liked.last.map((t) => t.id), ['manual']);
      expect(sink.playlists['Gym'], ['y3', 'y4', 'manual']);
      // "Retry" does not put it back in question.
      state.forgetMissing();
      expect(state.songs['t2']?.id, 'manual');
    });

    test('the state is saved and read back identical', () async {
      final state = fresh();
      await importer().run(state, onProgress: (_) {});
      final back = SpotifyImportState.decode(state.encode())!;
      expect(back.encode(), state.encode());
      expect(back.finished, isTrue);
      expect(back.sources.map((s) => s.key), state.sources.map((s) => s.key));
      expect(back.sources[3].addedAt!.isAtSameMomentAs(album.addedAt!), isTrue);
      expect(back.albums[album.key]!.tracks.single.id, 'c1');
      expect(SpotifyImportState.decode('not json'), isNull);
    });
  });
}

class _FakeCatalog implements SpotifyCatalog {
  Map<String, Track> songs = {};
  Map<String, AlbumMatch> albums = {};
  Map<String, ArtistMatch> artists = {};
  final songCalls = <String>[];

  /// How many searches answer 429 before working.
  int limitedFor = 0;

  @override
  Future<Track?> findSong(SpotifyTrack track) async {
    if (limitedFor > 0) {
      limitedFor--;
      throw Exception('YouTube Music answered with code 429');
    }
    songCalls.add(track.id!);
    return songs[track.id];
  }

  @override
  Future<AlbumMatch?> findAlbum(SpotifySource album) async => albums[album.key];

  @override
  Future<ArtistMatch?> findArtist(SpotifySource artist) async =>
      artists[artist.key];
}

class _FakeSink implements SpotifyLibrarySink {
  final liked = <List<Track>>[];
  final playlists = <String, List<String>>{};
  final ids = <String, String>{};
  final followed = <ArtistMatch>[];
  int created = 0;

  @override
  Future<void> addLiked(List<Track> newestFirst) async =>
      liked.add(newestFirst);

  @override
  Future<String> createPlaylist(String name, List<Track> tracks) async {
    created++;
    playlists[name] = [for (final t in tracks) t.id];
    final id = 'pl_$created';
    ids[id] = name;
    return id;
  }

  @override
  Future<bool> addToPlaylist(
    String id,
    List<Track> ordered,
    Set<String> fresh,
  ) async {
    final name = ids[id]!;
    final current = [
      for (final i in playlists[name]!)
        ordered.firstWhere((t) => t.id == i, orElse: () => _y(i, i, '')),
    ];
    playlists[name] = [
      for (final t in mergeIntoPlaylist(current, ordered, fresh)) t.id,
    ];
    return true;
  }

  @override
  Future<void> follow(ArtistMatch artist) async => followed.add(artist);
}
