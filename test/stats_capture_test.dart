import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/screens/stats_screen.dart';

import 'support/capture.dart';
import 'support/fake_player.dart';

// Made-up names. The covers point to a URL that does not resolve in tests:
// that is exactly what checks the initial-letter fallback holds up, instead
// of leaving a hole in the row.
const _tracks = [
  Track(
    id: 'a',
    title: 'Corrente Ascensionale',
    author: 'Marea Bassa',
    thumbnailUrl: 'https://example.invalid/a.jpg',
  ),
  Track(
    id: 'b',
    title: 'Luce Radente',
    author: 'Marea Bassa',
    thumbnailUrl: 'https://example.invalid/b.jpg',
  ),
  Track(
    id: 'c',
    title: 'Campo Lungo',
    author: 'Vetro Sottile',
    thumbnailUrl: 'https://example.invalid/c.jpg',
  ),
  // No cover: it must fall back to the initial.
  Track(id: 'd', title: 'Nebbia', author: 'Terzo Piano', thumbnailUrl: ''),
];

const _stats = {
  'a': TrackStats(playCount: 12, totalSeconds: 2700),
  'b': TrackStats(playCount: 5, totalSeconds: 1200),
  'c': TrackStats(playCount: 9, totalSeconds: 2100),
  'd': TrackStats(playCount: 3, totalSeconds: 600),
};

class _FakeStats extends StatsController {
  @override
  Map<String, TrackStats> build() => _stats;
}

class _FakeRecents extends RecentlyPlayedController {
  @override
  List<Track> build() => _tracks;
}

void main() {
  testWidgets('capture: statistics', (tester) async {
    await capture(
      tester,
      const StatsScreen(),
      name: 'stats',
      overrides: [
        // listBottomPadding watches the player, which without this would open
        // libmpv and fail with "MediaKit.ensureInitialized".
        playerProvider.overrideWith(FakePlayer.new),
        statsProvider.overrideWith(_FakeStats.new),
        recentlyPlayedProvider.overrideWith(_FakeRecents.new),
      ],
    );
  });
}
