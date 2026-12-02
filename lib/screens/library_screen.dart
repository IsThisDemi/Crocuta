import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/content_width.dart';
import '../widgets/large_title.dart';
import '../widgets/liquid.dart';
import '../design/app_theme.dart';
import '../design/chrome.dart';
import '../models/track.dart';
import '../providers.dart';
import '../services/library_views.dart';
import '../services/sync_service.dart';
import '../widgets/spot_layouts.dart';
import '../design/spot.dart';
import '../widgets/section_header.dart';
import '../widgets/sub_page.dart';
import '../widgets/thumbnail.dart';
import 'albums_screen.dart';
import 'artists_screen.dart';
import 'downloads_screen.dart';
import 'favorites_screen.dart';
import 'playlists_screen.dart';
import 'stats_screen.dart';
import 'settings_screen.dart';
import '../widgets/toast.dart';

/// The "Library" tab: one entry point for everything the user owns.
///
/// Replaces four separate bottom tabs (Favorites, Playlists, Stats — plus the
/// recents that were stranded on Home). The shape follows Apple Music: a
/// short list of destination rows first, then the recently played below,
/// rather than a grid of equally-weighted cards.
class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favorites = ref.watch(favoritesProvider);
    final playlists = ref.watch(playlistsProvider);
    final downloads = ref.watch(downloadsProvider);
    final follows = ref.watch(followsProvider);
    final added = ref.watch(recentlyAddedProvider);
    final albums = ref.watch(libraryAlbumsProvider);

    // It is no longer wrapped here: each page carries its own title
    // in the glass bar, because only it knows what to write next to it —
    // the track count, the button to create a playlist.
    void push(Widget page) {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    }

    final lastSync = ref.watch(lastSyncProvider);

    // The frame sits outside the SafeArea: it must see the real safe area
    // to put the small title under the clock, and inside the SafeArea
    // that margin would already be used up.
    return CollapsingTitleFrame(
      title: 'Library',
      child: SafeArea(
        bottom: false,
        // Centered column: on a wide window the content stretched
        // edge to edge, with half the screen empty on the right.
        child: ContentWidth(
          maxWidth: ContentWidth.wide,
          child: ListView(
            padding: EdgeInsets.only(
              top: topWindowInset(context),
              bottom: listBottomPadding(context, ref),
            ),
            children: [
              // The title with the action beside it, not inside the list: the
              // synchronization is something you do, not a place you
              // go, and put first among the destinations it broke the rhythm
              // of the list right at the first row — two lines of text where
              // the others have one, with no count or arrow.
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.gutter,
                  AppSpacing.md,
                  AppSpacing.sm,
                  AppSpacing.md,
                ),
                child: Row(
                  children: [
                    Expanded(child: const LargeTitle('Library')),
                    ValueListenableBuilder(
                      valueListenable: SyncService.config,
                      builder: (context, config, _) => config.isComplete
                          ? _SyncButton(
                              lastSync: lastSync,
                              onTap: () => runSync(ref),
                            )
                          : const SizedBox.shrink(),
                    ),
                    // Statistics and settings next to the title, not among
                    // the rows: they are not things you saved, and in between
                    // Songs, Albums and Artists they read like a
                    // library category. In Apple Music they sit
                    // behind the icon at the top right.
                    // `native: false` because they are inside a scrolling
                    // list: one system glass per button, moved on every
                    // frame, costs on iPhone.
                    const SizedBox(width: AppSpacing.xs),
                    GlassCircleIconButton(
                      icon: Icons.bar_chart_rounded,
                      tooltip: 'Stats',
                      native: false,
                      onPressed: () => push(const StatsScreen()),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    GlassCircleIconButton(
                      icon: Icons.settings_rounded,
                      tooltip: 'Settings',
                      native: false,
                      onPressed: () => push(const SettingsScreen()),
                    ),
                  ],
                ),
              ),

              // The collections as big words, each with its count and a
              // cluster of its covers: you can tell from afar where
              // the favorites are and where the albums, without icons.
              _WordRow(
                label: 'Liked songs',
                count: favorites.length,
                covers: [for (final t in favorites.take(12)) t.thumbnailUrl],
                onTap: () => push(const FavoritesScreen()),
              ),
              _WordRow(
                label: 'Playlists',
                count: playlists.length,
                covers: [
                  for (final p in playlists.take(3))
                    if (p.tracks.isNotEmpty) p.tracks.first.thumbnailUrl,
                ],
                onTap: () => push(const PlaylistsScreen()),
              ),
              _WordRow(
                label: 'Artists',
                count: follows.length,
                covers: [for (final a in follows.take(3)) a.thumbnailUrl ?? ''],
                onTap: () => push(const ArtistsScreen()),
              ),
              _WordRow(
                label: 'Albums',
                count: albums.length,
                covers: [for (final a in albums.take(12)) a.thumbnailUrl],
                onTap: () => push(const AlbumsScreen()),
              ),
              _WordRow(
                label: 'Downloads',
                count: downloads.tracks.length,
                covers: [
                  for (final t in downloads.tracks.take(12)) t.thumbnailUrl,
                ],
                onTap: () => push(const DownloadsScreen()),
              ),

              // The latest additions as a spread, like "Listen again" in Home.
              if (added.isNotEmpty) ...[
                const SectionHeader(title: 'Recently added'),
                SpotCoat(
                  items: [
                    for (final t in _distinctCovers(added).take(9))
                      CoatItem(
                        imageUrl: t.thumbnailUrl,
                        title: t.title,
                        subtitle: t.author,
                        onTap: () => ref
                            .read(playerProvider.notifier)
                            .playTrack(t, queue: added.take(12).toList()),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Full list of recently played tracks, pushed from the library.
class RecentsScreen extends ConsumerWidget {
  final List<Track> tracks;

  const RecentsScreen({super.key, required this.tracks});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SubPage(
      title: 'Recently played',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.only(bottom: AppSpacing.huge),
              itemCount: tracks.length,
              itemBuilder: (_, i) => ListTile(
                leading: SizedBox(
                  width: 48,
                  height: 48,
                  child: SpotThumbnail(
                    url: tracks[i].thumbnailUrl,
                    wobble: 0.6,
                  ),
                ),
                title: Text(tracks[i].title, maxLines: 1),
                subtitle: Text(tracks[i].author, maxLines: 1),
                // The whole list queued, like the other sections.
                onTap: () => ref
                    .read(playerProvider.notifier)
                    .playTrack(tracks[i], queue: tracks),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The synchronization button, next to the title.
///
/// It lives here and not among the destinations because it is an action: the list below
/// says where you can go, this says what you can do. When it last succeeded
/// is told by the tooltip, instead of taking up a
/// second, always-visible row for a datum you look at once in a
/// while.
class _SyncButton extends StatefulWidget {
  final DateTime? lastSync;
  final Future<SyncOutcome> Function() onTap;

  const _SyncButton({required this.lastSync, required this.onTap});

  @override
  State<_SyncButton> createState() => _SyncButtonState();
}

class _SyncButtonState extends State<_SyncButton> {
  bool _busy = false;

  Future<void> _run() async {
    if (_busy) return;
    setState(() => _busy = true);
    final outcome = await widget.onTap();
    if (!mounted) return;
    setState(() => _busy = false);
    if (outcome == SyncOutcome.failed) {
      showToast('Sync Failed', icon: Icons.cloud_off_rounded);
    }
  }

  String get _tooltip {
    if (_busy) return 'Syncing…';
    final at = widget.lastSync;
    if (at == null) return 'Sync — never synced';
    final ago = DateTime.now().difference(at);
    if (ago.inMinutes < 1) return 'Synced just now';
    if (ago.inHours < 1) return 'Synced ${ago.inMinutes} min ago';
    if (ago.inDays < 1) return 'Synced ${ago.inHours} h ago';
    return 'Synced ${ago.inDays} d ago';
  }

  @override
  Widget build(BuildContext context) {
    // The state written out, not just in the tooltip: an icon alone said
    // neither what it was nor whether it worked, and the tooltip on
    // a phone is never seen.
    // A blob with the cloud, like statistics and settings beside it:
    // the state (when, whether it is syncing) is in the tooltip, and the
    // cloud alone says whether it went through.
    return Stack(
      alignment: Alignment.center,
      children: [
        GlassCircleIconButton(
          icon: Icons.cloud_done_rounded,
          tooltip: _tooltip,
          onPressed: _busy ? null : _run,
        ),
        if (_busy)
          IgnorePointer(
            child: SizedBox.square(
              dimension: 30,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: context.colors.accent,
              ),
            ),
          ),
      ],
    );
  }
}

/// A library collection: the big word, the small count beside it
/// and a cluster of its covers on the right.
class _WordRow extends StatefulWidget {
  final String label;
  final int count;
  final List<String> covers;
  final VoidCallback onTap;

  const _WordRow({
    required this.label,
    required this.count,
    required this.covers,
    required this.onTap,
  });

  @override
  State<_WordRow> createState() => _WordRowState();
}

class _WordRowState extends State<_WordRow> {
  bool _hover = false;

  /// The covers without duplicates (three tracks from the same album are one
  /// cover); if there are none, three blobs in the track
  /// color, so the column stays aligned.
  Widget _covers(BuildContext context, double size) {
    final seen = <String>{};
    final urls = [
      for (final c in widget.covers)
        if (c.isNotEmpty && seen.add(c)) c,
    ].take(3).toList();
    if (urls.isNotEmpty) return SpotCluster(urls: urls, size: size);
    final c = context.colors.accentMuted;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        children: [
          for (final (i, f) in [(0, 0.7), (1, 0.4), (2, 0.26)].indexed)
            Positioned(
              left: i == 0 ? 0 : null,
              right: i == 0 ? null : (i == 1 ? 0 : size * 0.02),
              top: i == 1 ? 0 : null,
              bottom: i == 1 ? null : (i == 2 ? size * 0.04 : 0),
              width: size * f.$2,
              height: size * f.$2,
              child: SpotMotionBuilder(
                builder: (context, t) => DecoratedBox(
                  decoration: ShapeDecoration(
                    color: c.withValues(alpha: 0.5 - i * 0.12),
                    shape: SpotBorder(
                      seed: '${widget.label}#$i',
                      time: t,
                      music: SpotMotion.musicOf(context),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final wide = MediaQuery.sizeOf(context).width >= 700;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.gutter,
            vertical: AppSpacing.xs,
          ),
          child: Row(
            children: [
              // The cluster before the word, like a row's icon:
              // on the right, detached from the whole page width,
              // it wasn't clear which word it belonged to.
              AnimatedScale(
                scale: _hover ? 1.06 : 1,
                duration: AppMotion.fast,
                child: _covers(context, wide ? 78 : 58),
              ),
              SizedBox(width: wide ? AppSpacing.lg : AppSpacing.md),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: widget.label,
                    children: [
                      if (widget.count > 0)
                        WidgetSpan(
                          alignment: PlaceholderAlignment.top,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 8, top: 4),
                            child: Text(
                              '${widget.count}',
                              style: context.texts.titleMedium?.copyWith(
                                color: colors.accentMuted,
                                fontFeatures: AppTypography.tabular,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.texts.displayMedium?.copyWith(
                    fontSize: wide ? 52 : 38,
                    height: 1.05,
                    color: _hover ? colors.accent : colors.textStrong,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One track per cover: three tracks from the same album added together
/// must not fill the spread with the same image.
List<Track> _distinctCovers(List<Track> tracks) {
  final seen = <String>{};
  return [
    for (final t in tracks)
      if (t.thumbnailUrl.isEmpty || seen.add(t.thumbnailUrl)) t,
  ];
}
