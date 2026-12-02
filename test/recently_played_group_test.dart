import 'package:flutter_test/flutter_test.dart';
import 'package:crocuta/models/track.dart';
import 'package:crocuta/screens/home_content.dart';

Track _t(String id, {String? album}) => Track(
  id: id,
  title: 'Song $id',
  author: 'Artist',
  thumbnailUrl: '',
  albumId: album,
  albumName: album == null ? null : 'Album $album',
);

void main() {
  test('several tracks from the same album become a single entry', () {
    final items = groupRecentlyPlayed([
      _t('1', album: 'A'),
      _t('2', album: 'A'),
      _t('3', album: 'A'),
      _t('4', album: 'B'),
      _t('5'),
    ]);
    expect(items, hasLength(3));
    expect(items[0].isAlbum, isTrue);
    expect(items[0].track.id, '1');
    // A single track from its album stays a track.
    expect(items[1].isAlbum, isFalse);
    expect(items[1].track.id, '4');
    expect(items[2].track.id, '5');
  });

  test('the same track played twice counts once', () {
    final items = groupRecentlyPlayed([
      _t('1', album: 'A'),
      _t('9'),
      _t('1', album: 'A'),
    ]);
    expect(items.map((i) => i.track.id), ['1', '9']);
    expect(items.first.isAlbum, isFalse);
  });

  test('the album takes the place of its most recent play', () {
    final items = groupRecentlyPlayed([
      _t('x'),
      _t('1', album: 'A'),
      _t('y'),
      _t('2', album: 'A'),
    ]);
    expect(items.map((i) => i.track.id), ['x', '1', 'y']);
    expect(items[1].isAlbum, isTrue);
  });
}
