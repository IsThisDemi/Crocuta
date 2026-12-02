import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/screens/favorites_screen.dart';
import 'package:crocuta/services/player_state.dart';
import 'package:crocuta/services/storage_service.dart';

import 'support/capture.dart';
import 'support/fake_player.dart';

/// Nine songs: enough for "Find in Liked Songs" to appear, which has to
/// coexist with sorting and filters.
const _favs = [
  Track(id: 'a', title: 'Corrente', author: 'Marea Bassa', thumbnailUrl: ''),
  Track(
    id: 'b',
    title: 'Luce Radente',
    author: 'Marea Bassa',
    thumbnailUrl: '',
    isExplicit: true,
  ),
  Track(id: 'c', title: 'Campo Lungo', author: 'Vetro', thumbnailUrl: ''),
  Track(id: 'd', title: 'Nebbia', author: 'Terzo Piano', thumbnailUrl: ''),
  Track(id: 'e', title: 'Argine', author: 'The Fiumi', thumbnailUrl: ''),
  Track(id: 'f', title: 'Brina', author: 'Vetro', thumbnailUrl: ''),
  Track(
    id: 'g',
    title: 'Eco',
    author: 'Terzo Piano',
    thumbnailUrl: '',
    isExplicit: true,
  ),
  Track(id: 'h', title: 'Faro', author: 'Marea Bassa', thumbnailUrl: ''),
  Track(id: 'i', title: 'Duna', author: 'Vetro', thumbnailUrl: ''),
];

class _FakeFavorites extends FavoritesController {
  @override
  List<Track> build() => _favs;
}

final _overrides = [
  playerProvider.overrideWith(() => FakePlayer(const PlayerState())),
  favoritesProvider.overrideWith(_FakeFavorites.new),
];

/// Tall enough to have all the songs on screen, below the cover.
const _tall = Size(900, 2200);

StorageService _storage(WidgetTester t) => ProviderScope.containerOf(
  t.element(find.byType(FavoritesScreen)),
).read(storageServiceProvider);

/// Hive keeps its boxes open between tests of the same file: without
/// putting the page back as it was, a filter turned on by one test is
/// found still on in the next.
void _resetAfter(WidgetTester t) {
  final storage = _storage(t);
  addTearDown(() {
    storage.setLibraryFilters('liked', {});
    storage.setSongSort('liked', 'added');
  });
}

Future<void> _openMenu(WidgetTester t) async {
  await t.tap(find.byIcon(Icons.filter_list_rounded));
  await t.pumpAndSettle();
}

Future<void> _pick(WidgetTester t, String label) async {
  _resetAfter(t);
  await _openMenu(t);
  await t.tap(find.text(label));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('capture: liked songs with the sort menu open', (tester) async {
    await capture(
      tester,
      const FavoritesScreen(),
      name: 'preferiti_ordina_menu',
      overrides: _overrides,
      interact: _openMenu,
    );

    // The active entry with the direction written next to it, then the others
    // and the filters.
    expect(find.text('Recently Added · Newest First'), findsOneWidget);
    for (final label in [
      'Title',
      'Artist',
      'Album',
      'Most Played',
      'Duration',
      'Downloaded Only',
      'Hide Explicit',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // No filter on: no "Clear Filters".
    expect(find.text('Clear Filters'), findsNothing);
  });

  testWidgets('capture: the menu on a Mac-sized window', (tester) async {
    await capture(
      tester,
      const FavoritesScreen(),
      name: 'preferiti_ordina_menu_mac',
      size: const Size(1280, 860),
      overrides: _overrides,
      interact: (t) async {
        // With a filter on: the button takes the accent.
        await _pick(t, 'Hide Explicit');
        await _openMenu(t);
      },
    );
    expect(find.text('Clear Filters'), findsOneWidget);
  });

  testWidgets(
    'picking an entry saves it, tapping it again flips the direction',
    (tester) async {
      await capture(
        tester,
        const FavoritesScreen(),
        name: 'preferiti_per_titolo',
        size: _tall,
        overrides: _overrides,
        interact: (t) async {
          await _pick(t, 'Title');
          expect(_storage(t).songSort('liked'), 'title');
          await _pick(t, 'Title · A to Z');
          expect(_storage(t).songSort('liked'), 'title:rev');
        },
      );

      // From Z to A: Nebbia before Argine.
      final nebbia = tester.getTopLeft(find.text('Nebbia'));
      final argine = tester.getTopLeft(find.text('Argine'));
      expect(nebbia.dy, lessThan(argine.dy));
    },
  );

  testWidgets(
    'a filter that empties the list says so and turns off with a tap',
    (tester) async {
      await capture(
        tester,
        const FavoritesScreen(),
        name: 'preferiti_filtro_vuoto',
        size: _tall,
        overrides: _overrides,
        // No downloaded songs: "Downloaded Only" empties the list.
        interact: (t) => _pick(t, 'Downloaded Only'),
      );

      expect(find.text('No matching songs'), findsOneWidget);
      expect(_storage(tester).libraryFilters('liked'), {'downloaded'});
      // The filter stays in the menu, checked, with "Clear Filters" at the
      // bottom: two, counting the empty state's button.
      await _openMenu(tester);
      expect(find.text('Clear Filters'), findsNWidgets(2));
      await tester.tapAt(const Offset(5, 2100));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Clear Filters'));
      await tester.pumpAndSettle();
      expect(find.text('No matching songs'), findsNothing);
      expect(find.text('Corrente'), findsOneWidget);
      expect(_storage(tester).libraryFilters('liked'), isEmpty);
    },
  );

  testWidgets('Hide Explicit adds to the search', (tester) async {
    await capture(
      tester,
      const FavoritesScreen(),
      name: 'preferiti_senza_espliciti',
      size: _tall,
      overrides: _overrides,
      interact: (t) async {
        await _pick(t, 'Hide Explicit');
        await t.enterText(find.byType(TextField), 'marea');
        await t.pumpAndSettle();
      },
    );

    // Of Marea Bassa, the two non-explicit ones remain.
    expect(find.text('Corrente'), findsOneWidget);
    expect(find.text('Faro'), findsOneWidget);
    expect(find.text('Luce Radente'), findsNothing);
  });
}
