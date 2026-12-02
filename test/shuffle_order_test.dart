import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/services/shuffle_order.dart';

void main() {
  test('shuffled, all of them and only once', () {
    final ids = [for (var i = 0; i < 30; i++) 'b$i'];
    for (var seed = 0; seed < 20; seed++) {
      final out = shuffleUpcoming(
        ids,
        isRadio: (_) => false,
        random: Random(seed),
      );
      expect(out.toSet(), ids.toSet());
      expect(out.length, ids.length);
    }
    // And really shuffled: with thirty tracks, the same order is a case
    // that does not happen.
    expect(
      shuffleUpcoming(ids, isRadio: (_) => false, random: Random(1)),
      isNot(ids),
    );
  });

  test('radio tracks stay at the end, in their order', () {
    final own = [for (var i = 0; i < 10; i++) 'b$i'];
    const radio = ['r0', 'r1', 'r2'];
    final out = shuffleUpcoming(
      [...own.sublist(0, 5), 'r0', 'r1', ...own.sublist(5), 'r2'],
      isRadio: (t) => t.startsWith('r'),
      random: Random(3),
    );
    expect(out.sublist(0, 10).toSet(), own.toSet());
    expect(out.sublist(10), radio);
  });

  test('with shuffle off the collection order comes back', () {
    const original = {'a': 0, 'b': 1, 'c': 2, 'd': 3};
    final out = unshuffleUpcoming([
      'd',
      'x',
      'b',
      'c',
      'y',
    ], originalIndex: (t) => original[t]);
    // Those of the collection in their place; the ones added later at the
    // end, as they were.
    expect(out, ['b', 'c', 'd', 'x', 'y']);
  });
}
