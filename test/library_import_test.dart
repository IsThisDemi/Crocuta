import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/services/library_import.dart';
import 'package:crocuta/services/library_views.dart';

Track _t(String id, String title, String author) =>
    Track(id: id, title: title, author: author, thumbnailUrl: '');

void main() {
  final crocuta = [
    _t('p', 'Passion', 'PinkPantheress'),
    _t('y', 'ON NOTHING', 'Yeat'),
  ];
  final dates = {'p': 5000000, 'y': 6000000};

  test('no duplicates: same id, same song with another id, repeats', () {
    final plan = planLibraryImport(
      existing: crocuta,
      existingAddedAt: dates,
      incoming: [
        _t('y', 'ON NOTHING', 'Yeat'), // same id
        // The same song, taken from the music video.
        _t('p-video', 'Passion (Official Video)', 'PinkPantheress'),
        _t('a', 'After the Storm (feat. Tyler)', 'Kali Uchis'),
        _t('a2', 'After The Storm', 'Kali Uchis, Tyler'), // repeated
        _t('b', 'Homewrecker', 'MARINA'),
      ],
      now: 9000000,
    );
    expect(plan.tracks.map((t) => t.id), ['a', 'b']);
  });

  test('imported ones come after Crocuta\'s, in their own order', () {
    final plan = planLibraryImport(
      existing: crocuta,
      existingAddedAt: dates,
      incoming: [
        _t('a', 'Primo', 'X'),
        _t('b', 'Secondo', 'X'),
        _t('c', 'Terzo', 'X'),
      ],
      now: 9000000,
    );
    // All before Crocuta's oldest, and in decreasing order.
    expect(plan.addedAt, [4999000, 4998000, 4997000]);

    final all = [...plan.tracks.reversed, ...crocuta];
    final merged = {
      ...dates,
      for (var i = 0; i < plan.tracks.length; i++)
        plan.tracks[i].id: plan.addedAt[i],
    };
    expect(recentlyAdded(all, merged).map((t) => t.id), [
      'y',
      'p',
      'a',
      'b',
      'c',
    ]);
  });

  test('with no liked songs on Crocuta it starts from now', () {
    final plan = planLibraryImport(
      existing: const [],
      existingAddedAt: const {},
      incoming: [_t('a', 'Primo', 'X')],
      now: 9000000,
    );
    expect(plan.addedAt, [8999000]);
  });

  test('undated liked songs stay above the imported ones, in order', () {
    final existing = [
      _t('nuovo', 'Nuovo', 'X'),
      _t('vecchio1', 'Vecchio uno', 'X'),
      _t('vecchio2', 'Vecchio due', 'X'),
    ];
    final plan = planLibraryImport(
      existing: existing,
      existingAddedAt: {'nuovo': 5000000},
      incoming: [_t('a', 'Importato', 'Y')],
      now: 9000000,
    );
    final merged = {
      'nuovo': 5000000,
      ...plan.datedExisting,
      'a': plan.addedAt.single,
    };
    final all = [...existing, ...plan.tracks];
    expect(recentlyAdded(all, merged).map((t) => t.id), [
      'nuovo',
      // In the order "Recently Added" already showed them.
      'vecchio2',
      'vecchio1',
      'a',
    ]);
  });
}
