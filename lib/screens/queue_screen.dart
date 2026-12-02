import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/track.dart';
import '../services/player_state.dart';
import '../widgets/content_width.dart';
import '../design/app_theme.dart';
import '../providers.dart';
import '../design/chrome.dart';
import '../widgets/empty_state.dart';
import '../widgets/equalizer_bars.dart';
import '../widgets/track_context_menu.dart';
import '../widgets/track_tile.dart';
import '../widgets/progress_fill.dart';
import '../widgets/toast.dart';
import '../widgets/large_title.dart';
import '../widgets/mix_editor.dart';
import '../services/party.dart';
import 'party_screen.dart';
import '../widgets/spot_controls.dart';
import '../widgets/section_header.dart';

/// The queue, shaped like Apple Music's.
///
/// At the top the track playing and the three modes that decide what comes
/// next; below, only what is still to play. Before it was a single list
/// from the first track to the last: the ones already heard sat among the
/// ones still to hear, and with a long queue the current track ended up
/// off screen — exactly the row you need to get oriented.
class QueueScreen extends ConsumerStatefulWidget {
  /// Inside the player, in place of the cover. There the current track and
  /// the system bars are already provided by the player around it: the queue
  /// shows the modes and what comes before and after.
  final bool embedded;

  const QueueScreen({super.key, this.embedded = false});

  @override
  ConsumerState<QueueScreen> createState() => _QueueScreenState();
}

class _QueueScreenState extends ConsumerState<QueueScreen> {
  /// The history stays closed: it is the part you rarely look at.
  bool _showHistory = false;

  @override
  Widget build(BuildContext context) {
    final player = ref.watch(playerProvider);
    final queue = player.queue;
    final current = player.currentIndex;
    final notifier = ref.read(playerProvider.notifier);
    // The transitions between songs, with AutoMix on and when asked for:
    // tapped, each opens the mix editor.
    final mixes = player.automix && ref.watch(mixTransitionsShownProvider);
    // Who added each song, during a party.
    final guests = ref.watch(partyProvider.select((p) => p.requests));

    // The tracks after the current one, and those before. Without a current
    // track (queue restored and never started) it is all "after".
    final start = current < 0 ? 0 : current + 1;
    final upcoming = start < queue.length
        ? queue.sublist(start)
        : const <Track>[];
    final history = current > 0 ? queue.sublist(0, current) : const <Track>[];

    // No SafeArea: the top inset is given by topContentInset, which knows
    // even when someone else has already added it. Inside the SubPage opened
    // from the playing track a SafeArea added its own height to
    // that of the glass bar, and the queue opened with two hundred pixels
    // of empty space above the title.
    final embedded = widget.embedded;
    return Padding(
      // Inside the player the list fades at the top: it goes down a little, so
      // the modes sit in the solid stretch and not under the fade.
      padding: EdgeInsets.only(
        top: embedded ? AppSpacing.xl : topContentInset(context),
      ),
      // Centered column: on a wide window the content stretched
      // from edge to edge, with half the screen empty on the right.
      child: ContentWidth(
        maxWidth: ContentWidth.wide,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!embedded)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.gutter,
                  AppSpacing.md,
                  AppSpacing.gutter,
                  AppSpacing.md,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Expanded(child: LargeTitle('Queue')),
                    // The shared queue: guests add songs from their phones.
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: _PartyButton(
                        on: ref.watch(partyProvider.select((p) => p.running)),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        '${queue.length} song${queue.length == 1 ? '' : 's'}',
                        style: context.texts.titleMedium?.copyWith(
                          color: context.colors.accentMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (queue.isEmpty)
              const Expanded(
                child: EmptyState(
                  icon: Icons.playlist_add_rounded,
                  title: 'The queue is empty',
                  message: 'Search for a song and hit play.',
                ),
              )
            else
              Expanded(
                child: ReorderableListView.builder(
                  padding: EdgeInsets.only(
                    bottom: embedded
                        ? AppSpacing.lg
                        : listBottomPadding(context, ref),
                  ),
                  // On desktop the handle is needed: without it, dragging a
                  // row and scrolling the list would be the same gesture.
                  buildDefaultDragHandles: false,
                  header: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!embedded)
                        if (player.current case final now?)
                          _NowPlaying(track: now, isPlaying: player.isPlaying),
                      // The modes inside the player too: there the
                      // toggles have moved into the "…" menu, and this is
                      // the place where they are needed, as in Apple's
                      // queue — you see the effect on the list below at once.
                      _Modes(player: player),
                      if (history.isNotEmpty) ...[
                        _HistoryToggle(
                          count: history.length,
                          open: _showHistory,
                          onTap: () =>
                              setState(() => _showHistory = !_showHistory),
                        ),
                        if (_showHistory)
                          for (var i = 0; i < history.length; i++)
                            TrackTile(
                              track: history[i],
                              enableSwipeActions: false,
                              onTap: () => notifier.playAt(i),
                            ),
                      ],
                      _SectionTitle(
                        upcoming.isEmpty ? 'Nothing up next' : 'Up next',
                        // With random the order does not matter: the next
                        // is chosen by chance, not by the list.
                        trailing: upcoming.length > 2 && !player.shuffle
                            ? const _SmartReorderButton()
                            : null,
                      ),
                      // From the playing song into the first one up next.
                      if (mixes && upcoming.isNotEmpty)
                        if (player.current case final now?)
                          MixTransitionChip(out: now, incoming: upcoming.first),
                    ],
                  ),
                  // The list's indices count from after the current
                  // track; the real queue wants them absolute. The same offset
                  // on origin and destination, so ReorderableListView's
                  // convention stays the one resolveMove already
                  // knows how to read.
                  onReorder: (from, to) =>
                      notifier.moveInQueue(start + from, start + to),
                  itemCount: upcoming.length,
                  itemBuilder: (context, j) {
                    final i = start + j;
                    final track = queue[i];
                    final tile = TrackTile(
                      track: track,
                      // In the queue "add to queue" would duplicate the
                      // track, and the sideways drag would be confused
                      // with the one for reordering.
                      enableSwipeActions: false,
                      onTap: () => notifier.playAt(i),
                      extraMenuActions: [
                        TrackMenuAction(
                          icon: Icons.remove_circle_outline_rounded,
                          label: 'Remove from queue',
                          isDestructive: true,
                          onSelected: () => notifier.removeFromQueue(i),
                        ),
                      ],
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (guests[track.id] case final r?)
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 110),
                              child: Text(
                                r.guestName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.texts.labelMedium?.copyWith(
                                  color: context.colors.accent,
                                ),
                              ),
                            ),
                          IconButton(
                            icon: Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: context.colors.textFaint,
                            ),
                            tooltip: 'Remove from queue',
                            onPressed: () => notifier.removeFromQueue(i),
                          ),
                          ReorderableDragStartListener(
                            index: j,
                            child: Icon(
                              Icons.drag_handle_rounded,
                              color: context.colors.textFaint,
                            ),
                          ),
                        ],
                      ),
                    );
                    // The transition into the next song hangs under the
                    // row, and moves with it when it is dragged.
                    return KeyedSubtree(
                      key: ValueKey('${track.id}_$i'),
                      child: mixes && i + 1 < queue.length
                          ? Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                tile,
                                MixTransitionChip(
                                  out: track,
                                  incoming: queue[i + 1],
                                ),
                              ],
                            )
                          : tile,
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The track playing, at the top.
class _NowPlaying extends StatelessWidget {
  final Track track;
  final bool isPlaying;

