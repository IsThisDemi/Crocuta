import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/services/player_controller.dart';

/// Applies the move to a fake queue, to check both where the item
/// ends up and what keeps playing.
(List<String>, String?) move(
  List<String> queue,
  int currentIndex,
  int from,
  int rawTo,
) {
  final plan = PlayerController.resolveMove(
    length: queue.length,
    current: currentIndex,
    from: from,
    rawTo: rawTo,
  );
  if (plan == null) return (queue, queue[currentIndex]);
  final q = [...queue];
  q.insert(plan.$1, q.removeAt(from));
  return (q, q[plan.$2]);
}

void main() {
  const q = ['a', 'b', 'c', 'd'];

  test('moves forward', () {
    // Dragging "a" between "c" and "d", ReorderableListView reports 3.
    final (out, playing) = move(q, 0, 0, 3);
    expect(out, ['b', 'c', 'a', 'd']);
    // "a" was playing: it must keep playing "a".
    expect(playing, 'a');
  });

  test('moves backward', () {
    final (out, playing) = move(q, 3, 3, 1);
    expect(out, ['a', 'd', 'b', 'c']);
    expect(playing, 'd');
  });

  test('the playing track stays the same when another one is moved', () {
    // "c" is playing. "a" is moved after it: "c" shifts back by one,
    // but it must remain the one playing.
    final (out, playing) = move(q, 2, 0, 4);
    expect(out, ['b', 'c', 'd', 'a']);
    expect(playing, 'c');
  });

  test('moving something before the playing one shifts it forward', () {
    // "b" is playing. "d" is brought to the top.
    final (out, playing) = move(q, 1, 3, 0);
    expect(out, ['d', 'a', 'b', 'c']);
    expect(playing, 'b');
  });

  test('a move that moves nothing is ignored', () {
    expect(
      PlayerController.resolveMove(length: 4, current: 0, from: 1, rawTo: 1),
      isNull,
    );
    expect(
      PlayerController.resolveMove(length: 4, current: 0, from: 1, rawTo: 2),
      isNull,
    );
  });

  test('indices outside the queue do nothing', () {
    expect(
      PlayerController.resolveMove(length: 4, current: 0, from: 9, rawTo: 1),
      isNull,
    );
    expect(
      PlayerController.resolveMove(length: 4, current: 0, from: 0, rawTo: 99),
      isNull,
    );
  });
}
