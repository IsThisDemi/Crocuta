import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/artist.dart';
import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/services/follows_controller.dart';
import 'package:crocuta/services/library_sort.dart';

Track _s(
  String id,
  String title,
  String author, {
  String? album,
  int? secs,
  bool explicit = false,
}) => Track(
  id: id,
  title: title,
  author: author,
  thumbnailUrl: '',
  albumName: album,
  duration: secs == null ? null : Duration(seconds: secs),
  isExplicit: explicit,
);

List<String> _ids(List<Track> ts) => [for (final t in ts) t.id];

LibraryView _v(SortKey k, {bool rev = false, Set<SongFilter> f = const {}}) =>
    LibraryView(k, reversed: rev, filters: f);

void main() {
  group('texts', () {
    test('case- and accent-insensitive, numbers in natural order', () {
      final words = [
        'Zeta',
        'écoute',
        'beta',
        'Eagle',
        'fade',
        'Track 10',
        'track 2',
      ];
      expect([...words]..sort(compareText), [
        'beta',
        'Eagle',
        'écoute',
        'fade',
        'track 2',
        'Track 10',
        'Zeta',
      ]);
    });

    test('"The" before an artist does not count, if something follows', () {
      final names = ['The Weeknd', 'Travis Scott', 'The', 'Weezer', 'Theo'];
      expect([...names]..sort(compareArtists), [
        'The',
        'Theo',
        'Travis Scott',
        'The Weeknd',
        'Weezer',
      ]);
    });
  });

  group('songs', () {
    final songs = [
      _s('1', 'Passion', 'PinkPantheress', album: 'Fancy That', secs: 200),
      _s('2', 'Hatër', 'Yeat', album: 'LYFESTYLE', secs: 150, explicit: true),
      _s('3', 'Berserker', 'Kid Yugi'),
      _s('4', 'Anemone', 'Yeat', album: 'LYFESTYLE', secs: 180),
      _s('5', 'Ébano', 'The Kid LAROI', album: 'Ébano', secs: 90),
    ];
    final added = {'1': 500, '2': 400, '3': 300, '4': 200, '5': 100};

    test('Recently Added newest first, and flipped oldest first', () {
      expect(_ids(sortTracks(songs, _v(SortKey.added), addedAt: added)), [
        '1',
        '2',
        '3',
        '4',
        '5',
      ]);
      expect(
        _ids(sortTracks(songs, _v(SortKey.added, rev: true), addedAt: added)),
        ['5', '4', '3', '2', '1'],
      );
      // Without dates the position counts: the last added is the last.
      expect(_ids(sortTracks(songs, _v(SortKey.added))), [
        '5',
        '4',
        '3',
        '2',
        '1',
      ]);
    });

    test('title with accents in their place, and reversed', () {
      expect(_ids(sortTracks(songs, _v(SortKey.title))), [
        '4',
        '3',
        '5',
        '2',
        '1',
      ]);
      expect(_ids(sortTracks(songs, _v(SortKey.title, rev: true))), [
        '1',
        '2',
        '5',
        '3',
        '4',
      ]);
    });

    test('artist without "The", then album, then title', () {
      // The Kid LAROI goes under K, before Kid Yugi.
      expect(_ids(sortTracks(songs, _v(SortKey.artist))), [
        '5',
        '3',
        '1',
        '4',
        '2',
      ]);
    });

    test('without album at the bottom, in both directions', () {
      expect(_ids(sortTracks(songs, _v(SortKey.album))), [
        '5',
        '1',
        '4',
        '2',
        '3',
      ]);
      expect(_ids(sortTracks(songs, _v(SortKey.album, rev: true))), [
        '4',
        '2',
        '1',
        '5',
        '3',
      ]);
    });

    test('most played at the top; on a tie the title decides', () {
      final plays = {'3': 9, '1': 4, '4': 4};
      expect(_ids(sortTracks(songs, _v(SortKey.plays), plays: plays)), [
        '3',
        '4',
        '1',
        '5',
        '2',
      ]);
      expect(
        _ids(sortTracks(songs, _v(SortKey.plays, rev: true), plays: plays)),
        ['5', '2', '4', '1', '3'],
      );
    });

    test('duration from the shortest; without duration at the bottom', () {
      expect(_ids(sortTracks(songs, _v(SortKey.duration))), [
        '5',
        '2',
        '4',
        '1',
        '3',
      ]);
      expect(_ids(sortTracks(songs, _v(SortKey.duration, rev: true))), [
        '1',
        '4',
        '2',
        '5',
        '3',
      ]);
    });

    test('stable: on a full tie the starting order is kept', () {
      final same = [
        for (var i = 0; i < 40; i++) _s('$i', 'Uguale', 'Stesso', album: 'X'),
      ];
      for (final k in [SortKey.title, SortKey.artist, SortKey.album]) {
        expect(_ids(sortTracks(same, _v(k))), _ids(same), reason: k.name);
        expect(
          _ids(sortTracks(same, _v(k, rev: true))),
          _ids(same),
          reason: '${k.name} reversed',
        );
      }
    });

    test('Hide Explicit removes the explicit ones', () {
      final out = sortTracks(
        songs,
        _v(SortKey.added, f: {SongFilter.clean}),
        addedAt: added,
      );
      expect(_ids(out), ['1', '3', '4', '5']);
    });

    test(
      'Downloaded Only keeps the downloaded ones, and adds to the search',
      () {
        final view = _v(SortKey.title, f: {SongFilter.downloaded});
        expect(_ids(sortTracks(songs, view, downloaded: {'2', '4', '9'})), [
          '4',
          '2',
        ]);
        expect(
          _ids(sortTracks(songs, view, query: 'hater', downloaded: {'2', '4'})),
          ['2'],
        );
        expect(sortTracks(songs, view), isEmpty);
      },
    );

    test('searching ignores case and accents', () {
      expect(_ids(sortTracks(songs, _v(SortKey.title), query: 'EBANO')), ['5']);
      expect(_ids(sortTracks(songs, _v(SortKey.title), query: 'lyfe')), [
        '4',
        '2',
      ]);
    });

    test('playlist order, and reversed', () {
      expect(_ids(sortTracks(songs, _v(SortKey.playlist))), _ids(songs));
      expect(
        _ids(sortTracks(songs, _v(SortKey.playlist, rev: true))),
        _ids(songs).reversed,
      );
    });
  });

  group('view', () {
    test('tapping the active entry flips the direction, another restarts', () {
      final v = LibraryView.initial(SortKey.liked);
      expect(v.isCustom(SortKey.liked), isFalse);
      final flipped = v.pick(SortKey.added);
      expect(flipped.reversed, isTrue);
      expect(flipped.direction, 'Oldest First');
      expect(flipped.isCustom(SortKey.liked), isTrue);
      final byTitle = flipped.pick(SortKey.title);
      expect(byTitle.reversed, isFalse);
      expect(byTitle.direction, 'A to Z');
    });

    test('filters turn on, turn off and stay when changing entry', () {
      final v = LibraryView.initial(
        SortKey.liked,
      ).toggle(SongFilter.clean).pick(SortKey.artist);
      expect(v.filters, {SongFilter.clean});
      expect(v.toggle(SongFilter.clean).filters, isEmpty);
      expect(v.withoutFilters.filters, isEmpty);
      expect(v.withoutFilters.sort, SortKey.artist);
    });

    test(
      'saved and read back; old or foreign values go back to the default',
      () {
        final v = _v(SortKey.plays, rev: true, f: {SongFilter.downloaded});
        final back = LibraryView.decode(
          v.encodeSort,
          v.encodeFilters,
          options: SortKey.liked,
          allowed: SongFilter.values,
        );
        expect(back, v);
        // What the previous version saved.
        expect(
          LibraryView.decode('artist', const [], options: SortKey.liked),
          _v(SortKey.artist),
        );
        expect(
          LibraryView.decode('boh:rev', const ['boh'], options: SortKey.liked),
          _v(SortKey.added),
        );
        // A filter the page doesn't offer doesn't turn on.
        expect(
          LibraryView.decode(
            'title',
            const ['downloaded'],
            options: SortKey.downloads,
            allowed: const [SongFilter.clean],
          ).filters,
          isEmpty,
        );
      },
    );

    test('Memo recomputes only when the key changes', () {
      final memo = Memo<int>();
      var runs = 0;
      final list = [1, 2];
      int compute() => ++runs;
      memo((list, _v(SortKey.title)), compute);
      memo((list, _v(SortKey.title)), compute);
      expect(runs, 1);
      memo(([1, 2], _v(SortKey.title)), compute);
      expect(runs, 2, reason: 'a new list and a changed list');
      memo(([1, 2], _v(SortKey.title, rev: true)), compute);
      expect(runs, 3);
    });
  });

  group('albums', () {
    AlbumCard a(String id, String title, String artist) => AlbumCard(
      browseId: id,
      title: title,
      subtitle: artist,
      thumbnailUrl: '',
    );
    final albums = [
      a('A', 'Lyfestyle', 'Yeat'),
      a('B', 'After Hours', 'The Weeknd'),
      a('C', 'Fancy That', 'PinkPantheress'),
      a('D', '2093', 'Yeat'),
    ];

    test('default as they arrive, reversed', () {
      expect(sortAlbums(albums, _v(SortKey.added)), albums);
      expect(sortAlbums(albums, _v(SortKey.added, rev: true)), albums.reversed);
    });

    test('by title and by artist without "The"', () {
      expect(
        [for (final x in sortAlbums(albums, _v(SortKey.title))) x.browseId],
        ['D', 'B', 'C', 'A'],
      );
      expect(
        [for (final x in sortAlbums(albums, _v(SortKey.artist))) x.browseId],
        ['C', 'B', 'D', 'A'],
      );
    });

    test('by year newest first, without year at the bottom', () {
      final years = {'A': 2025, 'B': 2020, 'D': 2025};
      expect(
        [
          for (final x in sortAlbums(albums, _v(SortKey.year), years: years))
            x.browseId,
        ],
        ['D', 'A', 'B', 'C'],
      );
      expect(
        [
          for (final x in sortAlbums(
            albums,
            _v(SortKey.year, rev: true),
            years: years,
          ))
            x.browseId,
        ],
        ['B', 'D', 'A', 'C'],
      );
      expect(yearsCoverEnough(albums, years), isTrue);
      expect(yearsCoverEnough(albums, {'A': 2025}), isFalse);
      expect(yearsCoverEnough(const [], const {}), isFalse);
    });
  });

  group('artists', () {
    const artists = [
      FollowedArtist(browseId: 'w', name: 'The Weeknd'),
      FollowedArtist(browseId: 'a', name: 'ANNA'),
      FollowedArtist(browseId: 'k', name: 'kid yugi'),
      FollowedArtist(browseId: 'y', name: 'Yeat'),
    ];

    test('by name without "The" and case-insensitive', () {
      expect(
        [for (final x in sortArtists(artists, _v(SortKey.name))) x.browseId],
        ['a', 'k', 'w', 'y'],
      );
      expect(
        [
          for (final x in sortArtists(artists, _v(SortKey.name, rev: true)))
            x.browseId,
        ],
        ['y', 'w', 'k', 'a'],
      );
    });

    test(
      'from the last followed; those without a date at the bottom, newest first',
      () {
        final at = {'a': 100, 'y': 300};
        expect(
          [
            for (final x in sortArtists(
              artists,
              _v(SortKey.followed),
              followedAt: at,
            ))
              x.browseId,
          ],
          ['y', 'a', 'k', 'w'],
        );
        expect(
          [
            for (final x in sortArtists(
              artists,
              _v(SortKey.followed, rev: true),
              followedAt: at,
            ))
              x.browseId,
          ],
          ['w', 'k', 'a', 'y'],
        );
      },
    );
  });

  group('playlists', () {
    final pls = [
      UserPlaylist(name: 'notte', createdAt: DateTime(2026, 1)),
      UserPlaylist(name: 'Allenamento', createdAt: DateTime(2026, 3)),
      UserPlaylist(name: 'Èstate', createdAt: DateTime(2026, 2)),
    ];
    const ids = ['p0', 'p1', 'p2'];

    List<int> order(LibraryView v, {Map<String, int> updated = const {}}) => [
      for (final (i, _) in sortPlaylists(pls, v, ids: ids, updatedAt: updated))
        i,
    ];

    test('most recent first, with the real position', () {
      expect(order(_v(SortKey.added)), [1, 2, 0]);
      expect(order(_v(SortKey.added, rev: true)), [0, 2, 1]);
    });

    test('by last edit; without an edit the creation counts', () {
      final updated = {'p0': DateTime(2026, 6).millisecondsSinceEpoch};
      expect(order(_v(SortKey.updated), updated: updated), [0, 1, 2]);
    });

    test('by name, case- and accent-insensitive', () {
      expect(order(_v(SortKey.name)), [1, 2, 0]);
      expect(order(_v(SortKey.name, rev: true)), [0, 2, 1]);
    });
  });
}
