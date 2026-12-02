import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/services/replay.dart';

Track _t(String id, String author, {String? album, String? artistId}) => Track(
  id: id,
  title: 'Brano $id',
  author: author,
  thumbnailUrl: 'art-$id',
  albumId: album == null ? null : 'MPRE_$album',
  albumName: album,
  artistId: artistId,
);

void main() {
  // Wednesday 23 September 2026, mid-day.
  final now = DateTime(2026, 9, 23, 14);

  test('periods start at midnight: Monday, the first, January', () {
    expect(ReplayPeriod.week.start(now), DateTime(2026, 9, 21));
    expect(ReplayPeriod.month.start(now), DateTime(2026, 9));
    expect(ReplayPeriod.year.start(now), DateTime(2026));
    expect(ReplayPeriod.allTime.start(now), isNull);
  });

  final tracks = {
    'a': _t('a', 'Yeat', album: 'ADL', artistId: 'UCyeat'),
    'b': _t('b', 'Yeat & Drake', album: 'ADL'),
    'c': _t('c', 'Nettspend'),
  };
  final log = [
    ('a', DateTime(2026, 9, 22, 10), 200), // this week
    ('a', DateTime(2026, 9, 22, 11), 200),
    ('c', DateTime(2026, 9, 22, 12), 900), // a single listen, but a long one
    ('b', DateTime(2026, 9, 2), 180), // this month, not this week
    ('c', DateTime(2025, 12, 31), 100), // last year
  ];

  ReplaySummary replay(
    ReplayPeriod p, {
    Map<String, String> photos = const {},
  }) => buildReplay(
    period: p,
    now: now,
    allTime: const {
      'a': TrackStats(playCount: 40, totalSeconds: 8000),
      'c': TrackStats(playCount: 5, totalSeconds: 1000),
    },
    log: log,
    tracks: tracks,
    artistPhotos: photos,
  );

  test('the week counts only its own listens, by time listened', () {
    final w = replay(ReplayPeriod.week);
    expect(w.plays, 3);
    expect(w.seconds, 1300);
    expect(w.songs, 2);
    // c: one listen of 900 s beats a: two of 200.
    expect(w.tracks.map((t) => t.track.id), ['c', 'a']);
  });

  test('the month includes the week and the rest of the month', () {
    final m = replay(ReplayPeriod.month);
    expect(m.plays, 4);
    // Yeat counts a and b together ("Yeat & Drake" is his).
    final yeat = m.artists.firstWhere((a) => a.name == 'Yeat');
    expect(yeat.plays, 3);
    expect(yeat.artistId, 'UCyeat');
    expect(m.albums.single.album.title, 'ADL');
    expect(m.albums.single.plays, 3);
  });

  test("all time reads the totals, not the log", () {
    final all = replay(ReplayPeriod.allTime);
    expect(all.plays, 45);
    expect(all.seconds, 9000);
    expect(all.tracks.first.track.id, 'a');
  });

  test("a followed artist's photo wins over the cover", () {
    final m = replay(ReplayPeriod.month, photos: {'Yeat': 'faccia'});
    expect(m.artists.firstWhere((a) => a.name == 'Yeat').artwork, 'faccia');
    expect(m.artists.firstWhere((a) => a.name == 'Nettspend').artwork, 'art-c');
  });

  test('says since when it counts', () {
    expect(replay(ReplayPeriod.year).countingSince, DateTime(2025, 12, 31));
  });

  test('all time: totals inflated by another device do not count', () {
    // Hope, as it arrived from the sync: 29 listens and the full cap,
    // 29 x (110 + 30) s, from the PC that also counted pauses. The log has
    // 19 for 981 s: skipped, partial, a couple whole.
    final hope = Track(
      id: 'h',
      title: 'Hope',
      author: 'XXXTENTACION',
      thumbnailUrl: 'art-h',
      duration: const Duration(seconds: 110),
    );
    final hopeLog = [
      for (var i = 0; i < 19; i++)
        ('h', DateTime(2026, 9, 20, 10, i), i < 9 ? 109 : 0),
    ];
    final r = buildReplay(
      period: ReplayPeriod.allTime,
      now: now,
      allTime: const {'h': TrackStats(playCount: 29, totalSeconds: 4060)},
      log: hopeLog,
      tracks: {'h': hope},
    );
    expect(r.tracks.single.plays, 29);
    // 981 s logged + 10 old listens at the log's average.
    expect(r.tracks.single.seconds, 981 + (10 * 981 / 19).round());
    expect(r.seconds, lessThan(4060 ~/ 2));
  });

  test('all time, without a log: at most the duration per listen', () {
    final t = Track(
      id: 'x',
      title: 'X',
      author: 'Y',
      thumbnailUrl: '',
      duration: const Duration(seconds: 100),
    );
    final r = buildReplay(
      period: ReplayPeriod.allTime,
      now: now,
      allTime: const {'x': TrackStats(playCount: 10, totalSeconds: 1300)},
      log: const [],
      tracks: {'x': t},
    );
    expect(r.tracks.single.seconds, 1000);
  });

  test('the artist count is of all of them, not of the ranking', () {
    final many = {for (var i = 0; i < 30; i++) 't$i': _t('t$i', 'Artista $i')};
    final r = buildReplay(
      period: ReplayPeriod.allTime,
      now: now,
      allTime: {
        for (var i = 0; i < 30; i++)
          't$i': TrackStats(playCount: 1, totalSeconds: 100 + i),
      },
      log: const [],
      tracks: many,
    );
    expect(r.artists.length, 12);
    expect(r.artistCount, 30);
    expect(r.songs, 30);
  });
}
