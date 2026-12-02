import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/widgets/liquid.dart';
import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/screens/favorites_screen.dart';
import 'package:crocuta/services/player_state.dart';

import 'support/capture.dart';
import 'support/fake_player.dart';

const _tracks = [
  Track(
    id: 'a',
    title: 'Corrente Ascensionale',
    author: 'Marea Bassa',
    duration: Duration(minutes: 3, seconds: 42),
    thumbnailUrl: '',
  ),
  Track(
    id: 'b',
    title: 'Luce Radente',
    author: 'Marea Bassa',
    duration: Duration(minutes: 4, seconds: 5),
    thumbnailUrl: '',
  ),
  Track(
    id: 'c',
    title: 'Campo Lungo',
    author: 'Vetro Sottile',
    duration: Duration(minutes: 2, seconds: 58),
    thumbnailUrl: '',
  ),
];

class _FakeFavorites extends FavoritesController {
  @override
  List<Track> build() => _tracks;
}

void main() {
  testWidgets('the content sits below the bar even with the notch', (
    tester,
  ) async {
    // The case you don't see on the Mac: there the safe area at the top is zero and
    // the count works out all the same.
    const notch = 59.0;
    await capture(
      tester,
      const FavoritesScreen(),
      name: 'preferiti_notch',
      safeAreaTop: notch,
      overrides: [
        playerProvider.overrideWith(() => FakePlayer(const PlayerState())),
        favoritesProvider.overrideWith(_FakeFavorites.new),
      ],
    );

    // The cover must start below the back button, not behind it:
    // the page is now a collection's, without a bar at the top.
    final cover = tester.getRect(find.byType(LikedSongsCover));
    final back = tester.getRect(find.byType(GlassCircleIconButton).first);
    expect(back.top, greaterThanOrEqualTo(notch));
    expect(
      cover.top,
      greaterThan(back.bottom),
      reason: 'the cover ends up behind the back button',
    );
  });
}
