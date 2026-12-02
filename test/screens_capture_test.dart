import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/models/artist.dart';
import 'package:crocuta/screens/artist_screen.dart';
import 'package:crocuta/screens/media_detail_page.dart';
import 'package:crocuta/screens/now_playing_screen.dart';
import 'package:crocuta/services/player_state.dart';

import 'support/capture.dart';
import 'support/fake_player.dart';

// Invented names: they only serve to fill the layout.
const _track = Track(
  id: 'xyz',
  title: 'Corrente Ascensionale',
  author: 'Marea Bassa',
  duration: Duration(minutes: 3, seconds: 42),
  thumbnailUrl: '',
  albumName: 'Nebbia in Pianura',
  // With the id the album is a link: the capture shows the lit state, not
  // the off one of when it is not yet known which it is.
  albumId: 'MPREb_finto',
);

const _state = PlayerState(
  queue: [_track],
  currentIndex: 0,
  isPlaying: true,
  position: Duration(minutes: 1, seconds: 18),
  duration: Duration(minutes: 3, seconds: 42),
);

void main() {
  testWidgets('capture: playback screen', (tester) async {
    await capture(
      tester,
      const NowPlayingScreen(),
      name: 'now_playing',
      overrides: [
        playerProvider.overrideWith(() => FakePlayer(_state)),
        // No network in tests: fake background colour and suggestions.
        backdropColorProvider(
          '',
        ).overrideWith((ref) async => const Color(0xFF1E4D6B)),
        upNextProvider(
          'xyz|Marea Bassa',
        ).overrideWith((ref) async => <Track>[]),
      ],
    );
  });

  testWidgets('capture: album page', (tester) async {
    await capture(
      tester,
      const MediaDetailPage(
        detail: MediaDetail(
          title: 'Nebbia in Pianura',
          imageUrl: 'x',
          numbered: true,
          artist: 'Marea Bassa',
          meta: ['Album', '2024'],
          footnote: ['3 songs, 10 minutes'],
          tracks: [
            Track(
              id: 'a',
              title: 'Corrente Ascensionale',
              author: 'Marea Bassa',
              duration: Duration(minutes: 3, seconds: 42),
              thumbnailUrl: 'x',
              plays: '3,080 Mln riproduzioni',
            ),
            Track(
              id: 'b',
              title: 'Luce Radente',
              author: 'Marea Bassa',
              duration: Duration(minutes: 4, seconds: 5),
              thumbnailUrl: 'x',
              plays: '4,180 Mln riproduzioni',
            ),
            Track(
              id: 'c',
              title: 'Campo Lungo',
              author: 'Marea Bassa & Vento Forte',
              isExplicit: true,
              duration: Duration(minutes: 2, seconds: 58),
              thumbnailUrl: 'x',
              plays: '5,280 Mln riproduzioni',
            ),
          ],
        ),
      ),
      name: 'album',
      overrides: [
        playerProvider.overrideWith(
          () => FakePlayer(
            const PlayerState(
              queue: [
                Track(
                  id: 'b',
                  title: 'Luce Radente',
                  author: 'Marea Bassa',
                  thumbnailUrl: 'x',
                ),
              ],
              currentIndex: 0,
              isPlaying: true,
            ),
          ),
        ),
        // Imaginary cover in a dark teal: the page's accent must derive
        // from here, not stay purple.
        backdropColorProvider(
          'x',
        ).overrideWith((ref) async => const Color(0xFF0A3D3A)),
      ],
    );
  });

  testWidgets('capture: artist page', (tester) async {
    const artist = ArtistPage(
      browseId: 'AR1',
      name: 'Marea Bassa',
      thumbnailUrl: 'x',
      topSongs: [
        Track(
          id: 'a',
          title: 'Corrente Ascensionale',
          author: 'Marea Bassa',
          duration: Duration(minutes: 3, seconds: 42),
          thumbnailUrl: 'x',
          plays: '1,2 Mln riproduzioni',
        ),
        Track(
          id: 'b',
          title: 'Luce Radente',
          author: 'Marea Bassa',
          duration: Duration(minutes: 4, seconds: 5),
          thumbnailUrl: 'x',
          plays: '212K riproduzioni',
        ),
      ],
      albums: [
        AlbumCard(
          browseId: 'AL1',
          title: 'Nebbia in Pianura',
          subtitle: '2024',
          thumbnailUrl: 'x',
        ),
        AlbumCard(
          browseId: 'AL2',
          title: 'Campo Lungo',
          subtitle: '2022',
          thumbnailUrl: 'x',
        ),
      ],
      singles: [
        AlbumCard(
          browseId: 'S1',
          title: 'Riva',
          subtitle: '2025',
          thumbnailUrl: 'x',
        ),
      ],
    );

    await capture(
      tester,
      const ArtistScreen(browseId: 'AR1', name: 'Marea Bassa'),
      name: 'artista',
      overrides: [
        playerProvider.overrideWith(() => FakePlayer(const PlayerState())),
        artistPageProvider('AR1').overrideWith((ref) async => artist),
        backdropColorProvider(
          'x',
        ).overrideWith((ref) async => const Color(0xFF6B1E3F)),
      ],
    );
  });

  testWidgets('capture: artist page without photo', (tester) async {
    // Artists without an image really exist: the header must not reserve
    // 300px of emptiness.
    const artist = ArtistPage(
      browseId: 'AR2',
      name: 'Sonda Verticale',
      topSongs: [
        Track(
          id: 'a',
          title: 'Primo Passo',
          author: 'Sonda Verticale',
          duration: Duration(minutes: 3),
          thumbnailUrl: '',
          plays: '73K riproduzioni',
        ),
        Track(
          id: 'b',
          title: 'Secondo Tempo',
          author: 'Sonda Verticale',
          duration: Duration(minutes: 3, seconds: 20),
          thumbnailUrl: '',
          plays: '17K riproduzioni',
        ),
      ],
    );

    await capture(
      tester,
      const ArtistScreen(browseId: 'AR2', name: 'Sonda Verticale'),
      name: 'artista_senza_foto',
      overrides: [
        playerProvider.overrideWith(() => FakePlayer(const PlayerState())),
        artistPageProvider('AR2').overrideWith((ref) async => artist),
      ],
    );
  });

  testWidgets('capture: artist page on desktop window', (tester) async {
    // The other captures are iPhone-sized. On the Mac the window is much
    // wider and the layout, born for the phone, behaves differently.
    const artist = ArtistPage(
      browseId: 'AR3',
      name: 'Marea Bassa',
      thumbnailUrl: 'x',
      topSongs: [
        Track(
          id: 'a',
          title: 'Corrente Ascensionale',
          author: 'Marea Bassa',
          duration: Duration(minutes: 3, seconds: 42),
          thumbnailUrl: 'x',
          plays: '1,2 Mln riproduzioni',
        ),
      ],
      albums: [
        AlbumCard(
          browseId: 'AL1',
          title: 'Nebbia in Pianura',
          subtitle: '2025',
          thumbnailUrl: 'x',
        ),
      ],
      singles: [
        AlbumCard(
          browseId: 'S1',
          title: 'Riva',
          subtitle: '2025',
          thumbnailUrl: 'x',
        ),
      ],
    );

    await capture(
      tester,
      const ArtistScreen(browseId: 'AR3', name: 'Marea Bassa'),
      name: 'artista_desktop',
      size: const Size(1600, 1100),
      overrides: [
        playerProvider.overrideWith(() => FakePlayer(const PlayerState())),
        artistPageProvider('AR3').overrideWith((ref) async => artist),
        backdropColorProvider(
          'x',
        ).overrideWith((ref) async => const Color(0xFF6B1E3F)),
      ],
    );
  });

  testWidgets('capture: playback on a short window', (tester) async {
    // Wide and short window: the player must stay entirely on one screen,
    // with the cover shrinking instead of overflowing.
    await capture(
      tester,
      const NowPlayingScreen(),
      name: 'now_playing_basso',
      size: const Size(1100, 620),
      overrides: [
        playerProvider.overrideWith(() => FakePlayer(_state)),
        backdropColorProvider(
          '',
        ).overrideWith((ref) async => const Color(0xFF1E4D6B)),
        upNextProvider(
          'xyz|Marea Bassa',
        ).overrideWith((ref) async => <Track>[]),
      ],
    );
  });

  testWidgets('capture: playback with long title', (tester) async {
    // A title that wraps onto two lines plus feat in the title: it is the
    // combination that in real use overflowed the block by 6 pixels.
    const long = Track(
      id: 'xyz',
      title: 'CLUB TEST (con IvanBi, Diss Gacha, Marea Bassa e Vetro Sottile)',
      author: 'IvanBi, Diss Gacha, Marea Bassa',
      duration: Duration(minutes: 3, seconds: 42),
      thumbnailUrl: '',
      albumName: 'Nebbia in Pianura Padana Occidentale',
    );
    await capture(
      tester,
      const NowPlayingScreen(),
      name: 'now_playing_titolo_lungo',
      size: const Size(390, 780),
      overrides: [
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
          'xyz|IvanBi, Diss Gacha, Marea Bassa',
        ).overrideWith((ref) async => <Track>[]),
      ],
    );
  });
}
