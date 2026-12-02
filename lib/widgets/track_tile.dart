import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../design/spot.dart';
import '../models/track.dart';
import '../providers.dart';
import 'equalizer_bars.dart';
import 'thumbnail.dart';
import 'track_context_menu.dart';
import 'toast.dart';

String formatDuration(Duration? d) {
  if (d == null) return '--:--';
  final h = d.inHours;
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  // Without a leading zero on the minutes: "2:55", not "02:55".
  if (h > 0) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }
  return '${d.inMinutes}:$s';
}

/// A row for a single track.
///
/// Content rows stay opaque: in this design language glass is reserved for
/// chrome, so a list scrolling under the tab bar reads cleanly.
class TrackTile extends ConsumerWidget {
  final Track track;
  final VoidCallback? onTap;

  /// Invoked when the artist name is tapped (artist page navigation).
  final VoidCallback? onArtistTap;

  /// Long-press callback (for context menu).
  final VoidCallback? onLongPress;
  final Widget? trailing;
  final bool isCurrent;
  final bool isPlaying;

  /// Extra entries appended to the context menu, e.g. "Remove from queue".
  final List<TrackMenuAction> extraMenuActions;

  /// Lists that genuinely should not offer the menu can opt out.
  final bool enableContextMenu;

  /// Swiping the row sideways: right is "play next", left is "add to
  /// queue". Off where it makes no sense — in the queue itself, adding to
  /// the queue would duplicate the track you are looking at.
  final bool enableSwipeActions;

  /// When present, swiping left removes the track from the collection
  /// instead of adding it to the queue, and the row really goes away.
  final VoidCallback? onSwipeRemove;

  /// The track number in place of the cover.
  ///
  /// Only in albums: there every row repeated the exact same cover, i.e. a
  /// square that said nothing repeated fourteen times. Apple puts the
  /// number, which does tell you where you are in the record.
  final int? number;

  /// The album's artist, in the rows of an album.
  ///
  /// The row is then built like Apple's: the title, and below the performers
  /// only when they aren't the same as the album's — in "early life crisis"
  /// every row repeated "Nettspend", and the only real information was the
  /// guest on "pain talk". Plays and duration go to the right.
  final String? albumArtist;

  /// Plays and duration on the right, in aligned columns, instead of the
  /// duration trailing the performers: the layout of the pages of a
  /// collection — album, playlist, liked songs — so that they look alike.
  final bool columns;

  const TrackTile({
    super.key,
    required this.track,
    this.onTap,
    this.onArtistTap,
    this.onLongPress,
    this.trailing,
    this.isCurrent = false,
    this.isPlaying = false,
    this.extraMenuActions = const [],
    this.enableContextMenu = true,
    this.number,
    this.albumArtist,
    this.enableSwipeActions = true,
    this.onSwipeRemove,
    this.columns = false,
  });

  /// Same name, ignoring case and spaces.
  static bool _sameArtist(String a, String b) =>
      a.trim().toLowerCase() == b.trim().toLowerCase();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = context.colors.accent;
    final album = albumArtist;
    final faint = context.texts.bodySmall?.copyWith(
      color: context.colors.textFaint,
      fontFeatures: AppTypography.tabular,
    );
    final titleText = Text(
      track.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: context.texts.titleMedium?.copyWith(
        color: isCurrent ? accent : null,
        fontWeight: FontWeight.w700,
      ),
    );
    final artistText = GestureDetector(
      onTap: onArtistTap,
      child: Text(
        track.author,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        // The performers in the muted album color, like under the covers:
        // the row reads in two tones, the track and whose it is.
        style: context.texts.bodyMedium?.copyWith(
          color: context.colors.accentMuted,
          fontWeight: onArtistTap != null ? FontWeight.w600 : null,
        ),
      ),
    );

