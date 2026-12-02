import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/content_width.dart';
import '../widgets/large_title.dart';
import '../design/app_theme.dart';
import '../design/chrome.dart';
import '../models/track.dart';
import '../navigation.dart';
import '../services/follows_controller.dart';
import '../providers.dart';
import '../widgets/empty_state.dart';
import '../widgets/media_card.dart';
import '../widgets/section_header.dart';
import '../widgets/thumbnail.dart';
import '../widgets/top_picks.dart';
import '../widgets/sub_page.dart';
import '../models/artist.dart';
import 'favorites_screen.dart';
import 'library_screen.dart';
import 'section_screen.dart';
import '../services/library_views.dart';
import '../widgets/smart_playlist_views.dart';
import '../widgets/spot_layouts.dart';
import '../widgets/voice_sheet.dart';

/// Home tab: pick up where you left off, then recents, favourites and the
/// searches you ran before.
class HomeContent extends ConsumerWidget {
  const HomeContent({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recent = ref.watch(recentlyPlayedProvider);
    final favorites = ref.watch(favoritesProvider);
    final picks = ref.watch(topPicksProvider);
    // The "resume" card only if there is nothing in the player already: almost
    // always the restored session has already put that track in the mini
    // player, and Home showed it twice, one above the other.
    final hasTrack = ref.watch(playerProvider.select((s) => s.current != null));

    void push(Widget page) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

    // Recent searches have moved to the Search tab, where you would
    // retype them: they were the only thing in Home that did not talk
    // about listening.
    final isEmpty = recent.isEmpty && favorites.isEmpty;

    void play(Track t) => ref.read(playerProvider.notifier).playTrack(t);

    // The frame sits outside the SafeArea: it must see the real safe area
    // to put the small title under the clock, and inside the SafeArea
    // that margin would already be used up.
    return CollapsingTitleFrame(
      title: 'Home',
      child: SafeArea(
        bottom: false,
        // Centered column: on a wide window the content stretched
        // from edge to edge, with half the screen empty on the right. The
        // column is made by the individual blocks, not the list: the
        // carousels thus run to the edge of the window.
        child: BleedListFrame(
          builder: (context, column) => ListView(
            // The shell no longer steers clear of the window's traffic lights:
            // every page's background passes up there, and it is up to
            // whoever draws the content to avoid them.
            padding: EdgeInsets.only(
              top: topWindowInset(context),
              bottom: listBottomPadding(context, ref),
            ),
            children: [
              // The big title and, opposite, the voice: "ask for a song" is
              // the quickest way to start from here.
              column(
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.gutter,
                    AppSpacing.md,
                    AppSpacing.gutter,
                    AppSpacing.xs,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const Expanded(child: LargeTitle('Home')),
                      if (voiceSupported)
                        _AskButton(onTap: () => showVoiceSheet(context)),
                    ],
                  ),
                ),
              ),

              if (recent.isNotEmpty && !hasTrack)
                column(_ResumeCard(track: recent.first)),

              // "Listen again" is the coat: the covers you have
              // played, of different sizes and interlocked. It is the
              // first thing because it is the most yours, and the section
              // that gives the page its character.
              if (recent.length > 1) ...[
                column(
                  SectionHeader(
                    title: 'Listen again',
                    onTitleTap: () => push(RecentsScreen(tracks: recent)),
                  ),
                ),
                Builder(
                  builder: (context) {
                    final items = groupRecentlyPlayed(recent).take(9);
                    return SpotCoat(
                      items: [
                        for (final item in items)
                          item.isAlbum
                              ? CoatItem(
                                  imageUrl: item.track.thumbnailUrl,
                                  title: item.track.albumName!,
                                  subtitle: item.track.author,
                                  onTap: () => openAlbum(
                                    context,
                                    item.track.albumId!,
                                    title: item.track.albumName!,
                                  ),
                                )
                              : CoatItem(
                                  imageUrl: item.track.thumbnailUrl,
                                  title: item.track.title,
                                  subtitle: item.track.author,
                                  onTap: () => play(item.track),
                                ),
                      ],
                    );
                  },
                ),
              ],

              // The new releases: a grid of rows with the date, because
              // here the when matters — it is the only thing on the page
              // that can have changed since yesterday. If there is nothing
              // new the section does not appear.
              // valueOrNull: while reloading it keeps the previous releases.
              switch (ref.watch(latestReleasesProvider).valueOrNull) {
                null => const SizedBox.shrink(),
                final releases =>
                  releases.isEmpty
                      ? const SizedBox.shrink()
                      : column(
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SectionHeader(
                                title: 'New from artists you follow',
                                onTitleTap: () => push(
                                  SubPage(
                                    title: 'New releases',
                                    child: AlbumCardGrid(
                                      cards: [
                                        for (final r in releases)
                                          AlbumCard(
                                            browseId: r.album.browseId,
                                            title: r.album.title,
                                            subtitle: r.year == null
                                                ? r.artistName
                                                : '${r.artistName} · ${r.year}',
                                            thumbnailUrl: r.album.thumbnailUrl,
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              ReleaseGrid(releases: releases),
                            ],
                          ),
                        ),
              },

              // The stations of the artists you listen to most.
              if (picks.isNotEmpty) ...[
                column(const SectionHeader(title: 'Stations for you')),
                TopPicksRail(picks: picks),
              ],

              // The playlists that make themselves from your listening, as
              // clusters of their covers.
              if (ref.watch(smartPlaylistsProvider).isNotEmpty) ...[
                column(const SectionHeader(title: 'Mixes for you')),
                const SmartPlaylistRail(),
              ],

              if (favorites.isNotEmpty) ...[
                column(
                  SectionHeader(
                    title: 'Liked songs',
                    onTitleTap: () => push(const FavoritesScreen()),
                  ),
                ),
                MediaCardRail(
                  itemCount: favorites.length.clamp(0, 15),
                  itemBuilder: (_, i) => MediaCard(
                    imageUrl: favorites[i].thumbnailUrl,
                    title: favorites[i].title,
                    subtitle: favorites[i].author,
                    onTap: () => play(favorites[i]),
                  ),
                ),
              ],

              if (isEmpty)
                column(
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.huge),
                    child: EmptyState(
                      icon: Icons.music_note_rounded,
                      title: 'You have not listened to anything yet',
                      message: 'Search for a song to get started.',
                      actionLabel: 'Go to Search',
                      onAction: () => ref
                          .read(navTabProvider.notifier)
                          .select(NavTabController.search),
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

/// The wide "pick this back up" card at the top of Home.
class _ResumeCard extends ConsumerWidget {
  final Track track;

  const _ResumeCard({required this.track});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.gutter,
        AppSpacing.sm,
        AppSpacing.gutter,
        0,
      ),
      child: Material(
        color: AppColors.ink700,
        borderRadius: AppRadius.br(AppRadius.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => ref.read(playerProvider.notifier).playTrack(track),
          child: Row(
            children: [
              // The cover no longer touches the card's edge: a
              // blob cut by the panel would lose its shape.
              // The height stays 76.
              SizedBox.square(
                dimension: 76,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.xs),
                  child: SpotThumbnail(url: track.thumbnailUrl, wobble: 0.6),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('CONTINUE LISTENING', style: context.texts.labelSmall),
                    const SizedBox(height: 2),
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.titleMedium,
                    ),
                    Text(
                      track.author,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.bodySmall,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(AppSpacing.sm),
                child: Icon(
                  Icons.play_circle_fill_rounded,
                  size: 40,
                  color: context.colors.accent,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "Yeat · Oct 9" for releases from the last two months, "Yeat · 2024" for
/// the others: for something new the day matters, for an old record the year.
@visibleForTesting
String releaseSubtitle(NewRelease r, {DateTime? now}) {
  final d = r.date;
  final today = now ?? DateTime.now();
  if (d != null && today.difference(d).inDays < 60) {
    final local = d.toLocal();
    return '${r.artistName} · ${_months[local.month - 1]} ${local.day}';
  }
  return r.year == null ? r.artistName : '${r.artistName} · ${r.year}';
}

/// An entry of "Recently played": a track, or an album of which you have
/// played more than one.
@immutable
class RecentItem {
  /// The entry's most recent track: gives the cover and artist.
  final Track track;
  final bool isAlbum;

  const RecentItem(this.track, {this.isAlbum = false});
}

/// Recent plays as Apple Music shows them: by record, not by track.
///
/// Listening to an album from the start the row filled with six identical
/// covers — six tracks of the same record — and what had been heard
/// before ended up off the screen. Here two or more tracks of the same album
/// become a single entry, in place of the most recent one, which opens the
/// album; a single track stays a track, which gets restarted. The same track
/// heard twice counts once.
@visibleForTesting
List<RecentItem> groupRecentlyPlayed(List<Track> recent) {
  final perAlbum = <String, int>{};
  for (final t in {for (final t in recent) t.id: t}.values) {
    final album = t.albumId;
    if (album != null && album.isNotEmpty && (t.albumName ?? '').isNotEmpty) {
      perAlbum[album] = (perAlbum[album] ?? 0) + 1;
    }
  }
  final seenTracks = <String>{};
  final seenAlbums = <String>{};
  final out = <RecentItem>[];
  for (final t in recent) {
    if (!seenTracks.add(t.id)) continue;
    final album = t.albumId;
    if (album != null && (perAlbum[album] ?? 0) > 1) {
      if (seenAlbums.add(album)) out.add(RecentItem(t, isAlbum: true));
      continue;
    }
    out.add(RecentItem(t));
  }
  return out;
}

/// "Ask for a song": the voice, next to the Home title.
class _AskButton extends StatelessWidget {
  final VoidCallback onTap;

  const _AskButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return TextButton.icon(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: colors.accentMuted,
        textStyle: context.texts.titleMedium,
      ),
      icon: const Icon(Icons.mic_none_rounded, size: 20),
      label: const Text('Ask for a song'),
    );
  }
}

/// The new releases in a grid: three columns on the Mac, one on the phone, at
/// most six entries. Each entry is a small blob with title, artist and
/// when it came out.
class ReleaseGrid extends StatelessWidget {
  final List<NewRelease> releases;

  const ReleaseGrid({super.key, required this.releases});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth >= 900
            ? 3
            : box.maxWidth >= 560
            ? 2
            : 1;
        final shown = releases.take(cols == 1 ? 4 : cols * 2).toList();
        final w =
            (box.maxWidth -
                AppSpacing.gutter * 2 -
                AppSpacing.lg * (cols - 1)) /
            cols;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
          child: Wrap(
            spacing: AppSpacing.lg,
            runSpacing: AppSpacing.md,
            children: [
              for (final r in shown)
                SizedBox(
                  width: w,
                  child: _ReleaseRow(release: r),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _ReleaseRow extends StatelessWidget {
  final NewRelease release;

  const _ReleaseRow({required this.release});

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  @override
  Widget build(BuildContext context) {
    final r = release;
    final d = r.date?.toLocal();
    final when = d != null
        ? '${_months[d.month - 1]} ${d.day}'
        : (r.year?.toString() ?? '');
    final colors = context.colors;
    return InkWell(
      borderRadius: AppRadius.br(AppRadius.md),
      onTap: () => openAlbum(context, r.album.browseId, title: r.album.title),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 68,
              child: SpotThumbnail(url: r.album.thumbnailUrl, wobble: 0.8),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.album.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.texts.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    r.artistName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.texts.bodyMedium?.copyWith(
                      color: colors.accentMuted,
                    ),
                  ),
                  if (when.isNotEmpty)
                    Text.rich(
                      TextSpan(
                        text: when,
                        children: [
                          if (r.isNew)
                            TextSpan(
                              text: '   New',
                              style: TextStyle(
                                color: colors.accent,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                        ],
                      ),
                      style: context.texts.bodySmall?.copyWith(
                        color: colors.textFaint,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
