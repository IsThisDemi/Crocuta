import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/design/app_theme.dart';
import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/services/player_controller.dart';
import 'package:crocuta/services/player_state.dart';
import 'package:crocuta/widgets/track_tile.dart';

/// Records the two actions instead of opening libmpv.
class RecordingPlayer extends PlayerController {
  final calls = <String>[];

  @override
  PlayerState build() => const PlayerState();

  @override
  void playNext(Track track) => calls.add('next:${track.id}');

  @override
  void addToQueue(Track track) => calls.add('queue:${track.id}');
}

const song = Track(id: 's1', title: 'Hatër', author: 'Yeat', thumbnailUrl: '');

void main() {
  late RecordingPlayer player;

  Future<void> pump(WidgetTester tester, {bool swipe = true}) async {
    player = RecordingPlayer();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [playerProvider.overrideWith(() => player)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: ListView(
              children: [
                TrackTile(
                  track: song,
                  enableContextMenu: false,
                  enableSwipeActions: swipe,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('to the right: play next, and the row stays', (tester) async {
    await pump(tester);
    await tester.drag(find.text('Hatër'), const Offset(300, 0));
    await tester.pumpAndSettle();

    expect(player.calls, ['next:s1']);
    // It wasn't removed: it goes back to its place.
    expect(find.text('Hatër'), findsOneWidget);
  });

  testWidgets('to the left: add to the queue', (tester) async {
    await pump(tester);
    await tester.drag(find.text('Hatër'), const Offset(-300, 0));
    await tester.pumpAndSettle();

    expect(player.calls, ['queue:s1']);
    expect(find.text('Hatër'), findsOneWidget);
  });

  testWidgets('a short swipe does nothing', (tester) async {
    await pump(tester);
    await tester.drag(find.text('Hatër'), const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(player.calls, isEmpty);
  });

  testWidgets('when off, swiping does nothing', (tester) async {
    await pump(tester, swipe: false);
    await tester.drag(find.text('Hatër'), const Offset(300, 0));
    await tester.pumpAndSettle();
    expect(player.calls, isEmpty);
  });
}
