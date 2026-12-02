import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/widgets/top_picks.dart';

Track _t(String id, String author, {String? artistId}) => Track(
  id: id,
  title: id,
  author: author,
  thumbnailUrl: 'art-$id',
  artistId: artistId,
);

void main() {
  test("the main artist counts once, even with a feat", () {
    final picks = topPicks(
      stats: const {
        'a': TrackStats(playCount: 3),
        'b': TrackStats(playCount: 5),
        'c': TrackStats(playCount: 4),
        'd': TrackStats(playCount: 1),
      },
      known: [
        _t('a', 'Yeat', artistId: 'UCyeat'),
        _t('b', 'Yeat & Nettspend'),
        _t('c', 'Nettspend'),
        _t('d', 'Kid Yugi'),
      ],
    );

    expect(picks.map((p) => p.artist), ['Yeat', 'Nettspend']);
    // Yeat: 3 + 5, and the seed is his most played track.
    expect(picks.first.plays, 8);
    expect(picks.first.seed.id, 'b');
    expect(picks.first.artistId, 'UCyeat');
    // A single play is not enough for a station.
    expect(picks.any((p) => p.artist == 'Kid Yugi'), isFalse);
  });
}
