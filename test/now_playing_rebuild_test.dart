import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/design/app_theme.dart';
import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/screens/now_playing_screen.dart';
import 'package:crocuta/services/player_controller.dart';
import 'package:crocuta/services/player_state.dart';
import 'package:crocuta/services/storage_service.dart';
import 'package:crocuta/widgets/album_link.dart';
import 'package:crocuta/widgets/liquid.dart';

/// A player that can be advanced during the test.
class DrivablePlayer extends PlayerController {
  DrivablePlayer(this._state);
  PlayerState _state;

  @override
  PlayerState build() => _state;

  void moveTo(Duration position) {
    _state = _state.copyWith(position: position);
    state = _state;
  }
}

const track = Track(
  id: 'x1',
  title: 'Fame is a Gun',
  author: 'Addison Rae',
  thumbnailUrl: '',
  duration: Duration(seconds: 180),
);

void main() {
  testWidgets('the advancing position does not rebuild the player', (
    tester,
  ) async {
    late final StorageService storage;
    late final Directory dir;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('crocuta_rebuild');
      storage = StorageService();
      await storage.init(path: dir.path);
    });
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    final player = DrivablePlayer(
      const PlayerState(
        queue: [track],
        currentIndex: 0,
        isPlaying: true,
        // It is needed by the bar: with a zero total it shows "--:--" and also
        // zeroes the elapsed time, so the clock would seem stopped for a
        // reason that has nothing to do with what is being verified.
        duration: Duration(seconds: 180),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          playerProvider.overrideWith(() => player),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const NowPlayingScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    // The signal is identity, not a counter: if the screen does not
    // rebuild, the widgets its `build` constructs stay the same
    // objects. AlbumLink works because it is not `const` — it carries the
    // track and the style, so every rebuild necessarily makes a new
    // one.
    AlbumLink backdrop() => tester.widget<AlbumLink>(find.byType(AlbumLink));
    final before = backdrop();

    // Half a second of playback, as libmpv emits it.
    for (var ms = 100; ms <= 500; ms += 100) {
      player.moveTo(Duration(milliseconds: ms));
      await tester.pump();
    }

    // Before, this screen watched the player's whole state: five
    // advances meant five rebuilds of the whole tree,
    // blurred background included. At 60fps it is one rebuild every six to
    // twelve frames, and it was felt as regular stutters while scrolling.
    expect(
      identical(backdrop(), before),
      isTrue,
      reason: 'the player must not rebuild as time passes',
    );

    // But the clock must keep running, otherwise the stutters
    // would have been "solved" by switching off what was moving.
    player.moveTo(const Duration(seconds: 42));
    await tester.pump();
    expect(find.text('0:42'), findsOneWidget);
  });

  testWidgets(
    'the fixed buttons are system glass, the scrolling ones are not',
    (tester) async {
      late final StorageService storage;
      late final Directory dir;
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('crocuta_glass');
        storage = StorageService();
        await storage.init(path: dir.path);
      });
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            playerProvider.overrideWith(
              () => DrivablePlayer(
                const PlayerState(
                  queue: [track],
                  currentIndex: 0,
                  duration: Duration(seconds: 180),
                ),
              ),
            ),
          ],
          child: MaterialApp(
            theme: buildAppTheme(),
            home: const NowPlayingScreen(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      // At the top there is no longer an arrow but the drawer's little bar, as
      // in Apple Music: no glass button.
      expect(find.byIcon(Icons.arrow_back_ios_new), findsNothing);

      // Those inside the scroll are not glass at all: bare icons, as in
      // Apple Music. Above all not system glass: a platform view per
      // button, moved at every frame, is a cost this screen
      // must not take back on.
      for (final icon in [Icons.shuffle_rounded, Icons.skip_next_rounded]) {
        expect(
          find.ancestor(
            of: find.byIcon(icon),
            matching: find.byType(GlassCircleIconButton),
          ),
          findsNothing,
        );
      }
    },
  );

  testWidgets('when paused the cover shrinks, when playing it grows back', (
    tester,
  ) async {
    late final StorageService storage;
    late final Directory dir;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('crocuta_scale');
      storage = StorageService();
      await storage.init(path: dir.path);
    });
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    Future<double> scaleWhen({
      required bool playing,
      bool loading = false,
    }) async {
      await tester.pumpWidget(
        // New key for each case: re-pumping a ProviderScope with other
        // overrides keeps the previous container, and the same
        // player would always be measured — the test would pass vacuously.
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            playerProvider.overrideWith(
              () => DrivablePlayer(
                PlayerState(
                  queue: const [track],
                  currentIndex: 0,
                  isPlaying: playing,
                  isLoading: loading,
                  duration: const Duration(seconds: 180),
                ),
              ),
            ),
          ],
          child: MaterialApp(
            theme: buildAppTheme(),
            home: const NowPlayingScreen(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      return tester
          .widget<AnimatedScale>(find.byType(AnimatedScale).first)
          .scale;
    }

    expect(await scaleWhen(playing: true), 1.0);
    expect(await scaleWhen(playing: false), lessThan(1.0));
    // During loading it stays big: between one track and the next isPlaying
    // is false for an instant, and the cover would pulse.
    expect(await scaleWhen(playing: false, loading: true), 1.0);
  });
}
