import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/screens/app_shell.dart';
import 'package:crocuta/services/player_state.dart';
import 'package:crocuta/widgets/den_rail.dart';
import 'package:crocuta/widgets/spot_controls.dart';
import 'package:crocuta/widgets/word_tab_bar.dart';

import 'support/capture.dart';
import 'support/fake_player.dart';

const _track = Track(
  id: 'abc123',
  title: 'Where Do We Go',
  author: 'Ayra Starr',
  thumbnailUrl: '',
);

final _playing = [
  playerProvider.overrideWith(
    () => FakePlayer(
      const PlayerState(
        queue: [_track],
        currentIndex: 0,
        isPlaying: true,
        position: Duration(seconds: 50),
        duration: Duration(seconds: 200),
      ),
    ),
  ),
];

/// Macchia's shell has two forms: the den on the left when there's room,
/// the words at the bottom on the phone. Never both.
void main() {
  testWidgets('wide window: the den on the left, no bar at the bottom', (
    tester,
  ) async {
    await capture(
      tester,
      const AppShell(),
      name: 'macchia_shell_largo',
      size: const Size(1300, 820),
      overrides: _playing,
    );
    expect(find.byType(DenRail), findsOneWidget);
    expect(find.byType(WordTabBar), findsNothing);
    // The track being played sits at the bottom of the den.
    expect(
      find.descendant(
        of: find.byType(DenRail),
        matching: find.text('Where Do We Go'),
      ),
      findsOneWidget,
    );
    expect(tester.getRect(find.byType(DenRail)).left, 0);
  });

  testWidgets('phone: the words at the bottom with the mini player above', (
    tester,
  ) async {
    await capture(
      tester,
      const AppShell(),
      name: 'macchia_shell_telefono',
      overrides: _playing,
    );
    expect(find.byType(DenRail), findsNothing);
    expect(find.byType(WordTabBar), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(WordTabBar),
        matching: find.byType(SpotPlayButton),
      ),
      findsOneWidget,
    );
    final bar = tester.getRect(find.byType(WordTabBar));
    expect(bar.bottom, 932);
    for (final word in ['Home', 'Search', 'Library', 'Queue']) {
      expect(
        find.descendant(of: find.byType(WordTabBar), matching: find.text(word)),
        findsOneWidget,
      );
    }
  });

  testWidgets('tapping a word changes section', (tester) async {
    await capture(
      tester,
      const AppShell(),
      name: 'macchia_shell_libreria',
      overrides: _playing,
      interact: (t) async {
        await t.tap(
          find.descendant(
            of: find.byType(WordTabBar),
            matching: find.text('Library'),
          ),
        );
      },
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AppShell)),
    );
    expect(container.read(navTabProvider), 2);
  });
}
