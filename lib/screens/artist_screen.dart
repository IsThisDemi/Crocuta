import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../widgets/detail_scaffold.dart';
import '../widgets/content_width.dart';
import '../models/artist.dart';
import '../models/track.dart';
import '../design/accent.dart';
import '../design/app_theme.dart';
import '../design/chrome.dart';
import '../navigation.dart';
import '../providers.dart';
import '../widgets/app_background.dart';
import '../widgets/liquid.dart';
import '../widgets/section_header.dart';
import '../widgets/thumbnail.dart';
import '../widgets/track_tile.dart';
import 'album_screen.dart';
import 'playlist_screen.dart';
import '../widgets/spot_controls.dart';

class ArtistScreen extends ConsumerWidget {
  final String browseId;
  final String name;

  const ArtistScreen({super.key, required this.browseId, this.name = ''});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(artistPageProvider(browseId));
    // Note: read outside the .when, so background and accent are already the
    // right ones while the rest of the page is still loading.
    final artwork = page.valueOrNull?.thumbnailUrl ?? '';

    return AccentScope(
      artworkUrl: artwork,
      child: GlassScaffold(
        // Sober background, not the blurred photo across the whole page: here
        // the header is already a large image, and repeating it behind the
        // content took away its contrast.
        background: AppBackground(artworkUrl: artwork.isEmpty ? null : artwork),
        statusBarStyle: GlassStatusBarStyle.light,
        // No bar at the top. A bar, even a glass one, is an opaque
        // strip laid over the highest part of the photo: exactly where the
        // photo should bleed off the screen. In its place only the back
        // button floats, and the "Artist" title is gone — the face
        // half a screen wide already said it.
        topEdgeFade: false,
        bodyOverlays: [
          Positioned(
            left: AppSpacing.gutter,
            top:
                MediaQuery.paddingOf(context).top +
                AppSpacing.xs +
                topWindowInset(context),
            child: GlassCircleIconButton(
              icon: Icons.arrow_back_ios_new_rounded,
              tooltip: 'Back',
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ),
        ],
        body: Material(
          type: MaterialType.transparency,
          child: StatusBarScrim(
            child: Column(
              children: [
                Expanded(
                  child: page.when(
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (e, _) => Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'Could not load the artist: $e',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ),
                    ),
                    data: (artist) => _ArtistBody(
                      artist: artist,
                      fallbackName: name,
                      onAlbumTap: (browseId, title) =>
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  AlbumScreen(browseId: browseId, title: title),
                            ),
                          ),
                      onPlaylistTap: (browseId, title) =>
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => PlaylistScreen(
                                browseId: browseId,
                                title: title,
                              ),
                            ),
                          ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ArtistBody extends ConsumerWidget {
  final ArtistPage artist;
  final String fallbackName;
  final void Function(String browseId, String title) onAlbumTap;
  final void Function(String browseId, String title) onPlaylistTap;

  const _ArtistBody({
    required this.artist,
    required this.fallbackName,
    required this.onAlbumTap,
    required this.onPlaylistTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 'Artist' is the fallback the service uses when the page doesn't
    // declare a name: in that case the one we arrived with
    // counts for more.
    final name = artist.name == 'Artist' ? fallbackName : artist.name;

    // The list is as wide as the whole window: the photo reaches the edges and the
    // carousels scroll all the way to them. The text instead sits in the centered
    // column, as before: on a wide window the lines ran from
    // edge to edge with half the screen empty.
    return BleedListFrame(
      builder: (context, column) => ListView(
        padding: EdgeInsets.only(bottom: listBottomPadding(context, ref)),
        children: [
          column(
            _Header(
              name: name,
              thumb: artist.thumbnailUrl,
              tracks: artist.topSongs,
              page: artist,
            ),
          ),
          column(
            _TopSongs(
              tracks: artist.topSongs,
              name: name,
              more: artist.topSongsMore,
            ),
          ),
          if (artist.albums.isNotEmpty)
            _Carousel(
              title: 'Albums',
              cards: artist.albums,
              more: artist.albumsMore,
              onTap: (c) => onAlbumTap(c.browseId, c.title),
            ),
          if (artist.singles.isNotEmpty)
            _Carousel(
              title: 'Singles and EPs',
              cards: artist.singles,
              more: artist.singlesMore,
              onTap: (c) => onAlbumTap(c.browseId, c.title),
            ),
          if (artist.playlists.isNotEmpty)
            _Carousel(
              title: 'Playlists',
              cards: artist.playlists,
              onTap: (c) => onPlaylistTap(c.browseId, c.title),
            ),
          // At the bottom, where you arrive after seeing what this one did:
          // it's the point where it makes sense to ask who else is similar.
          if (artist.similar.isNotEmpty)
            _Carousel(
              title: 'Similar artists',
              cards: artist.similar,
              circle: true,
              onTap: (c) => openArtist(context, c.browseId, c.title),
            ),
        ],
      ),
    );
  }
}

/// The artist header, in Macchia.
///
/// The photo is no longer a full-window rectangle that fades (Apple
/// Music): it's a big blob, like the covers, with the blobs of its colors
/// around it. The name sits beside it, large, tight and heavy — it's
/// the page title — and below the controls: play is the blob in the
/// artist's color, as on every other page.
///
/// On the phone the blob sits on top and the name below, both left-aligned.
class _Header extends ConsumerWidget {
  final String name;
  final String? thumb;

  /// Needed by the "Follow" button: following marks today's releases
  /// as already seen, and for that the whole page is needed, not just the name.
  final ArtistPage page;
  final List<Track> tracks;

  const _Header({
    required this.name,
    required this.page,
    this.thumb,
    this.tracks = const [],
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasPhoto = thumb != null && thumb!.isNotEmpty;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: ContentWidth.wide),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.gutter,
          topBarInset(context),
          AppSpacing.gutter,
          AppSpacing.sm,
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 700;
            final titles = _Titles(
              name: name,
              page: page,
              tracks: tracks,
              size: wide
                  ? (box.maxWidth * 0.1).clamp(56.0, 104.0)
                  : (box.maxWidth * 0.14).clamp(40.0, 60.0),
            );
            if (!hasPhoto) return titles;
            final side = wide
                ? (box.maxWidth * 0.34).clamp(220.0, 360.0)
                : (box.maxWidth * 0.62).clamp(180.0, 300.0);
            final photo = Padding(
              // The place for the satellites, which go out to the right.
              padding: EdgeInsets.only(right: side * 0.22),
              child: SpotCover(
                url: thumb!,
                size: side,
                satellites: 3,
                liftUrl: thumb!,
                liftAlignment: const Alignment(0, -0.35),
                child: Thumbnail(
                  url: thumb!,
                  fit: BoxFit.cover,
                  hiRes: true,
                  alignment: const Alignment(0, -0.35),
                ),
              ),
            );
            if (!wide) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  photo,
                  const SizedBox(height: AppSpacing.lg),
                  titles,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: titles),
                const SizedBox(width: AppSpacing.lg),
                photo,
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The big name, the listeners in the artist's color, the controls.
class _Titles extends StatelessWidget {
  final String name;
  final ArtistPage page;
  final List<Track> tracks;
  final double size;

  const _Titles({
    required this.name,
    required this.page,
    required this.tracks,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: context.texts.displayLarge?.copyWith(
            fontSize: size,
            height: 0.95,
          ),
        ),
        if (page.monthlyListeners case final m?)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Text(
              m,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.texts.titleMedium?.copyWith(
                color: context.colors.accentMuted,
              ),
            ),
          ),
        if (tracks.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.lg),
          _Actions(page: page, tracks: tracks),
        ],
      ],
    );
  }
}

/// Play · Shuffle · Follow.
///
/// Play is the blob in the artist's color, as in the player and in
/// albums; shuffle and follow are words with their icon, beside it. "Follow"
/// is a star, not a bell: following an artist is keeping them
/// close, not asking to be notified of everything they do.
class _Actions extends ConsumerWidget {
  final ArtistPage page;
  final List<Track> tracks;

  const _Actions({required this.page, required this.tracks});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.read(playerProvider.notifier);
    final following = ref
        .watch(followsProvider)
        .any((a) => a.browseId == page.browseId);
    final colors = context.colors;

    Widget word(
      IconData icon,
      String label,
      VoidCallback onTap, {
      bool active = false,
    }) => TextButton.icon(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: active ? colors.accent : colors.textStrong,
        textStyle: context.texts.titleMedium,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      ),
      icon: Icon(icon, size: 22, color: colors.accent),
      label: Text(label),
    );

    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      children: [
        // Always the triangle: it means "start over with this
        // artist", not "pause".
        SpotPlayButton(
          playing: false,
          size: 64,
          onPressed: () {
            player.setShuffle(false);
            player.playTrack(tracks.first, queue: tracks);
          },
        ),
        const SizedBox(width: AppSpacing.xs),
        word(Icons.shuffle_rounded, 'Shuffle', () {
          player.setShuffle(true);
          player.playTrack(
            tracks[Random().nextInt(tracks.length)],
            queue: tracks,
          );
        }),
        word(
          following ? Icons.star_rounded : Icons.star_border_rounded,
          following ? 'Following' : 'Follow',
          () {
            final notifier = ref.read(followsProvider.notifier);
            if (following) {
              notifier.unfollow(page.browseId);
            } else {
              notifier.follow(page);
            }
          },
          active: following,
        ),
      ],
    );
  }
}

class _TopSongs extends StatelessWidget {
  final List<Track> tracks;
  final String name;
  final SectionLink? more;