    final leading = number != null
        ? SizedBox(
            width: 34,
            height: 52,
            child: Center(
              // The playing track gets the little bars in place of the number:
              // the row says it's this one.
              child: isCurrent
                  ? EqualizerBars(color: accent, animating: isPlaying)
                  : Text(
                      '$number',
                      style: context.texts.titleLarge?.copyWith(
                        color: context.colors.accentMuted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
            ),
          )
        : SizedBox.square(
            dimension: 56,
            // A small blob sits rounder (wobble 0.6): at 56px a very lopsided
            // shape reads as a mistake. The seed is the cover's address, as
            // in [SpotThumbnail], so the row has the same blob as the queue
            // and the detail.
            child: Spot(
              seed: track.thumbnailUrl,
              wobble: 0.6,
              // The track being listened to has an outline in the track's color.
              rim: isCurrent ? accent : Colors.white.withValues(alpha: 0.08),
              rimWidth: isCurrent ? 2.5 : 1.2,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Thumbnail(url: track.thumbnailUrl),
                  if (isCurrent)
                    ColoredBox(
                      color: Colors.black.withValues(alpha: 0.45),
                      child: Center(
                        child: EqualizerBars(
                          color: accent,
                          animating: isPlaying,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );

    final title = album == null
        ? titleText
        : Row(
            children: [
              Flexible(child: titleText),
              // In the album the badge follows the title: below, the row of
              // performers usually isn't there.
              if (track.isExplicit) ...[
                const SizedBox(width: AppSpacing.xs),
                const _ExplicitBadge(),
              ],
            ],
          );

    final Widget? subtitle = album == null
        ? Row(
            children: [
              // The badge sits before the performers, not next to the title:
              // there it would compete with the track name.
              if (track.isExplicit) ...[
                const _ExplicitBadge(),
                const SizedBox(width: AppSpacing.xxs),
              ],
              Flexible(child: artistText),
              if (!columns)
                Text('  ·  ${formatDuration(track.duration)}', style: faint),
            ],
          )
        : _sameArtist(track.author, album)
        ? null
        : artistText;

    // The plays in a column on the right: inside the metadata row they
    // would contend for space with the artists' names.
    final Widget end =
        trailing ??
        (album == null && !columns
            ? _Plays(track: track)
            // The duration on top, light and in the titles' typeface, and
            // below the plays in the track's color: the same structure as
            // title and artist on the left.
            : SizedBox(
                width: 78,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      formatDuration(track.duration),
                      style: context.texts.titleLarge?.copyWith(
                        color: context.colors.textStrong.withValues(alpha: 0.9),
                        fontFeatures: AppTypography.tabular,
                      ),
                    ),
                    // Without plays the row below stays empty: that way the
                    // duration is always level with the title.
                    if (track.playsShort == null)
                      const SizedBox(height: 20)
                    else
                      _Plays(track: track),
                  ],
                ),
              ));

    final tile = _TrackRow(
      onTap: onTap,
      onLongPress: onLongPress,
      leading: leading,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title,
          if (subtitle != null) ...[const SizedBox(height: 2), subtitle],
        ],
      ),
      trailing: end,
    );

    final withMenu = enableContextMenu
        // Wrapping here means every list in the app gets the menu at once,
        // instead of eight call sites each remembering to add it.
        ? TrackContextMenuRegion(
            track: track,
            extraActions: extraMenuActions,
            onLongPress: onLongPress,
            child: tile,
          )
        : tile;

    if (!enableSwipeActions) return withMenu;
    return _Swipe(track: track, onRemove: onSwipeRemove, child: withMenu);
  }
}

/// The two swipe actions, like in Apple Music.
///
/// The row doesn't go away: `confirmDismiss` performs the action and answers
/// no, so it returns to its place. Dismissible is made for removing, but
/// here its physics only serve to give the gesture a threshold and an
/// elastic return.
///
/// The key doesn't have to be unique in the list: the Dismissible is the
/// only child of this row, so it has no siblings to be confused with —
/// even when the same track appears twice.
class _Swipe extends ConsumerWidget {
  final Track track;
  final Widget child;
  final VoidCallback? onRemove;

