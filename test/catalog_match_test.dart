import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/services/youtube_service.dart';

({SongCandidate candidate, Duration? duration}) _c(
  String id,
  String title,
  String artists, [
  int? secs,
]) => (
  candidate: (id: id, title: title, artists: artists),
  duration: secs == null ? null : Duration(seconds: secs),
);

String? _pick(String title, String artist, int? secs, List<dynamic> cs) =>
    YouTubeService.pickCatalogSong(
      title,
      artist,
      secs == null ? null : Duration(seconds: secs),
      cs.cast(),
    );

void main() {
  test('guests in the title do not count', () {
    expect(
      YouTubeService.stripFeaturing(
        'After the Storm (feat. Tyler, The Creator & Bootsy Collins)',
      ),
      'After the Storm',
    );
    expect(YouTubeService.stripFeaturing('OMG feat. Wiz Khalifa'), 'OMG');
    expect(YouTubeService.stripFeaturing('Romeo (with X)'), 'Romeo');
    // "Feather" contains "feat": it must not be touched.
    expect(YouTubeService.stripFeaturing('Feather'), 'Feather');
  });

  test('the first performer', () {
    expect(YouTubeService.primaryArtist('Yeat & BNYX®'), 'Yeat');
    expect(
      YouTubeService.primaryArtist('BEYOND BORDERs, Hatsune Miku, Grimes'),
      'BEYOND BORDERs',
    );
    expect(YouTubeService.primaryArtist('Kid Yugi'), 'Kid Yugi');
  });

  test('the same track even with the feat on one side only', () {
    expect(
      _pick(
        'After the Storm (feat. Tyler, The Creator & Bootsy Collins)',
        'Kali Uchis',
        207,
        [_c('x', 'After The Storm', 'Kali Uchis, Tyler, The Creator', 208)],
      ),
      'x',
    );
  });

  test(
    'the duration rules out live and extended versions with the same name',
    () {
      expect(
        _pick('ADHD', 'HXG', 150, [
          _c('live', 'ADHD', 'HXG', 230),
          _c('ok', 'ADHD', 'HXG', 151),
        ]),
        'ok',
      );
      expect(
        _pick('ADHD', 'HXG', 150, [_c('live', 'ADHD', 'HXG', 230)]),
        isNull,
      );
    },
  );

  test('another artist with the same title is not the same track', () {
    expect(
      _pick('Passion', 'PinkPantheress', 138, [
        _c('no', 'Passion', 'Someone Else', 138),
      ]),
      isNull,
    );
  });

  test('the exact title first, then the one without "Radio Edit"', () {
    expect(
      _pick('Romeo', 'PinkPantheress', 120, [
        _c('radio', 'Romeo (Radio Edit)', 'PinkPantheress', 118),
        _c('esatto', 'Romeo', 'PinkPantheress', 121),
      ]),
      'esatto',
    );
    expect(
      _pick('Romeo', 'PinkPantheress', 120, [
        _c('radio', 'Romeo (Radio Edit)', 'PinkPantheress', 118),
      ]),
      'radio',
    );
  });

  test('Cyrillic titles and different capitalisation', () {
    expect(
      _pick('Силиконовый Гном', 'Мэйби Бэйби', 212, [
        _c('ok', 'СИЛИКОНОВЫЙ ГНОМ', 'Мэйби Бэйби', 213),
      ]),
      'ok',
    );
  });

  test('a renamed artist: MARINA is Marina and The Diamonds', () {
    expect(
      _pick('Homewrecker', 'Marina and The Diamonds', 202, [
        _c('ok', 'Homewrecker', 'MARINA', 203),
      ]),
      'ok',
    );
    // Without a duration to check, the reverse order is not enough.
    expect(
      _pick('Homewrecker', 'Marina and The Diamonds', 202, [
        _c('ok', 'Homewrecker', 'MARINA'),
      ]),
      isNull,
    );
  });
}
