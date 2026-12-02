import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/accent.dart';
import '../design/chrome.dart';
import '../design/app_theme.dart';
import '../models/artist_names.dart';
import '../models/track.dart';
import '../providers.dart';
import '../widgets/artist_links.dart';
import '../widgets/artwork_backdrop.dart';
import '../widgets/detail_scaffold.dart';
import '../widgets/empty_state.dart';
import '../widgets/large_title.dart';
import '../widgets/spot_controls.dart';
import '../widgets/thumbnail.dart';
import '../widgets/track_tile.dart';
import '../widgets/content_width.dart';
import '../widgets/mix_editor.dart';

/// Everything a media detail page needs to render.
class MediaDetail {
  final String title;

  /// The small line under the artist, joined with " · ": "Album · 2026".
  /// In Apple Music that spot holds the genre; YouTube Music doesn't give
  /// it, but it does say what kind of record this is, which is more useful.
  /// Nulls are skipped.
  final List<String?> meta;

  /// The summary at the bottom of the tracks: "21 songs, 48 minutes". Apple
  /// puts it there, where the list ends, and not at the top where it
  /// competes for space with title and artist.
  final List<String?> footnote;

  /// The artist, made clickable in front of the rest of the metadata. It
  /// is kept out of [meta] for exactly this reason: inside an already
  /// joined string, only the part that names it couldn't be made tappable.
  final String? artist;

  /// The id of its page, when known; without it, it is searched by name.
  final String? artistId;

  final String imageUrl;
  final List<Track> tracks;

  /// Extra per-row trailing widget, e.g. a remove button.
  final Widget Function(Track track, int index)? trailingBuilder;

  /// Track numbers instead of covers: applies to albums.
  ///
  /// The position is enough. The number YouTube Music sends always matches
  /// it, verified also on a double album and a deluxe edition, where gaps
  /// or per-disc numbering would be expected.
  final bool numbered;

  /// What goes at the bottom of the page, after the tracks.
  final Widget? footer;

  /// A drawn cover, in place of the image at [imageUrl].
  final Widget? cover;

  /// Between the two buttons and the tracks: for searching inside the
  /// collection.
  final Widget? tools;

  /// What to show when there are no tracks, in place of the generic
  /// message, e.g. "no results" while searching.
  final Widget? empty;

  /// Swiping left removes the track from the collection, like "Delete" in
  /// Apple's lists, instead of adding it to the queue.
  final void Function(Track track)? onSwipeRemove;

  const MediaDetail({
    required this.title,
    required this.imageUrl,
    required this.tracks,
    this.meta = const [],
    this.footnote = const [],
    this.artist,
    this.artistId,
    this.trailingBuilder,
    this.numbered = false,
    this.footer,
    this.cover,
    this.tools,
    this.empty,
    this.onSwipeRemove,
  });
}

/// One page for albums, remote playlists and user playlists.
///
/// These were three separate screens whose headers differed only by a label
/// and whose track rows were byte-identical apart from the class name.
///
/// The layout follows Apple Music on iOS 27: the artwork bleeds into the
/// page and tints it rather than sitting in a box, and the primary actions
/// sit directly under the title instead of being buried in a toolbar.
class MediaDetailPage extends ConsumerWidget {
  final MediaDetail detail;

  /// How far to inset from the top. Normally the space of the glass bar,
  /// which floats above the content; inside `SubPage`, where the bar sits
  /// in the flow and the content already starts below it, pass 0.
  final double? topInset;

  const MediaDetailPage({super.key, required this.detail, this.topInset});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = detail.tracks;
    final mixes = tracks.length > 1 && ref.watch(mixTransitionsShownProvider);

