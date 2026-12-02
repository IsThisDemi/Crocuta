import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/design/app_theme.dart';
import 'package:crocuta/models/lyrics.dart';
import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/screens/lyrics_screen.dart';
import 'package:crocuta/services/player_state.dart';
import 'package:crocuta/services/storage_service.dart';

import 'package:crocuta/services/player_controller.dart';

import 'support/fake_player.dart';

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

const _track = Track(
  id: 'xyz',
  title: 'Corrente Ascensionale',
  author: 'Marea Bassa',
  thumbnailUrl: '',
);

final _lyrics = Lyrics(
  title: _track.title,
  artist: _track.author,
  lines: [
    for (var i = 0; i < 14; i++)
      LyricsLine(
        time: Duration(seconds: i * 6),
        text: i == 5
            ? 'Un verso lungo che non sta su una riga sola e deve andare a '
                  'capo senza farsi tagliare via la seconda meta'
            : 'Verso numero ${i + 1}',
      ),
  ],
);

/// A player that can be advanced: [FakePlayer] returns a fixed state, so
/// it cannot show whether the lyrics follow the track over time.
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

void main() {
  testWidgets('the lyrics follow the track as it advances', (tester) async {
    late final StorageService storage;
    await tester.runAsync(() async {
      final d = await Directory.systemTemp.createTemp('lyr2');
      storage = StorageService();
      await storage.init(path: d.path);
    });

    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final player = DrivablePlayer(
      const PlayerState(
        queue: [_track],
        currentIndex: 0,
        isPlaying: true,
        position: Duration.zero,
        duration: Duration(minutes: 2),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          playerProvider.overrideWith(() => player),
          backdropColorProvider(
            '',
          ).overrideWith((ref) async => const Color(0xFF1E4D6B)),
          lyricsProvider(
            'Corrente Ascensionale|Marea Bassa',
          ).overrideWith((ref) async => _lyrics),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const LyricsScreen(
            title: 'Corrente Ascensionale',
            artist: 'Marea Bassa',
          ),
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // exact find.text: "Verso numero 1" would also match 10-14.
    double centreOf(String text) => tester.getRect(find.text(text)).center.dy;

    final atStart = centreOf('Verso numero 1');

    // The track advances: the lyrics must scroll with it.
    player.moveTo(const Duration(seconds: 48));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final afterSeek = centreOf('Verso numero 1');

    expect(
      afterSeek,
      lessThan(atStart - 100),
      reason: 'the lyrics did not follow the track position',
    );
    // And the right line must be at the centre.
    expect((centreOf('Verso numero 9') - 932 / 2).abs(), lessThan(24));
  });

  testWidgets('the current line ends up in the centre of the screen', (
    tester,
  ) async {
    late final StorageService storage;
    await tester.runAsync(() async {
      final d = await Directory.systemTemp.createTemp('lyr');
      storage = StorageService();
      await storage.init(path: d.path);
    });

    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          playerProvider.overrideWith(
            () => FakePlayer(
              const PlayerState(
                queue: [_track],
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
          lyricsProvider(
            'Corrente Ascensionale|Marea Bassa',
          ).overrideWith((ref) async => _lyrics),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const LyricsScreen(
            title: 'Corrente Ascensionale',
            artist: 'Marea Bassa',
          ),
        ),
      ),
    );
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final active = find.textContaining('Un verso lungo');
    expect(active, findsOneWidget);
    final rect = tester.getRect(active);
    final viewportCentre = 932 / 2;
    // ignore: avoid_print
    print(
      '>>> verso: ${rect.top.toStringAsFixed(0)}..${rect.bottom.toStringAsFixed(0)} '
      'centro=${rect.center.dy.toStringAsFixed(0)}  '
      'viewport=${viewportCentre.toStringAsFixed(0)}  '
      'scarto=${(rect.center.dy - viewportCentre).toStringAsFixed(0)}',
    );
    expect(
      (rect.center.dy - viewportCentre).abs(),
      lessThan(24),
      reason: 'the current line is not centred',
    );
  });

  testWidgets('scrolling by hand the lines become sharp, then it resumes', (
    tester,
  ) async {
    late final StorageService storage;
    await tester.runAsync(() async {
      final d = await Directory.systemTemp.createTemp('lyr');
      storage = StorageService();
      await storage.init(path: d.path);
    });
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          playerProvider.overrideWith(
            () => FakePlayer(
              const PlayerState(
                queue: [_track],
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
          lyricsProvider(
            'Corrente Ascensionale|Marea Bassa',
          ).overrideWith((ref) async => _lyrics),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const LyricsScreen(
            title: 'Corrente Ascensionale',
            artist: 'Marea Bassa',
          ),
        ),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    final lines = find.descendant(
      of: find.byType(SingleChildScrollView),
      matching: find.byType(ImageFiltered),
    );
    await settle();
    // Standing still: all blurred except the current one.
    expect(lines, findsNWidgets(_lyrics.lines.length - 1));

    final gesture = await tester.startGesture(const Offset(215, 500));
    await gesture.moveBy(const Offset(0, -120));
    await settle();
    expect(
      lines,
      findsNothing,
      reason: 'while you scroll everything is readable',
    );

    await gesture.up();
    await settle();
    expect(
      lines,
      findsNothing,
      reason: 'it does not resume as soon as you lift your finger',
    );

    await tester.pump(const Duration(seconds: 3));
    await settle();
    expect(lines, findsNWidgets(_lyrics.lines.length - 1));
  });
}
