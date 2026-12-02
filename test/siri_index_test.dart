import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/services/follows_controller.dart';
import 'package:crocuta/services/siri_service.dart';

Track song(String id, {String title = 'Brano', String artist = 'Tizio'}) =>
    Track(id: id, title: title, author: artist, thumbnailUrl: '');

List<String> idsOf(Map<String, dynamic> index) => [
  for (final s in index['songs'] as List) (s as Map)['id'] as String,
];

void main() {
  group('the index published to Siri', () {
    test('puts favorites first, then playlists, then recents', () {
      final index = SiriService.buildIndex(
        favorites: [song('fav')],
        playlists: [
          UserPlaylist(name: 'Mia', tracks: [song('pl')]),
        ],
        recents: [song('rec')],
        artists: const [],
      );

      // The order is not aesthetic: the queue gets cut, and the cut must
      // hit what you are least likely to ask for by voice.
      expect(idsOf(index), ['fav', 'pl', 'rec']);
    });

    test('does not repeat a track that is in several places', () {
      final index = SiriService.buildIndex(
        favorites: [song('x')],
        playlists: [
          UserPlaylist(name: 'Mia', tracks: [song('x'), song('y')]),
        ],
        recents: [song('x')],
        artists: const [],
      );

      expect(idsOf(index), ['x', 'y']);
    });

    test('cuts at the cap, keeping the head of the list', () {
      final index = SiriService.buildIndex(
        favorites: [for (var i = 0; i < 10; i++) song('f$i')],
        playlists: const [],
        recents: [song('tardi')],
        artists: const [],
        maxSongs: 3,
      );

      expect(idsOf(index), ['f0', 'f1', 'f2']);
      expect(idsOf(index), isNot(contains('tardi')));
    });

    test('drops empty titles: Siri cannot pronounce them', () {
      final index = SiriService.buildIndex(
        favorites: [
          song('vuoto', title: '   '),
          song('pieno'),
        ],
        playlists: const [],
        recents: const [],
        artists: const [],
      );

      expect(idsOf(index), ['pieno']);
    });

    test('excludes empty playlists, which cannot be played', () {
      final index = SiriService.buildIndex(
        favorites: const [],
        playlists: [
          const UserPlaylist(name: 'Vuota'),
          UserPlaylist(name: 'Piena', tracks: [song('a')]),
        ],
        recents: const [],
        artists: const [],
      );

      final playlists = index['playlists'] as List;
      expect(playlists, hasLength(1));
      expect((playlists.single as Map)['name'], 'Piena');
      // The id is the position in the real list, not in the filtered one:
      // it is what Dart uses to fish out the playlist to play.
      expect((playlists.single as Map)['id'], '1');
    });

    test('publishes followed artists with their browseId', () {
      final index = SiriService.buildIndex(
        favorites: const [],
        playlists: const [],
        recents: const [],
        artists: const [
          FollowedArtist(browseId: 'UC123', name: 'Yeat'),
          FollowedArtist(browseId: 'UC456', name: '  '),
        ],
      );

      final artists = index['artists'] as List;
      expect(artists, hasLength(1));
      expect((artists.single as Map)['id'], 'UC123');
      expect((artists.single as Map)['name'], 'Yeat');
    });
  });
}
