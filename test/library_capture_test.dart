import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/screens/library_screen.dart';
import 'package:crocuta/services/player_state.dart';

import 'support/capture.dart';
import 'support/fake_player.dart';

const _recents = [
  Track(
    id: 'a',
    title: 'Corrente Ascensionale',
    author: 'Marea Bassa',
    thumbnailUrl: '',
  ),
  Track(
    id: 'b',
    title: 'Luce Radente',
    author: 'Marea Bassa',
    thumbnailUrl: '',
  ),
  Track(
    id: 'c',
    title: 'Campo Lungo',
    author: 'Vetro Sottile',
    thumbnailUrl: '',
  ),
  Track(id: 'd', title: 'Nebbia', author: 'Terzo Piano', thumbnailUrl: ''),
];

const _favs = [
  Track(
    id: 'a',
    title: 'Corrente Ascensionale',
    author: 'Marea Bassa',
    thumbnailUrl: '',
  ),
];

class _FakeRecents extends RecentlyPlayedController {
  @override
  List<Track> build() => _recents;
}

class _FakeFavorites extends FavoritesController {
  @override
  List<Track> build() => _favs;
}

void main() {
  testWidgets('capture: library', (tester) async {
    await capture(
      tester,
      const LibraryScreen(),
      name: 'libreria',
      overrides: [
        playerProvider.overrideWith(() => FakePlayer(const PlayerState())),
        recentlyPlayedProvider.overrideWith(_FakeRecents.new),
        favoritesProvider.overrideWith(_FakeFavorites.new),
      ],
    );
  });

  testWidgets('capture: library on a wide window', (tester) async {
    await capture(
      tester,
      const LibraryScreen(),
      name: 'libreria_larga',
      size: const Size(1800, 900),
      overrides: [
        playerProvider.overrideWith(() => FakePlayer(const PlayerState())),
        recentlyPlayedProvider.overrideWith(_FakeRecents.new),
        favoritesProvider.overrideWith(_FakeFavorites.new),
      ],
    );

    // The content must stay in a column, not run from edge to edge.
    // The entry is a big word with the count beside it, in a single
    // Text.rich: we look for the text inside.
    final row = tester.getRect(
      find.textContaining('Liked songs', findRichText: true),
    );
    expect(row.left, greaterThan(200), reason: 'the column is not centered');
  });
}