    // The page takes its colour from its own artwork rather than from
    // whatever is playing: on an album page the album decides, the way
    // Apple Music does.
    return AccentScope(
      artworkUrl: detail.imageUrl,
      // Its own Material instead of inheriting it from the caller: the rows
      // are ListTiles, which throw without an ancestor Material. It only
      // worked because every caller supplied one on its own.
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          children: [
            // The blurred cover behind, as in the player: it is the same
            // page of the same record, and here it stayed on a flat black
            // background while the buttons already took the album's colour.
            Positioned.fill(
              child: ArtworkBackdrop(
                artUrl: detail.imageUrl,
                baseColor:
                    ref
                        .watch(backdropColorProvider(detail.imageUrl))
                        .valueOrNull ??
                    Colors.black,
                palette: ref
                    .watch(artworkPaletteProvider(detail.imageUrl))
                    .valueOrNull,
                trackId: detail.imageUrl,
              ),
            ),
            // A single column: the record's head is a band at the top of
            // the list and scrolls away with it, the tracklist takes the
            // full width. It used to be a fixed column for the cover, a
            // third of the window wide for the whole height: a lot of space
            // for one image, and on the phone the cover alone filled the
            // screen before the first track.
            ContentWidth(
              maxWidth: ContentWidth.wide,
              child: CollapsingTitleFrame(
                title: detail.title,
                barOffset: DetailScaffold.backButtonOffset,
                child: ListView(
                  padding: EdgeInsets.only(
                    top: topInset ?? topBarInset(context),
                    bottom: listBottomPadding(context, ref),
                  ),
                  children: [
                    _Header(detail: detail),
                    // Outside the tracks branch: while searching, a filter
                    // with no results must not make the field being typed
                    // into disappear.
                    if (detail.tools case final tools?)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.gutter,
                          AppSpacing.xs,
                          AppSpacing.gutter,
                          AppSpacing.sm,
                        ),
                        child: tools,
                      ),
                    if (tracks.isEmpty)
                      detail.empty ??
                          const Padding(
                            padding: EdgeInsets.only(top: AppSpacing.xl),
                            child: EmptyState(
                              icon: Icons.music_off_rounded,
                              title: 'No tracks available',
                            ),
                          )
                    else ...[
                      for (var i = 0; i < tracks.length; i++) ...[
                        _Row(
                          track: tracks[i],
                          queue: tracks,
                          number: detail.numbered ? i + 1 : null,
                          albumArtist: detail.numbered ? detail.artist : null,
                          trailing: detail.trailingBuilder?.call(tracks[i], i),
                          onSwipeRemove: detail.onSwipeRemove,
                        ),
                        // The transition into the next song, as it will
                        // play from this list.
                        if (mixes && i + 1 < tracks.length)
                          MixTransitionChip(
                            out: tracks[i],
                            incoming: tracks[i + 1],
                          ),
                      ],
                      _Footnote(parts: detail.footnote),
                      ?detail.footer,
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The record's head: a horizontal band at the top of the list. On the
/// left the blob cover with its satellites, on the right the large title,
/// the artist, the data and the controls. On the phone the same band,
/// smaller: cover and title side by side, the controls below at full
/// width.
class _Header extends ConsumerWidget {
  final MediaDetail detail;

  const _Header({required this.detail});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meta = [
      for (final m in detail.meta)
        if (m != null && m.isNotEmpty) m,
    ].join(' · ');
    final tracks = detail.tracks;
    final player = ref.read(playerProvider.notifier);

    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 600;
        final cover = wide ? 200.0 : (box.maxWidth * 0.34).clamp(104.0, 150.0);

        final actions = tracks.isEmpty
            ? null
            : Row(
                children: [
                  // Play is the blob in the record's colour, as in the
                  // player; shuffle sits next to it as a word.
                  SpotPlayButton(
                    playing: false,
                    size: wide ? 62 : 56,
                    onPressed: () {
                      player.setShuffle(false);
                      player.playTrack(tracks.first, queue: tracks);
                    },
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  _RoundAction(
                    icon: Icons.shuffle_rounded,
                    label: 'Shuffle',
                    onTap: () {
                      player.setShuffle(true);
                      final start = tracks[Random().nextInt(tracks.length)];
                      player.playTrack(start, queue: tracks);
                    },
                  ),
                  // The transitions between the songs, to set them by hand
                  // like a DJ: shown between the rows.
                  if (tracks.length > 1)
                    _RoundAction(
                      icon: Icons.swap_vert_rounded,
                      label: 'Mixes',
                      // On the phone the word doesn't fit next to the
                      // other two: the icon alone.
                      iconOnly: !wide,
                      active: ref.watch(mixTransitionsShownProvider),
                      onTap: ref
                          .read(mixTransitionsShownProvider.notifier)
                          .toggle,
                    ),
                ],
              );

        final text = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // At most two lines: a long title ("AM I THE DRAMA? (Beat
            // Edition)") gets smaller instead of wrapping a third time and
            // pushing the whole header down.
            LayoutBuilder(
              builder: (context, box) {
                final base = context.texts.displayLarge!.copyWith(height: 1.02);
                final size = fitTitleSize(
                  detail.title,
                  base,
                  maxWidth: box.maxWidth,
                  largest: wide ? 46 : 28,
                  smallest: wide ? 30 : 20,
                  lines: 2,
                  direction: Directionality.of(context),
                  scaler: MediaQuery.textScalerOf(context),
                );
                return LargeTitle(
                  detail.title,
                  maxLines: 3,
                  style: base.copyWith(fontSize: size),
                );
              },
            ),
            // The artist in the record's colour: the second thing read, and
            // it leads to its page.
            if (detail.artist != null && detail.artist!.trim().isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xxs),
              ArtistLinks.names(
                names: ArtistNames.splitArtists(detail.artist!),
                primaryId: detail.artistId,
                style:
                    (wide
                            ? context.texts.titleLarge
                            : context.texts.titleMedium)
                        ?.copyWith(color: context.colors.accent),
              ),
            ],
            if (meta.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                meta,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: context.texts.bodyMedium?.copyWith(
                  color: context.colors.textFaint,
                ),
              ),
            ],
            if (wide && actions != null) ...[
              const SizedBox(height: AppSpacing.md),
              actions,
            ],
          ],
        );

        // The cover with the satellites: the box accounts for the extra
        // third on the right where they fall, so they don't land on the
        // title.
        final art = Padding(
          padding: EdgeInsets.only(right: cover * 0.36),
          child: SpotCover(
            url: detail.imageUrl,
            size: cover,
            satellites: 3,
            // Only a real cover is raised: a playlist collage has no
            // subject.
            liftUrl: detail.cover == null && detail.imageUrl.isNotEmpty
                ? detail.imageUrl
                : null,
            child: detail.cover ?? Thumbnail(url: detail.imageUrl, hiRes: true),
          ),
        );

        return Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.gutter,
            AppSpacing.xs,
            AppSpacing.gutter,
            AppSpacing.lg,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: wide
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.center,
                children: [
                  art,
                  SizedBox(width: wide ? AppSpacing.md : AppSpacing.xs),
                  Expanded(child: text),
                ],
              ),
              if (!wide && actions != null) ...[
                const SizedBox(height: AppSpacing.md),
                actions,
              ],
            ],
          ),
        );
      },
    );
  }
}

