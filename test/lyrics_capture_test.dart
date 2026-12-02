import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/lyrics.dart';
import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/screens/lyrics_screen.dart';
import 'package:crocuta/services/player_state.dart';

import 'support/capture.dart';
import 'support/fake_player.dart';

const _track = Track(
  id: 'xyz',
  title: 'Corrente Ascensionale',
  author: 'Marea Bassa',
  thumbnailUrl: '',
);

/// Made-up verses, one deliberately long: with the fixed line height from
/// before it was cut in half.
final _lyrics = Lyrics(
  title: _track.title,
  artist: _track.author,
  lines: [
    for (var i = 0; i < 14; i++)
      LyricsLine(
        time: Duration(seconds: i * 6),
        text: i == 5
            ? 'Un verso lungo che non sta su una riga sola e deve andare a '
                  'capo senza farsi tagliare via la seconda meta\''
            : 'Verso numero ${i + 1} del brano',
      ),
  ],
);

void main() {
  testWidgets('capture: lyrics with the current line in the middle', (
    tester,
  ) async {
    await capture(
      tester,
      const LyricsScreen(title: 'Corrente Ascensionale', artist: 'Marea Bassa'),
      name: 'lyrics',
      overrides: [
        playerProvider.overrideWith(
          () => FakePlayer(
            const PlayerState(
              queue: [_track],
              currentIndex: 0,
              isPlaying: true,
              // On the long verse, the one that used to be cut.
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
    );
  });
}
