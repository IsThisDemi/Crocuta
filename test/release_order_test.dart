import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/artist.dart';
import 'package:crocuta/screens/home_content.dart';
import 'package:crocuta/services/follows_controller.dart';

NewRelease _r(String id, {DateTime? date, int? year}) => NewRelease(
  album: AlbumCard(browseId: id, title: id, subtitle: '', thumbnailUrl: ''),
  artistName: 'A',
  year: year,
  date: date,
);

void main() {
  test('most recent first by real date; without a date the year counts', () {
    final list = [
      _r('old', date: DateTime(2023, 3, 1)),
      _r('yesterday', date: DateTime(2026, 10, 11)),
      _r('without-anything'),
      _r('year-only', year: 2025),
      _r('september', date: DateTime(2026, 9, 2)),
    ]..sort((x, y) => y.sortKey.compareTo(x.sortKey));
    expect(list.map((r) => r.album.browseId), [
      'yesterday',
      'september',
      'year-only',
      'old',
      'without-anything',
    ]);
  });

  test('day for recent releases, year for the others', () {
    final now = DateTime(2026, 10, 12);
    expect(
      releaseSubtitle(_r('x', date: DateTime(2026, 10, 9)), now: now),
      'A · Oct 9',
    );
    expect(
      releaseSubtitle(
        _r('x', date: DateTime(2024, 5, 1)).withDate(DateTime(2024, 5, 1)),
        now: now,
      ),
      'A · 2024',
    );
    expect(releaseSubtitle(_r('x'), now: now), 'A');
  });
}