  const _Swipe({required this.track, required this.child, this.onRemove});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = context.colors.accent;
    return Dismissible(
      key: ValueKey('swipe-${track.id}'),
      dismissThresholds: const {
        DismissDirection.startToEnd: 0.28,
        DismissDirection.endToStart: 0.28,
      },
      background: _SwipeBackground(
        color: accent,
        icon: Icons.playlist_play_rounded,
        label: 'Play next',
        alignment: Alignment.centerLeft,
      ),
      secondaryBackground: onRemove != null
          ? _SwipeBackground(
              color: context.colors.danger,
              icon: Icons.heart_broken_rounded,
              label: 'Remove',
              alignment: Alignment.centerRight,
            )
          : _SwipeBackground(
              color: context.colors.radio,
              icon: Icons.queue_music_rounded,
              label: 'Add to queue',
              alignment: Alignment.centerRight,
            ),
      // Removing only goes left, and the row really goes away: whoever
      // removes it also takes it out of the list in the same frame.
      onDismissed: (_) => onRemove?.call(),
      confirmDismiss: (direction) async {
        if (onRemove != null && direction == DismissDirection.endToStart) {
          return true;
        }
        final player = ref.read(playerProvider.notifier);
        final next = direction == DismissDirection.startToEnd;
        if (next) {
          player.playNext(track);
        } else {
          player.addToQueue(track);
        }
        // The row comes back right away: without feedback the action
        // would seem not to have happened.
        HapticFeedback.mediumImpact();
        showToast(
          next ? 'Playing Next' : 'Added to Queue',
          icon: next ? Icons.playlist_play_rounded : Icons.playlist_add_rounded,
        );
        return false;
      },
      child: child,
    );
  }
}

class _SwipeBackground extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String label;
  final Alignment alignment;

  const _SwipeBackground({
    required this.color,
    required this.icon,
    required this.label,
    required this.alignment,
  });

  @override
  Widget build(BuildContext context) {
    final start = alignment == Alignment.centerLeft;
    return ColoredBox(
      color: color.withValues(alpha: 0.9),
      child: Align(
        alignment: alignment,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!start) Text(label, style: context.texts.titleSmall),
              if (!start) const SizedBox(width: AppSpacing.xs),
              Icon(icon, color: Colors.white),
              if (start) const SizedBox(width: AppSpacing.xs),
              if (start) Text(label, style: context.texts.titleSmall),
            ],
          ),
        ),
      ),
    );
  }
}

/// The number of plays of the track, when YouTube Music declares it.
class _Plays extends StatelessWidget {
  final Track track;

  const _Plays({required this.track});

  @override
  Widget build(BuildContext context) {
    final plays = track.playsShort;
    if (plays == null) return const SizedBox.shrink();
    final color = context.colors.accentMuted;
    // The plays in the track's color, with the small play triangle in front:
    // it's clear what that number counts without writing it out.
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.play_arrow_rounded, size: 16, color: color),
        const SizedBox(width: 2),
        Flexible(
          child: Text(
            plays,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.texts.titleMedium?.copyWith(
              color: color,
              fontFeatures: AppTypography.tabular,
            ),
          ),
        ),
      ],
    );
  }
}

/// The explicit-content badge.
///
/// A glyph, not the word: it's the convention of every music app, and in a
/// row forty points tall a whole word doesn't fit.
class _ExplicitBadge extends StatelessWidget {
  const _ExplicitBadge();

  @override
  Widget build(BuildContext context) {
    final color = context.colors.accentMuted;
    return Container(
      width: 16,
      height: 16,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        border: Border.all(color: color, width: 1.2),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        'E',
        style: context.texts.labelSmall?.copyWith(
          fontSize: 10,
          height: 1,
          letterSpacing: 0,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }
}

/// A track row: no background, no separators, no box on mouse hover. With
/// the mouse over, the cover grows slightly and title and artist slide a
/// little to the right: the row leans toward you. When pressed, the cover
/// shrinks.
class _TrackRow extends StatefulWidget {
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget leading;
  final Widget body;
  final Widget trailing;

  const _TrackRow({
    required this.onTap,
    required this.onLongPress,
    required this.leading,
    required this.body,
    required this.trailing,
  });

  @override
  State<_TrackRow> createState() => _TrackRowState();
}

class _TrackRowState extends State<_TrackRow> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    const d = Duration(milliseconds: 200);
    const curve = Curves.easeOutCubic;
    return MouseRegion(
      cursor: widget.onTap == null
          ? MouseCursor.defer
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onTapDown: (_) => setState(() => _down = true),
        onTapUp: (_) => setState(() => _down = false),
        onTapCancel: () => setState(() => _down = false),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: 9,
          ),
          child: Row(
            children: [
              AnimatedScale(
                scale: _down ? 0.92 : (_hover ? 1.1 : 1),
                duration: d,
                curve: curve,
                child: widget.leading,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: AnimatedSlide(
                  offset: Offset(_hover ? 0.012 : 0, 0),
                  duration: d,
                  curve: curve,
                  child: widget.body,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              widget.trailing,
            ],
          ),
        ),
      ),
    );
  }
}
