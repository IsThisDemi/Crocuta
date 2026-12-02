import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../design/chrome.dart';
import '../models/artist.dart';
import '../models/track.dart';
import '../navigation.dart';
import '../providers.dart';
import '../widgets/empty_state.dart';
import '../widgets/sub_page.dart';
import '../widgets/track_tile.dart';
import '../widgets/spot_layouts.dart';

/// The full version of an artist page section.
///
/// The artist page shows a preview — five songs out of eighty-one, ten
/// singles out of twenty-eight — and the rest sits behind a second request.
/// Here nothing scrolls sideways anymore: a grid, or a list, read by
/// scrolling down like everything else in the app. On a wide window it's
/// also the only comfortable way, because a horizontal carousel is hard to
/// drag with the mouse.
class SectionScreen extends ConsumerWidget {
  final SectionLink link;

  const SectionScreen({super.key, required this.link});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(sectionProvider(link));

    return SubPage(
      title: link.title,
      child: data.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => const EmptyState(
          icon: Icons.cloud_off_rounded,
          title: 'Could not load this section',
        ),
        data: (content) => link.songs
            ? _Songs(tracks: content as List<Track>)
            : AlbumCardGrid(cards: content as List<AlbumCard>),
      ),
    );
  }
}

class _Songs extends ConsumerWidget {
  final List<Track> tracks;

  const _Songs({required this.tracks});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (tracks.isEmpty) {
      return const EmptyState(
        icon: Icons.music_off_rounded,
        title: 'Nothing here',
      );
    }
    final player = ref.watch(playerProvider);
    return ListView.builder(
      padding: EdgeInsets.only(bottom: listBottomPadding(context, ref)),
      itemCount: tracks.length,
      itemBuilder: (context, i) {
        final track = tracks[i];
        final isCurrent = player.current?.id == track.id;
        return TrackTile(
          track: track,
          isCurrent: isCurrent,
          isPlaying: isCurrent && player.isPlaying,
          // The whole section becomes the queue: it's a complete list, and
          // opening a single track would waste exactly what this page was
          // opened for.
          onTap: () => ref
              .read(playerProvider.notifier)
              .playTrack(track, queue: List.of(tracks)),
        );
      },
    );
  }
}

/// A grid of albums that adapts to the width. Used by the full sections
/// and the Home's new releases.
class AlbumCardGrid extends ConsumerWidget {
  final List<AlbumCard> cards;

  const AlbumCardGrid({super.key, required this.cards});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (cards.isEmpty) {
      return const EmptyState(
        icon: Icons.album_outlined,
        title: 'Nothing here',
      );
    }
    // The coat in a grid: staggered columns, blotches of slightly
    // different sizes, aligned captions.
    return SpotGrid(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.gutter,
        AppSpacing.sm,
        AppSpacing.gutter,
        listBottomPadding(context, ref),
      ),
      itemCount: cards.length,
      itemAt: (i) => CoatItem(
        imageUrl: cards[i].thumbnailUrl,
        title: cards[i].title,
        subtitle: cards[i].subtitle,
        onTap: () =>
            openAlbum(context, cards[i].browseId, title: cards[i].title),
      ),
    );
  }
}
