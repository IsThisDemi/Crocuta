import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/screens/queue_screen.dart';
import 'package:crocuta/services/player_state.dart';

import 'support/capture.dart';
import 'support/fake_player.dart';

Track _t(String id) =>
    Track(id: id, title: 'Brano $id', author: 'Tizio', thumbnailUrl: '');

void main() {
  testWidgets('on top what is playing, below only those still to come', (
    tester,
  ) async {
    await capture(
      tester,
      const QueueScreen(),
      name: 'queue_sections',
      size: const Size(430, 932),
      overrides: [
        playerProvider.overrideWith(
          () => FakePlayer(
            PlayerState(
              queue: [_t('a'), _t('b'), _t('c'), _t('d')],
              currentIndex: 1,
              isPlaying: true,
            ),
          ),
        ),
      ],
    );

    expect(find.text('Brano b'), findsOneWidget, reason: 'now playing');
    expect(find.text('Up next'), findsOneWidget);
    expect(find.text('Brano c'), findsOneWidget);
    expect(find.text('Brano d'), findsOneWidget);
    // What was already played is in the history, closed.
    expect(find.text('Brano a'), findsNothing);
    expect(find.text('History'), findsOneWidget);
    for (final m in ['Shuffle', 'Repeat', 'Autoplay']) {
      expect(find.text(m), findsOneWidget);
    }

    await tester.tap(find.text('History'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Brano a'), findsOneWidget);
  });
}
