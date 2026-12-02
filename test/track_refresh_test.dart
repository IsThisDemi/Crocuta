import 'package:flutter_test/flutter_test.dart';
import 'package:crocuta/models/track.dart';

const _old = Track(
  id: 'x',
  title: 'CLUB TEST (con IvanBi, Diss Gacha) (con IvanBi e Diss Gacha)',
  author: 'Sala',
  duration: Duration(minutes: 2, seconds: 14),
  thumbnailUrl: 'https://img.youtube.com/vi/x/hqdefault.jpg',
  albumId: 'MPREb_vecchio',
);

void main() {
  test('takes the new one where there is one', () {
    const fresh = Track(
      id: 'x',
      title: 'CLUB TEST (con IvanBi, Diss Gacha)',
      author: 'Sala, IvanBi e Diss Gacha',
      thumbnailUrl: 'https://yt3.googleusercontent.com/quadrata',
      plays: '3,8 Mln riproduzioni',
    );
    final out = _old.refreshedFrom(fresh);
    expect(out.title, 'CLUB TEST (con IvanBi, Diss Gacha)');
    expect(out.author, 'Sala, IvanBi e Diss Gacha');
    expect(out.thumbnailUrl, contains('yt3.googleusercontent'));
    expect(out.plays, '3,8 Mln riproduzioni');
  });

  test('keeps the old one where the new one has nothing', () {
    // A search result carries neither the album id nor the duration:
    // replacing would erase data we already had.
    const fresh = Track(
      id: 'x',
      title: 'CLUB TEST',
      author: 'Sala',
      thumbnailUrl: 'https://yt3.googleusercontent.com/quadrata',
    );
    final out = _old.refreshedFrom(fresh);
    expect(out.albumId, 'MPREb_vecchio');
    expect(out.duration, const Duration(minutes: 2, seconds: 14));
  });

  test('a fallback cover does not dislodge the real one', () {
    const good = Track(
      id: 'x',
      title: 't',
      author: 'a',
      thumbnailUrl: 'https://yt3.googleusercontent.com/quadrata',
    );
    const withFallback = Track(
      id: 'x',
      title: 't',
      author: 'a',
      thumbnailUrl: 'https://img.youtube.com/vi/x/hqdefault.jpg',
    );
    expect(
      good.refreshedFrom(withFallback).thumbnailUrl,
      contains('yt3.googleusercontent'),
    );
    // The other way round it does update: better a real cover.
    expect(
      withFallback.refreshedFrom(good).thumbnailUrl,
      contains('yt3.googleusercontent'),
    );
  });

  test('a different track is not touched', () {
    const other = Track(id: 'y', title: 'altro', author: 'b', thumbnailUrl: '');
    expect(_old.refreshedFrom(other).title, _old.title);
  });
}