/// A secondary control next to play: icon and word, in the record's
/// muted colour.
class _RoundAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// On, for a toggle: the word takes the record's colour too.
  final bool active;

  /// Just the icon, with the word as its tooltip.
  final bool iconOnly;

  const _RoundAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.iconOnly = false,
  });

  @override
  Widget build(BuildContext context) {
    if (iconOnly) {
      return IconButton(
        tooltip: label,
        isSelected: active,
        onPressed: onTap,
        icon: Icon(
          icon,
          size: 24,
          color: active ? context.colors.accent : context.colors.textStrong,
        ),
      );
    }
    return TextButton.icon(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: active
            ? context.colors.accent
            : context.colors.textStrong,
        textStyle: context.texts.titleMedium,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
      icon: Icon(icon, size: 22, color: context.colors.accent),
      label: Text(label),
    );
  }
}

/// The summary under the last track.
class _Footnote extends StatelessWidget {
  final List<String?> parts;

  const _Footnote({required this.parts});

  @override
  Widget build(BuildContext context) {
    final lines = [
      for (final p in parts)
        if (p != null && p.isNotEmpty) p,
    ];
    if (lines.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.gutter,
        AppSpacing.md,
        AppSpacing.gutter,
        AppSpacing.sm,
      ),
      child: Text(
        lines.join('\n'),
        style: context.texts.bodySmall?.copyWith(
          color: context.colors.textMuted,
          height: 1.5,
        ),
      ),
    );
  }
}

/// Play and shuffle, side by side under the title.

class _Row extends ConsumerWidget {
  final Track track;
  final List<Track> queue;
  final Widget? trailing;

  final int? number;
  final String? albumArtist;
  final void Function(Track track)? onSwipeRemove;

  const _Row({
    required this.track,
    required this.queue,
    this.trailing,
    this.number,
    this.albumArtist,
    this.onSwipeRemove,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isCurrent = ref.watch(
      playerProvider.select((s) => s.current?.id == track.id),
    );
    final isPlaying = ref.watch(playerProvider.select((s) => s.isPlaying));

    return TrackTile(
      track: track,
      number: number,
      albumArtist: albumArtist,
      isCurrent: isCurrent,
      isPlaying: isCurrent && isPlaying,
      trailing: trailing,
      columns: true,
      onSwipeRemove: onSwipeRemove == null ? null : () => onSwipeRemove!(track),
      onTap: () =>
          ref.read(playerProvider.notifier).playTrack(track, queue: queue),
    );
  }
}
