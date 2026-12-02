import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/accent.dart';
import '../design/app_theme.dart';
import '../design/spot.dart';
import '../models/artist_names.dart';
import '../models/track.dart';
import '../providers.dart';
import 'content_width.dart';
import 'thumbnail.dart';

/// An artist you listen to often, with what is needed for their station.
class TopPick {
  final String artist;
  final String? artistId;

  /// Their track you have played the most: it lends the cover, and serves
  /// as the seed when the artist page cannot be opened.
  final Track seed;
  final int plays;

  const TopPick({
    required this.artist,
    required this.seed,
    required this.plays,
    this.artistId,
  });
}

/// The most listened-to artists, from the stats. No network requests.
///
/// The main artist is counted, not the whole row: "Yeat & Nettspend"
/// and "Yeat" are the same Yeat, and counting them separately would split
/// him into two weaker cards.
List<TopPick> topPicks({
  required Map<String, TrackStats> stats,
  required Iterable<Track> known,
  int limit = 6,
  int minPlays = 2,
}) {
  final byId = <String, Track>{};
  for (final t in known) {
    byId.putIfAbsent(t.id, () => t);
  }
  final plays = <String, int>{};
  final seed = <String, Track>{};
  final seedPlays = <String, int>{};
  final ids = <String, String>{};
  for (final e in stats.entries) {
    final t = byId[e.key];
    if (t == null) continue;
    final names = ArtistNames.splitArtists(t.author);
    if (names.isEmpty) continue;
    final a = names.first;
    plays[a] = (plays[a] ?? 0) + e.value.playCount;
    if (e.value.playCount > (seedPlays[a] ?? -1)) {
      seedPlays[a] = e.value.playCount;
      seed[a] = t;
    }
    if (t.artistId != null) ids.putIfAbsent(a, () => t.artistId!);
  }
  final sorted = plays.entries.where((e) => e.value >= minPlays).toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return [
    for (final e in sorted.take(limit))
      TopPick(
        artist: e.key,
        artistId: ids[e.key],
        seed: seed[e.key]!,
        plays: e.value,
      ),
  ];
}

final topPicksProvider = Provider<List<TopPick>>((ref) {
  return topPicks(
    stats: ref.watch(statsProvider),
    known: [
      ...ref.watch(recentlyPlayedProvider),
      ...ref.watch(favoritesProvider),
    ],
  );
});

/// The stations of the artists you listen to most, in a row.
class TopPicksRail extends ConsumerWidget {
  final List<TopPick> picks;

  const TopPicksRail({super.key, required this.picks});

  static const double _width = 196;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SizedBox(
      height: _width + 70,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(
          horizontal: AppSpacing.gutter + RailBleed.of(context),
        ),
        itemCount: picks.length,
        separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.lg),
        itemBuilder: (_, i) => _PickCard(pick: picks[i], width: _width),
      ),
    );
  }
}

/// A station: the blob of the track that is its seed, the artist's name
/// big underneath, and a blob in the cover's colour with the
/// play button, resting on the edge.
///
/// No coloured panel behind: it was Apple Music's card, and in
/// Macchia a blob inside a rectangle loses its shape. The station's
/// colour is carried by the play blob.
class _PickCard extends ConsumerStatefulWidget {
  final TopPick pick;
  final double width;

  const _PickCard({required this.pick, required this.width});

  @override
  ConsumerState<_PickCard> createState() => _PickCardState();
}

class _PickCardState extends ConsumerState<_PickCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final pick = widget.pick;
    final width = widget.width;
    final art = pick.seed.thumbnailUrl;
    final tint = toneMapAccent(ref.watch(vividColorProvider(art)).valueOrNull);
    void play() => ref
        .read(playerProvider.notifier)
        .playStation(seed: pick.seed, artistId: pick.artistId);

    return Semantics(
      button: true,
      label: '${pick.artist} Station',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: play,
          child: SizedBox(
            width: width,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox.square(
                  dimension: width,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        right: width * 0.08,
                        bottom: width * 0.08,
                        child: AnimatedScale(
                          scale: _hover ? 1.03 : 1,
                          duration: AppMotion.fast,
                          child: SpotThumbnail(url: art),
                        ),
                      ),
                      Positioned(
                        right: 0,
                        bottom: 0,
                        width: width * 0.3,
                        height: width * 0.3,
                        child: SpotMotionBuilder(
                          builder: (context, t) => DecoratedBox(
                            decoration: ShapeDecoration(
                              color: tint,
                              shape: SpotBorder(
                                seed: '${pick.artist}#play',
                                time: t,
                                music: SpotMotion.musicOf(context),
                              ),
                            ),
                            child: Icon(
                              Icons.play_arrow_rounded,
                              color: AppColors.ink900,
                              size: width * 0.15,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                // The whole name, tightened if needed ("passengerprincess" is
                // a single word: cut off it became another name).
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    pick.artist,
                    maxLines: 1,
                    style: context.texts.headlineSmall,
                  ),
                ),
                Text(
                  'Station, based on your listening',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.texts.bodySmall?.copyWith(color: tint),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