  const _TopSongs({required this.tracks, required this.name, this.more});

  @override
  Widget build(BuildContext context) {
    if (tracks.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          title: 'Top songs',
          onTitleTap: more == null ? null : () => openSection(context, more!),
        ),
        // On a wide window in columns, like Apple Music on Mac: in a
        // single one, the title sat on the left and the play counts a thousand pixels
        // away, with emptiness in between. The columns fill
        // top to bottom, so the order reads as in a list.
        LayoutBuilder(
          builder: (context, box) {
            final columns = topSongColumns(box.maxWidth, tracks.length);
            if (columns == 1) {
              return Column(
                children: [
                  for (final track in tracks)
                    _SongRow(track: track, name: name, section: tracks),
                ],
              );
            }
            final rows = (tracks.length / columns).ceil();
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var c = 0; c < columns; c++)
                  Expanded(
                    child: Column(
                      children: [
                        for (
                          var i = c * rows;
                          i < min((c + 1) * rows, tracks.length);
                          i++
                        )
                          _SongRow(
                            track: tracks[i],
                            name: name,
                            section: tracks,
                          ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _SongRow extends ConsumerWidget {
  final Track track;
  final String name;

  /// The section's tracks: tapping one queues them all, from there.
  /// Before, the queue was the single track, and right after the radio started.
  final List<Track> section;

  const _SongRow({
    required this.track,
    required this.name,
    required this.section,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(playerProvider);
    final isCurrent = player.current?.id == track.id;
    return TrackTile(
      track: track,
      isCurrent: isCurrent,
      isPlaying: isCurrent && player.isPlaying,
      onTap: () =>
          ref.read(playerProvider.notifier).playTrack(track, queue: section),
      onArtistTap: null,
      // No icon in the queue: it covered the play counts, and said something
      // the row already says — the current track has its title in accent and
      // the animated bars on the cover.
    );
  }
}

class _Carousel extends StatelessWidget {
  final String title;
  final List<AlbumCard> cards;
  final void Function(AlbumCard card) onTap;

  /// The full section, when YouTube Music declares one. Not always:
  /// some artists already have all their albums in the carousel, and there an
  /// arrow would lead to a copy of the same row.
  final SectionLink? more;

  /// A row of artists. Before they were circles against the squares of the albums;
  /// now everything is a blob, and what tells them apart are the names centered below
  /// the photo, as in the artist cards of `MediaCard`.
  final bool circle;

  const _Carousel({
    required this.title,
    required this.cards,
    required this.onTap,
    this.more,
    this.circle = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The title in the column, the carousel not: it starts aligned with the
        // title but runs to the window's edge.
        ContentWidth(
          maxWidth: ContentWidth.wide,
          child: SizedBox(
            width: double.infinity,
            child: SectionHeader(
              title: title,
              onTitleTap: more == null
                  ? null
                  : () => openSection(context, more!),
            ),
          ),
        ),
        SizedBox(
          height: 196,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            // Aligned with the section title, and to the edge of the
            // window when the page is wide.
            padding: EdgeInsets.symmetric(
              horizontal: AppSpacing.gutter + RailBleed.of(context),
            ),
            itemCount: cards.length,
            itemBuilder: (context, i) {
              final card = cards[i];
              return Padding(
                padding: const EdgeInsets.only(right: 12),
                child: GestureDetector(
                  onTap: () => onTap(card),
                  child: SizedBox(
                    width: 130,
                    child: Column(
                      crossAxisAlignment: circle
                          ? CrossAxisAlignment.center
                          : CrossAxisAlignment.start,
                      children: [
                        // Albums and similar artists are blobs, without the
                        // glass slab around them: a rounded box
                        // behind a blob would draw its corners.
                        AspectRatio(
                          aspectRatio: 1,
                          child: SpotThumbnail(url: card.thumbnailUrl),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          card.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          card.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.white.withValues(alpha: 0.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// How many columns to put the most-played tracks in, given the width.
///
/// One column under 760 px (phone, narrow window); two or three above,
/// but at least two tracks per column: the typical five tracks go on two
/// columns of three and two, not on three with the last holding a single track.
@visibleForTesting
int topSongColumns(double width, int count) {
  final byWidth = width >= 1040 ? 3 : (width >= 760 ? 2 : 1);
  final byCount = max(1, count ~/ 2);
  return min(byWidth, byCount);
}
