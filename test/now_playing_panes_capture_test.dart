import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/lyrics.dart';
import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/screens/now_playing_screen.dart';
import 'package:crocuta/services/karaoke.dart';
import 'package:crocuta/services/player_state.dart';

import 'support/capture.dart';
import 'support/fake_player.dart';

const _track = Track(
  id: 'xyz',
  title: 'Corrente Ascensionale',
  author: 'Marea Bassa',
  thumbnailUrl: '',
);

const _next = [
  Track(
    id: 'a',
    title: 'Vento di Terra',
    author: 'Marea Bassa',
    thumbnailUrl: '',
  ),
  Track(id: 'b', title: 'Scogliera', author: 'Onde Corte', thumbnailUrl: ''),
  Track(id: 'c', title: 'Faro Spento', author: 'Marea Bassa', thumbnailUrl: ''),
];

final _lyrics = Lyrics(
  title: _track.title,
  artist: _track.author,
  lines: [
    for (var i = 0; i < 14; i++)
      LyricsLine(
        time: Duration(seconds: i * 6),
        text: 'Verso numero ${i + 1} del brano',
      ),
  ],
);

final _overrides = [
  playerProvider.overrideWith(
    () => FakePlayer(
      const PlayerState(
        queue: [_track, ..._next],
        currentIndex: 0,
        isPlaying: true,
        position: Duration(seconds: 32),
        duration: Duration(minutes: 2),
      ),
    ),
  ),
  backdropColorProvider(
    '',
  ).overrideWith((ref) async => const Color(0xFF1E4D6B)),
  upNextProvider('xyz|Marea Bassa').overrideWith((ref) async => <Track>[]),
  lyricsProvider(
    'Corrente Ascensionale|Marea Bassa',
  ).overrideWith((ref) async => _lyrics),
];

void main() {
  for (final pane in ['Lyrics', 'Queue', 'Equalizer']) {
    testWidgets('capture: player with $pane', (tester) async {
      await capture(
        tester,
        const NowPlayingScreen(),
        name: 'player_${pane.toLowerCase()}',
        overrides: _overrides,
        interact: (tester) async {
          await tester.tap(find.byTooltip(pane));
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pump();
        },
      );
    });
  }

  // On a wide window, lyrics and queue sit beside the player instead of
  // taking its place: cover and controls on the left, the panel at full
  // height on the right.
  for (final pane in ['Lyrics', 'Queue']) {
    testWidgets('capture: wide player with $pane', (tester) async {
      await capture(
        tester,
        const NowPlayingScreen(),
        name: 'player_${pane.toLowerCase()}_largo',
        size: const Size(1400, 880),
        overrides: _overrides,
        interact: (tester) async {
          await tester.tap(find.byTooltip(pane));
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pump();
        },
      );
      // The player column slid to the left, the panel is to its right: not
      // on top, not in the center.
      final art = tester.getRect(find.byTooltip('Previous'));
      final panel = tester.getRect(
        find.text(
          pane == 'Lyrics' ? 'Verso numero 1 del brano' : 'Vento di Terra',
        ),
      );
      expect(art.center.dx, lessThan(700));
      expect(panel.left, greaterThan(art.right));
    });
  }

  // Toggles that are on show in the "…" button, and the menu lists them
  // all with their state.
  testWidgets('capture: toggles menu', (tester) async {
    await capture(
      tester,
      const NowPlayingScreen(),
      name: 'player_menu',
      overrides: [
        // The first is the player: here we need one with the toggles on,
        // and two overrides of the same provider are not allowed.
        ..._overrides.skip(1),
        playerProvider.overrideWith(
          () => FakePlayer(
            const PlayerState(
              queue: [_track, ..._next],
              currentIndex: 0,
              isPlaying: true,
              shuffle: true,
              repeat: RepeatMode.one,
              position: Duration(seconds: 32),
              duration: Duration(minutes: 2),
            ),
          ),
        ),
      ],
      interact: (tester) async {
        expect(find.byIcon(Icons.shuffle_rounded), findsOneWidget);
        expect(find.byIcon(Icons.repeat_one), findsOneWidget);
        await tester.tap(find.byTooltip('More'));
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
    expect(find.text('Shuffle: on'), findsOneWidget);
    expect(find.text('Repeat: this song'), findsOneWidget);
    expect(find.text('AutoMix: off'), findsOneWidget);
    expect(find.text('Endless queue: off'), findsOneWidget);
    expect(find.text('Sleep timer…'), findsOneWidget);
  });

  // Karaoke while it prepares the backing track: the microphone fills up.
  testWidgets('capture: karaoke preparing', (tester) async {
    await capture(
      tester,
      const NowPlayingScreen(),
      name: 'player_sing_preparing',
      overrides: [
        ..._overrides,
        karaokeProvider.overrideWith(
          (ref) => const KaraokeState(enabled: true, preparing: 0.45),
        ),
      ],
      interact: (tester) async {
        await tester.tap(find.byTooltip('Lyrics'));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();
      },
    );
  });
}
