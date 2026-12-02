import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../screens/media_detail_page.dart';
import '../services/library_views.dart';
import '../services/smart_playlists.dart';
import 'detail_scaffold.dart';
import 'empty_state.dart';
import 'sub_page.dart';
import 'thumbnail.dart';
import '../design/app_theme.dart';
import 'spot_layouts.dart';
import 'content_width.dart';

/// The cover of a smart playlist: the first four tracks as a
/// mosaic, under a veil of its color, and the icon. The name sits below,
/// as for every card: written on top too it read twice.
///
/// The color says what kind of playlist it is — and stays the same from one day
/// to the next —, the mosaic what's inside today.
class SmartCover extends StatelessWidget {
  final SmartPlaylist playlist;

  const SmartCover({super.key, required this.playlist});

  @override
  Widget build(BuildContext context) {
    final kind = playlist.kind;
    final art = [for (final t in playlist.tracks.take(4)) t.thumbnailUrl];
    return LayoutBuilder(
      builder: (context, box) {
        final side = box.maxWidth;
        return Stack(
          fit: StackFit.expand,
          children: [
            GridView.count(
              crossAxisCount: 2,
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.zero,
              children: [
                for (var i = 0; i < 4; i++)
                  i < art.length
                      ? Thumbnail(url: art[i])
                      : const ColoredBox(color: Colors.black),
              ],
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    for (final c in playlist.colors) c.withValues(alpha: 0.82),
                  ],
                ),
              ),
            ),
            // In the center: the cover is a blob, and in the top
            // left corner its edge cut the icon in half.
            Center(
              child: Icon(kind.icon, color: Colors.white, size: side * 0.26),
            ),
          ],
        );
      },
    );
  }
}

/// The smart playlists in a row, like Apple's "Made for You".
/// It draws nothing if there are none.
class SmartPlaylistRail extends ConsumerWidget {
  const SmartPlaylistRail({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lists = ref.watch(smartPlaylistsProvider);
    if (lists.isEmpty) return const SizedBox.shrink();
    // Each mix is a cluster of its covers, with the type's icon
    // (discovery, repeat, favorites) on the big blob.
    return SizedBox(
      height: 236,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(
          horizontal: AppSpacing.gutter + RailBleed.of(context),
        ),
        itemCount: lists.length,
        separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.lg),
        itemBuilder: (context, i) {
          final list = lists[i];
          return MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => SmartPlaylistScreen(id: list.id),
                ),
              ),
              child: SizedBox(
                width: 176,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SpotCluster(
                      size: 176,
                      urls: [
                        for (final t in list.tracks.take(3)) t.thumbnailUrl,
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    CoatCaption(
                      title: list.title,
                      subtitle: '${list.tracks.length} songs',
                      align: TextAlign.start,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// An open smart playlist: like a playlist, but read-only
/// — it remakes itself, and a track removed by hand would return at the next
/// listen.
class SmartPlaylistScreen extends ConsumerWidget {
  final String id;

  const SmartPlaylistScreen({super.key, required this.id});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref
        .watch(smartPlaylistsProvider)
        .where((p) => p.id == id)
        .firstOrNull;
    if (list == null) {
      return const SubPage(
        child: EmptyState(
          icon: Icons.auto_awesome_rounded,
          title: 'Nothing here yet',
          message: 'Keep listening: this playlist fills up on its own.',
        ),
      );
    }
    return DetailScaffold(
      body: MediaDetailPage(
        detail: MediaDetail(
          title: list.title,
          // The page's color from the first track, like playlists.
          imageUrl: list.tracks.first.thumbnailUrl,
          cover: SmartCover(playlist: list),
          tracks: list.tracks,
          meta: const ['Smart Playlist'],
          footnote: [list.subtitle, '${list.tracks.length} songs'],
        ),
      ),
    );
  }
}