  const _NowPlaying({required this.track, required this.isPlaying});

  @override
  Widget build(BuildContext context) {
    // The playing track as the biggest thing in the queue: its
    // blob with the satellites and the big title. It is the point from which
    // everything below is read.
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.gutter,
        0,
        AppSpacing.gutter,
        AppSpacing.lg,
      ),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 34),
            child: SpotCover(url: track.thumbnailUrl, size: 112, satellites: 3),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    EqualizerBars(
                      color: context.colors.accent,
                      animating: isPlaying,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Text(
                      isPlaying ? 'Now playing' : 'Paused',
                      style: context.texts.labelLarge?.copyWith(
                        color: context.colors.accent,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  track.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.texts.headlineMedium,
                ),
                Text(
                  track.author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.texts.titleMedium?.copyWith(
                    color: context.colors.accentMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Shuffle, Repeat and Autoplay, like the three capsules of Apple's queue.
///
/// They are here as well as in the player because this is where what comes
/// next is decided: looking at the queue you also see the effect of each.
class _Modes extends ConsumerWidget {
  final PlayerState player;

  const _Modes({required this.player});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(playerProvider.notifier);
    final radio = ref.watch(radioProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.gutter - 6,
        0,
        AppSpacing.gutter,
        AppSpacing.sm,
      ),
      // A single row, which tightens if it does not fit: it is a sentence,
      // "shuffle, repeat, autoplay", and wrapped on a narrow phone
      // it became a single word under the other two.
      child: Align(
        alignment: Alignment.centerLeft,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: AppSpacing.xs,
            children: [
              _ModePill(
                icon: Icons.shuffle_rounded,
                label: 'Shuffle',
                active: player.shuffle,
                onTap: notifier.toggleShuffle,
              ),
              _ModePill(
                icon: player.repeat == RepeatMode.one
                    ? Icons.repeat_one_rounded
                    : Icons.repeat_rounded,
                label: player.repeat == RepeatMode.one
                    ? 'Repeat one'
                    : 'Repeat',
                active: player.repeat != RepeatMode.off,
                onTap: notifier.toggleRepeat,
              ),
              // The infinite: when the queue ends, it continues with similar
              // tracks instead of stopping.
              _ModePill(
                icon: Icons.all_inclusive_rounded,
                label: 'Autoplay',
                active: radio,
                onTap: ref.read(radioProvider.notifier).toggle,
              ),
              // The transitions between the songs below, to see them and
              // set them by hand: only with AutoMix, which plays them.
              if (player.automix)
                _ModePill(
                  icon: Icons.swap_vert_rounded,
                  label: 'Mixes',
                  active: ref.watch(mixTransitionsShownProvider),
                  onTap: ref.read(mixTransitionsShownProvider.notifier).toggle,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ModePill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _ModePill({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // A word that lights up: off it is grey, on it takes the track's
    // colour and its little blob in front. No capsules: the three
    // modes read as a sentence, "shuffle, repeat, autoplay".
    final colors = context.colors;
    final fg = active ? colors.accent : colors.textFaint;
    return Semantics(
      button: true,
      toggled: active,
      label: label,
      child: TextButton.icon(
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: fg,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          textStyle: context.texts.headlineSmall?.copyWith(fontSize: 22),
        ),
        icon: Icon(icon, size: 22, color: fg),
        label: Text(label),
      ),
    );
  }
}

class _HistoryToggle extends StatelessWidget {
  final int count;
  final bool open;
  final VoidCallback onTap;

  const _HistoryToggle({
    required this.count,
    required this.open,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.gutter,
          AppSpacing.sm,
          AppSpacing.gutter,
          AppSpacing.sm,
        ),
        child: Row(
          children: [
            Text('History', style: sectionTitleStyle(context)),
            const SizedBox(width: AppSpacing.xs),
            Text(
              '$count',
              style: context.texts.bodyMedium?.copyWith(
                color: context.colors.textMuted,
                fontFeatures: AppTypography.tabular,
              ),
            ),
            const Spacer(),
            AnimatedRotation(
              turns: open ? 0.25 : 0,
              duration: AppMotion.fast,
              child: Icon(
                Icons.chevron_right_rounded,
                color: context.colors.textFaint,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  final Widget? trailing;

  const _SectionTitle(this.text, {this.trailing});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.gutter,
        AppSpacing.md,
        AppSpacing.gutter,
        AppSpacing.xs,
      ),
      child: Row(
        children: [
          Expanded(child: Text(text, style: sectionTitleStyle(context))),
          ?trailing,
        ],
      ),
    );
  }
}

/// Reorders what comes next, by tempo and key: with AutoMix every
/// transition flows better. The current track stays where it is. While it
/// analyzes the button fills up; pressed again, it cancels.
class _SmartReorderButton extends ConsumerWidget {
  const _SmartReorderButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FillJobButton<bool>(
      job: (onProgress, cancelled) => ref
          .read(playerProvider.notifier)
          .smartReorderUpcoming(onProgress: onProgress, cancelled: cancelled),
      onDone: (done) {
        if (!done) return;
        showToast(
          'Queue Reordered for Smooth Transitions',
          icon: Icons.auto_awesome_rounded,
        );
      },
      builder: (context, progress, onTap) => ProgressFill(
        progress: progress,
        child: TextButton.icon(
          style: TextButton.styleFrom(
            foregroundColor: context.colors.accent,
            visualDensity: VisualDensity.compact,
          ),
          icon: const Icon(Icons.auto_awesome_rounded, size: 16),
          label: Text(progress == null ? 'Smart Reorder' : 'Analyzing…'),
          onPressed: onTap,
        ),
      ),
    );
  }
}

/// Opens the party screen; lit while the party is on.
class _PartyButton extends StatelessWidget {
  final bool on;

  const _PartyButton({required this.on});

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      style: TextButton.styleFrom(
        foregroundColor: on ? context.colors.accent : context.colors.textMuted,
        visualDensity: VisualDensity.compact,
      ),
      icon: const Icon(Icons.celebration_rounded, size: 18),
      label: Text(on ? 'Party on' : 'Party'),
      onPressed: () => openParty(context),
    );
  }
}
