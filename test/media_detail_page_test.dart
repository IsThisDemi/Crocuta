import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/design/app_theme.dart';
import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/screens/media_detail_page.dart';
import 'package:crocuta/services/player_state.dart';
import 'package:crocuta/widgets/empty_state.dart';
import 'package:crocuta/widgets/spot_controls.dart';
import 'package:crocuta/widgets/track_tile.dart';

import 'support/fake_player.dart';

const _tracks = [
  Track(id: 'a', title: 'Primo brano', author: 'Tizio', thumbnailUrl: ''),
  Track(id: 'b', title: 'Secondo brano', author: 'Caio', thumbnailUrl: ''),
];

void main() {
  Future<void> pump(
    WidgetTester tester,
    MediaDetail detail, {
    PlayerState state = const PlayerState(),
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [playerProvider.overrideWith(() => FakePlayer(state))],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(body: MediaDetailPage(detail: detail)),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('shows header, actions and one row per track', (tester) async {
    await pump(
      tester,
      const MediaDetail(
        title: 'Disco di prova',
        imageUrl: '',
        tracks: _tracks,
        meta: ['Album', '2024'],
        footnote: ['2 songs, 5 minutes'],
      ),
    );

    // A single column even on the wide window: the head is a band at the
    // top of the list. Two titles: the large one and the small one, still
    // transparent, which appears at the top when scrolling.
    expect(find.text('Disco di prova'), findsNWidgets(2));
    expect(find.text('Album · 2024'), findsOneWidget);
    // Play is the blob without text; shuffle is a word.
    expect(find.text('Play'), findsNothing);
    expect(find.byType(SpotPlayButton), findsOneWidget);
    expect(find.text('Shuffle'), findsOneWidget);
    expect(find.byType(TrackTile), findsNWidgets(2));
    // The band: cover and title side by side, the tracklist below, as wide
    // as the page and not squeezed into a column next to the head.
    final title = tester.getRect(find.text('Disco di prova').first);
    final play = tester.getRect(find.byType(SpotPlayButton));
    final firstRow = tester.getRect(find.byType(TrackTile).first);
    expect(firstRow.top, greaterThanOrEqualTo(play.bottom));
    expect(firstRow.left, lessThan(title.left));
    // The summary at the bottom, after the last track.
    await tester.scrollUntilVisible(
      find.text('2 songs, 5 minutes'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('2 songs, 5 minutes'), findsOneWidget);
  });

  testWidgets('on a phone the head sits above the tracklist', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(
      tester,
      const MediaDetail(title: 'Disco di prova', imageUrl: '', tracks: _tracks),
    );

    // Twice: the large title and the small one, still transparent, which
    // appears at the top when scrolling.
    expect(find.text('Disco di prova'), findsNWidgets(2));
    expect(find.byType(SpotPlayButton), findsOneWidget);
    // All in a column: the first track under play.
    final play = tester.getRect(find.byType(SpotPlayButton));
    final firstRow = tester.getRect(find.byType(TrackTile).first);
    expect(firstRow.top, greaterThanOrEqualTo(play.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('an album numbers the tracks instead of repeating the cover', (
    tester,
  ) async {
    await pump(
      tester,
      const MediaDetail(
        title: 'Disco',
        imageUrl: '',
        tracks: _tracks,
        numbered: true,
      ),
    );

    // Every album row repeated the same cover: the number instead tells
    // where you are in the record.
    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(
      tester.widgetList<TrackTile>(find.byType(TrackTile)).map((t) => t.number),
      [1, 2],
    );
  });

  testWidgets('a playlist keeps the covers', (tester) async {
    await pump(
      tester,
      const MediaDetail(title: 'Mista', imageUrl: '', tracks: _tracks),
    );

    // In a playlist the covers differ from each other and say something.
    expect(
      tester.widgetList<TrackTile>(find.byType(TrackTile)).map((t) => t.number),
      [null, null],
    );
  });

  testWidgets('the playing track gets the bars in place of the number', (
    tester,
  ) async {
    await pump(
      tester,
      const MediaDetail(
        title: 'Disco',
        imageUrl: '',
        tracks: _tracks,
        numbered: true,
      ),
      state: PlayerState(queue: _tracks, currentIndex: 0, isPlaying: true),
    );

    expect(find.text('1'), findsNothing);
    expect(find.text('2'), findsOneWidget);
  });

  testWidgets('empty or null metadata pieces disappear', (tester) async {
    // Albums without a year pass null, and playlists have no artist.
    await pump(
      tester,
      const MediaDetail(
        title: 'Senza metadati',
        imageUrl: '',
        tracks: _tracks,
        meta: [null, '', '2 songs'],
      ),
    );

    // The metadata line must be exactly "2 songs": null and empty pieces
    // vanish without leaving orphan separators (" • • 2 songs"). Only that
    // Text is checked: searching "•" in the whole page finds it anyway,
    // because TrackTile uses it to separate artist and duration.
    final meta = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data)
        .whereType<String>()
        .where((d) => d.contains('songs'));

    expect(meta, isNotEmpty);
    expect(meta.single, '2 songs');
  });

  testWidgets('an empty collection shows the empty state and no action', (
    tester,
  ) async {
    await pump(
      tester,
      const MediaDetail(title: 'Vuoto', imageUrl: '', tracks: []),
    );

    expect(find.byType(EmptyState), findsOneWidget);
    expect(find.byType(SpotPlayButton), findsNothing);
    expect(find.text('Shuffle'), findsNothing);
    expect(find.byType(TrackTile), findsNothing);
  });

  testWidgets('the playing track is highlighted', (tester) async {
    await pump(
      tester,
      const MediaDetail(title: 'Disco', imageUrl: '', tracks: _tracks),
      state: const PlayerState(
        queue: _tracks,
        currentIndex: 1,
        isPlaying: true,
      ),
    );

    final rows = tester.widgetList<TrackTile>(find.byType(TrackTile)).toList();
    expect(rows[0].isCurrent, isFalse);
    expect(rows[1].isCurrent, isTrue);
    expect(rows[1].isPlaying, isTrue);
  });

  testWidgets("in an album the artist repeats only if it changes", (
    tester,
  ) async {
    await pump(
      tester,
      const MediaDetail(
        title: 'Disco',
        imageUrl: '',
        numbered: true,
        artist: 'Tizio',
        tracks: [
          Track(
            id: 'a',
            title: 'Da solo',
            author: 'Tizio',
            thumbnailUrl: '',
            plays: '992K plays',
            duration: Duration(minutes: 2, seconds: 29),
          ),
          Track(
            id: 'b',
            title: 'Con ospite',
            author: 'Tizio & Caio',
            thumbnailUrl: '',
          ),
        ],
      ),
    );

    // "Tizio" appears only once: under the record's title, not in the row
    // of the track that is just theirs.
    expect(find.text('Tizio'), findsOneWidget);
    expect(find.text('Tizio & Caio'), findsOneWidget);
    // Plays and duration, on the right.
    expect(find.text('992K'), findsOneWidget);
    expect(find.text('2:29'), findsOneWidget);
  });
}
