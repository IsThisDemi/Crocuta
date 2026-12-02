import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/lyrics.dart';
import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/screens/party_screen.dart';
import 'package:crocuta/services/party.dart';
import 'package:crocuta/services/player_state.dart';

import 'support/capture.dart';
import 'support/fake_player.dart';

Track _song(String id, String title, String author) =>
    Track(id: id, title: title, author: author, thumbnailUrl: '');

final _queue = [
  _song('a', 'Night Drive', 'Low Tide'),
  _song('b', 'Open Water', 'Harbor Lights'),
  _song('c', 'Glass Hours', 'The Quiet Rooms'),
  _song('d', 'Paper Moons', 'Saltwater Club'),
];

/// A party already on, with two guests.
class _FakeParty extends PartyController {
  @override
  PartyState build() => PartyState(
    url: 'http://192.168.1.20:8788/p/0a1b2c3d4e5f/',
    guests: const {'g1': 'Anna', 'g2': 'Marco'},
    requests: {
      'b': PartyRequest(track: _queue[1], guestId: 'g1', guestName: 'Anna'),
      'c': PartyRequest(track: _queue[2], guestId: 'g2', guestName: 'Marco'),
    },
  );

  @override
  Future<void> start() async {}
}

final _lyrics = Lyrics(
  title: 'Night Drive',
  artist: 'Low Tide',
  lines: const [
    LyricsLine(
      time: Duration(seconds: 50),
      text: 'Headlights on the empty road',
    ),
    LyricsLine(
      time: Duration(seconds: 58),
      text: 'We keep driving till the morning',
    ),
  ],
);

/// The app's real fonts, so the captures show the text and not boxes.
Future<void> _loadFonts() async {
  for (final (family, file) in [
    ('Outfit', 'assets/fonts/Outfit-Variable.ttf'),
    ('Inter', 'assets/fonts/Inter-Variable.ttf'),
  ]) {
    final bytes = File(file).readAsBytesSync();
    await (FontLoader(
      family,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
}

void main() {
  setUpAll(_loadFonts);
  for (final (name, size, playing) in [
    ('party_tv', const Size(1920, 1080), true),
    ('party_laptop', const Size(1400, 800), true),
    ('party_phone', const Size(430, 932), true),
    ('party_waiting', const Size(1920, 1080), false),
  ]) {
    testWidgets('capture: $name', (tester) async {
      await capture(
        tester,
        const PartyScreen(),
        name: name,
        size: size,
        overrides: [
          playerProvider.overrideWith(
            () => FakePlayer(
              playing
                  ? PlayerState(
                      queue: _queue,
                      currentIndex: 0,
                      isPlaying: true,
                      position: const Duration(seconds: 52),
                      duration: const Duration(minutes: 3, seconds: 41),
                    )
                  : const PlayerState(),
            ),
          ),
          partyProvider.overrideWith(_FakeParty.new),
          lyricsProvider.overrideWith((ref, key) async => _lyrics),
        ],
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(PartyQr), findsOneWidget);
      if (playing) {
        expect(find.text('Night Drive'), findsWidgets);
        expect(find.text('Headlights on the empty road'), findsOneWidget);
        expect(find.textContaining('Anna'), findsWidgets);
      } else {
        expect(find.text('Scan to start the music'), findsOneWidget);
      }
    });
  }
}
