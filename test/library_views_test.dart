import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/services/library_views.dart';

Track _t(String id, {String? albumId, String? album}) => Track(
  id: id,
  title: 'Brano $id',
  author: 'Yeat & Drake',
  thumbnailUrl: 'art-$id',
  albumId: albumId,
  albumName: album,
);

void main() {
  test('from the most recent; undated saves at the bottom, newest first', () {
    final favs = [_t('vecchio1'), _t('vecchio2'), _t('a'), _t('b')];
    final out = recentlyAdded(favs, {'a': 100, 'b': 200});
    expect(out.map((t) => t.id), ['b', 'a', 'vecchio2', 'vecchio1']);
  });

  test('one entry per album, only if the album is known', () {
    final albums = albumsOf([
      _t('1', albumId: 'MPRE_A', album: 'ADL'),
      _t('2', albumId: 'MPRE_A', album: 'ADL'),
      _t('3'),
      _t('4', albumId: 'MPRE_B', album: 'Lyfestyle'),
    ]);
    expect(albums.map((a) => a.title), ['ADL', 'Lyfestyle']);
    expect(albums.first.browseId, 'MPRE_A');
    // The main artist, not the row with the feat.
    expect(albums.first.subtitle, 'Yeat');
  });

  _liked();
}

Track _s(String id, String title, String author, {String? album, int? secs}) =>
    Track(
      id: id,
      title: title,
      author: author,
      thumbnailUrl: '',
      albumName: album,
      duration: secs == null ? null : Duration(seconds: secs),
    );

void _liked() {
  final favs = [
    _s('1', 'Passion', 'PinkPantheress', album: 'Fancy That'),
    _s('2', 'Hatër', 'Yeat', album: 'LYFESTYLE'),
    _s('3', 'Berserker', 'Kid Yugi'),
    _s('4', 'Anemone', 'Yeat', album: 'LYFESTYLE'),
  ];
  final added = {'1': 400, '2': 300, '3': 200, '4': 100};

  test('liked tracks: from the most recent, by title, by artist, by album', () {
    List<String> ids(SongSort s) => [
      for (final t in sortSongs(favs, sort: s, addedAt: added)) t.id,
    ];
    expect(ids(SongSort.added), ['1', '2', '3', '4']);
    // A playlist stays in the order in which you built it.
    expect(ids(SongSort.playlist), ['1', '2', '3', '4']);
    expect(ids(SongSort.title), ['4', '3', '2', '1']);
    // Same artist: the title decides.
    expect(ids(SongSort.artist), ['3', '1', '4', '2']);
    // Without an album at the bottom, not at the top.
    expect(ids(SongSort.album), ['1', '4', '2', '3']);
  });

  test('searching looks at title, artists and album, ignoring case', () {
    List<String> find(String q) => [
      for (final t in sortSongs(
        favs,
        sort: SongSort.added,
        query: q,
        addedAt: added,
      ))
        t.id,
    ];
    expect(find('yeat'), ['2', '4']);
    expect(find('FANCY'), ['1']);
    expect(find('  berser '), ['3']);
    expect(find('niente'), isEmpty);
  });

  test('the summary gives the minutes only if it knows them all', () {
    expect(songsSummary([]), '0 songs');
    expect(songsSummary([favs.first]), '1 song');
    expect(
      songsSummary([
        _s('a', 'A', 'X', secs: 1500),
        _s('b', 'B', 'X', secs: 1620),
      ]),
      '2 songs, 52 minutes',
    );
    expect(
      songsSummary([
        _s('a', 'A', 'X', secs: 3600),
        _s('b', 'B', 'X', secs: 60),
      ]),
      '2 songs, 1 hour, 1 minute',
    );
    expect(songsSummary([_s('a', 'A', 'X', secs: 60), favs.first]), '2 songs');
  });

  test('a saved sort that no longer exists goes back to the default', () {
    expect(SongSort.byName('album', SongSort.liked), SongSort.album);
    expect(SongSort.byName('boh', SongSort.liked), SongSort.added);
    expect(SongSort.byName(null, SongSort.ofPlaylist), SongSort.playlist);
    // "Recently Added" is not a playlist entry: it goes back to the first.
    expect(SongSort.byName('added', SongSort.ofPlaylist), SongSort.playlist);
  });
}
