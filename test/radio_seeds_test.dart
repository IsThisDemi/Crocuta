import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/services/radio_seeds.dart';

Track t(String id) => Track(id: id, title: id, author: 'x', thumbnailUrl: '');

void main() {
  final queue = [t('a'), t('b'), t('c'), t('r1'), t('r2'), t('r3')];
  const radio = {'r1', 'r2', 'r3'};

  test('first the collection, from the track closest to the current one', () {
    // Current r2: the radio doesn't restart from r2 (a similar of the similar), but
    // from c, the last of the collection.
    expect(
      pickRadioSeed(
        queue: queue,
        current: 4,
        radioIds: radio,
        liked: const {},
        used: const {},
      )!.id,
      'c',
    );
    expect(
      pickRadioSeed(
        queue: queue,
        current: 4,
        radioIds: radio,
        liked: const {},
        used: const {'c'},
      )!.id,
      'b',
    );
  });

  test(
    'once the collection is over, only the radio tracks listened all the way through',
    () {
      const used = {'a', 'b', 'c'};
      // r2 skipped, r1 listened: we restart from r1.
      expect(
        pickRadioSeed(
          queue: queue,
          current: 4,
          radioIds: radio,
          liked: const {'r1'},
          used: used,
        )!.id,
        'r1',
      );
      // None listened all the way through: no starting point.
      expect(
        pickRadioSeed(
          queue: queue,
          current: 4,
          radioIds: radio,
          liked: const {},
          used: used,
        ),
        isNull,
      );
    },
  );

  test(
    'from the radio, tracks in the queue and recently heard are discarded',
    () {
      final pool = [t('x'), t('a'), t('y'), t('x'), t('z')];
      final out = freshRadio(pool, inQueue: {'a'}, recentlyHeard: {'z'});
      expect([for (final x in out) x.id], ['x', 'y']);
    },
  );

  test('listened all the way: 80%, or half a minute from the end', () {
    const len = Duration(minutes: 3);
    expect(listenedThrough(const Duration(seconds: 150), len), isTrue);
    expect(listenedThrough(const Duration(seconds: 20), len), isFalse);
    // With AutoMix the track exits 25 seconds early: it counts all the same.
    expect(listenedThrough(const Duration(seconds: 155), len), isTrue);
  });
}
