import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/screens/queue_screen.dart';
import 'package:crocuta/services/player_state.dart';
import 'package:crocuta/widgets/sub_page.dart';

import 'support/capture.dart';
import 'support/fake_player.dart';

const track = Track(
  id: 'x1',
  title: 'Fame is a Gun',
  author: 'Addison Rae',
  thumbnailUrl: '',
);

final playing = [
  playerProvider.overrideWith(
    () => FakePlayer(
      const PlayerState(queue: [track], currentIndex: 0, isPlaying: true),
    ),
  ),
];

void main() {
  testWidgets('the queue opened from the player does not double the margin', (
    tester,
  ) async {
    await capture(
      tester,
      const SubPage(child: QueueScreen()),
      name: 'queue_from_player',
      size: const Size(430, 932),
      safeAreaTop: 59,
      overrides: playing,
    );
    final pushed = tester.getRect(find.text('Queue')).top;

    await capture(
      tester,
      const QueueScreen(),
      name: 'queue_from_navbar',
      size: const Size(430, 932),
      safeAreaTop: 59,
      overrides: playing,
    );
    final root = tester.getRect(find.text('Queue')).top;

    // Opened from the playing track, the queue sits inside a SubPage, which
    // already has its own glass bar: the title moves down by that, not by
    // double. It used to add its own SafeArea too, and opened with about
    // two hundred pixels of empty space above the title.
    expect(pushed, greaterThan(root));
    expect(
      pushed - root,
      lessThan(80),
      reason: 'the difference must be the bar, not bar + safe area',
    );
  });
}
