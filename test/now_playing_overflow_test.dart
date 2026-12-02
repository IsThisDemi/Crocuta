import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/design/app_theme.dart';
import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/screens/now_playing_screen.dart';
import 'package:crocuta/services/player_state.dart';
import 'package:crocuta/services/storage_service.dart';
import 'package:crocuta/widgets/app_background.dart';

import 'support/fake_player.dart';

/// Real title returned by YouTube Music: the feat group is duplicated
/// in their data (a single `run` contains both), so it wraps onto two
/// lines and is the worst case for the block's height.
const long = Track(
  id: 'xyz',
  title: 'CLUB TEST (con IvanBi, Diss Gacha) (con IvanBi e Diss Gacha)',
  author: 'Sala, IvanBi, Diss Gacha',
  duration: Duration(minutes: 3, seconds: 42),
  thumbnailUrl: '',
  albumName: 'Nebbia in Pianura Padana Occidentale',
);

void main() {
  // The player promises to fit on a single screen: that promise is
  // exactly what makes it overflow when the window is small or the
  // title wraps. Here many sizes are tried with a real long title
  // and none is allowed to produce an overflow.
  testWidgets('playback does not overflow at any size', (tester) async {
    late final StorageService storage;
    await tester.runAsync(() async {
      final d = await Directory.systemTemp.createTemp('sweep');
      storage = StorageService();
      await storage.init(path: d.path);
    });

    final bad = <String>[];
    for (final w in [300.0, 320.0, 360.0, 390.0, 430.0, 520.0, 800.0]) {
      for (var h = 380.0; h <= 1000.0; h += 10) {
        tester.view.physicalSize = Size(w, h);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              storageServiceProvider.overrideWithValue(storage),
              playerProvider.overrideWith(
                () => FakePlayer(
                  const PlayerState(
                    queue: [long],
                    currentIndex: 0,
                    isPlaying: true,
                    position: Duration(minutes: 1, seconds: 18),
                    duration: Duration(minutes: 3, seconds: 42),
                  ),
                ),
              ),
              backdropColorProvider(
                '',
              ).overrideWith((ref) async => const Color(0xFF1E4D6B)),
              upNextProvider(
                'xyz|Sala, IvanBi, Diss Gacha',
              ).overrideWith((ref) async => <Track>[]),
            ],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildAppTheme(),
              home: Material(
                type: MaterialType.transparency,
                child: AppBackground(child: const NowPlayingScreen()),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        final e = tester.takeException();
        if (e != null) bad.add('${w.toInt()}x${h.toInt()}: $e');
      }
    }
    tester.view.reset();
    expect(bad, isEmpty, reason: 'sizes that overflow:\n${bad.join("\n")}');
  });

  // Lyrics and queue open inside the player, in place of the cover: the
  // same promise of not overflowing holds with them open too.
  testWidgets('lyrics and queue open in the player do not overflow', (
    tester,
  ) async {
    late final StorageService storage;
    await tester.runAsync(() async {
      final d = await Directory.systemTemp.createTemp('panes');
      storage = StorageService();
      await storage.init(path: d.path);
    });

    final bad = <String>[];
    for (final pane in ['Lyrics', 'Queue']) {
      for (final size in const [
        Size(320, 568),
        Size(390, 844),
        Size(430, 932),
        Size(800, 600),
      ]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              storageServiceProvider.overrideWithValue(storage),
              playerProvider.overrideWith(
                () => FakePlayer(
                  const PlayerState(
                    queue: [long, long, long],
                    currentIndex: 0,
                    isPlaying: true,
                  ),
                ),
              ),
              backdropColorProvider(
                '',
              ).overrideWith((ref) async => const Color(0xFF1E4D6B)),
              upNextProvider(
                'xyz|Sala, IvanBi, Diss Gacha',
              ).overrideWith((ref) async => <Track>[]),
              lyricsProvider(
                '${long.title}|${long.author}',
              ).overrideWith((ref) async => null),
            ],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildAppTheme(),
              home: Material(
                type: MaterialType.transparency,
                child: AppBackground(child: const NowPlayingScreen()),
              ),
            ),
          ),
        );
        await tester.pump();
        // On the shortest windows the bottom row sits below the fold.
        await tester.ensureVisible(find.byTooltip(pane));
        await tester.pump();
        await tester.tap(find.byTooltip(pane));
        await tester.pump(const Duration(milliseconds: 500));
        // One more frame: the text arrives after the one that asks for it.
        await tester.pump();
        final e = tester.takeException();
        if (e != null) {
          bad.add('$pane ${size.width.toInt()}x${size.height.toInt()}: $e');
        }
        // The panel is really there, and the cover has made room.
        expect(
          find.text(pane == 'Lyrics' ? 'No lyrics for this song.' : 'Up next'),
          findsOneWidget,
        );
      }
    }
    tester.view.reset();
    expect(bad, isEmpty, reason: 'sizes that overflow:\n${bad.join("\n")}');
  });

  // On desktop all the controls, the bottom row included, fit in the
  // window: in a Mac window 609 points tall the row ended up beyond
  // the edge, below the player's minimum height.
  testWidgets('the bottom row stays inside the window', (tester) async {
    late final StorageService storage;
    await tester.runAsync(() async {
      final d = await Directory.systemTemp.createTemp('fits');
      storage = StorageService();
      await storage.init(path: d.path);
    });
    final bad = <String>[];
    for (final size in const [
      Size(804, 609),
      Size(1000, 540),
      Size(700, 500),
      Size(1400, 900),
    ]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            playerProvider.overrideWith(
              () => FakePlayer(
                const PlayerState(
                  queue: [long],
                  currentIndex: 0,
                  isPlaying: true,
                  duration: Duration(minutes: 3),
                ),
              ),
            ),
            backdropColorProvider(
              '',
            ).overrideWith((ref) async => const Color(0xFF1E4D6B)),
            upNextProvider(
              'xyz|Sala, IvanBi, Diss Gacha',
            ).overrideWith((ref) async => <Track>[]),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(),
            home: Material(
              type: MaterialType.transparency,
              child: AppBackground(child: const NowPlayingScreen()),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      final queue = tester.getRect(find.byTooltip('Queue'));
      if (queue.bottom > size.height) {
        bad.add(
          '${size.width.toInt()}x${size.height.toInt()}: ${queue.bottom}',
        );
      }
    }
    tester.view.reset();
    expect(bad, isEmpty, reason: 'bottom row outside:\n${bad.join("\n")}');
  });
}
