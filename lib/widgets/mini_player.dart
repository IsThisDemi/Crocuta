import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../design/motion.dart';
import '../design/spot.dart';
import '../providers.dart';
import '../screens/now_playing_screen.dart';
import 'artwork_hero.dart';
import 'spot_controls.dart';
import 'thumbnail.dart';
import 'track_tile.dart' show formatDuration;

/// The song playing above the navigation labels, on the phone.
///
/// No glass: in Macchia the chrome is solid black, and the color comes from
/// the blotchy cover and the play button, which is a blot of the song's
/// color. The gestures stay those of Apple Music: a tap or a swipe up opens
/// the player, sideways changes song.
class MiniPlayer extends ConsumerWidget {
  /// Whether the cover carries the flight tag towards the player. See
  /// [ArtworkHero]: there can be only one at a time.
  final bool hero;

  const MiniPlayer({super.key, this.hero = true});

  static const double height = 64;

  static void open(BuildContext context) {
    Navigator.of(
      context,
      rootNavigator: true,
    ).push(PlayerRoute<void>(builder: (_) => const NowPlayingScreen()));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Only the song's identity and the commands are watched: the position
    // changes several times a second and isn't needed here, except by the
    // progress thread, which watches it on its own.
    final track = ref.watch(playerProvider.select((s) => s.current));
    if (track == null) return const SizedBox.shrink();

    final isPlaying = ref.watch(playerProvider.select((s) => s.isPlaying));
    final isLoading = ref.watch(playerProvider.select((s) => s.isLoading));
    final player = ref.read(playerProvider.notifier);
    final colors = context.colors;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => MiniPlayer.open(context),
      onVerticalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) < -240) MiniPlayer.open(context);
      },
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v < -240) {
          player.next();
        } else if (v > 240) {
          player.previous();
        }
      },
      child: SizedBox(
        height: height,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
          child: Row(
            children: [
              ArtworkHero(
                url: track.thumbnailUrl,
                radius: AppRadius.xs,
                enabled: hero,
                child: SizedBox.square(
                  dimension: 46,
                  child: SpotThumbnail(url: track.thumbnailUrl, wobble: 0.7),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      track.author,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.bodySmall?.copyWith(
                        color: colors.accentMuted,
                      ),
                    ),
                  ],
                ),
              ),
              SpotPlayButton(
                playing: isPlaying,
                loading: isLoading,
                onPressed: player.toggle,
                size: 46,
              ),
              IconButton(
                icon: const Icon(Icons.fast_forward_rounded, size: 26),
                tooltip: 'Next',
                color: colors.textStrong,
                onPressed: player.next,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The progress thread above the mini player: thin, in the song's color,
/// edge to edge. And it can be dragged.
///
/// At rest it's just a thread. With the mouse over it thickens and grows a
/// small blot at its head; grabbed with a finger or the mouse it swells,
/// and above the point a drop of the song's color rises with the time
/// written inside, attached to the thread by a droplet, as if it were being
/// pulled out of the bar. Released, it seeks there and the drop retracts.
///
/// The box is taller than the thread ([height]) because a 2-point thread
/// can't be grabbed; the thread sits at the bottom, where it used to.
class MiniProgress extends ConsumerStatefulWidget {
  const MiniProgress({super.key});

  static const double height = 14;

  @override
  ConsumerState<MiniProgress> createState() => _MiniProgressState();
}

class _MiniProgressState extends ConsumerState<MiniProgress> {
  /// The fraction under the finger, while dragging.
  double? _drag;
  bool _hover = false;

  static const _drop = Size(66, 38);

  void _grab(double x, double width) {
    final f = (x / width).clamp(0.0, 1.0);
    if (_drag == null) HapticFeedback.selectionClick();
    setState(() => _drag = f);
  }

  void _release() {
    final f = _drag;
    if (f == null) return;
    final total = ref.read(playerProvider).duration.inMilliseconds;
    if (total > 0) {
      ref
          .read(playerProvider.notifier)
          .seek(Duration(milliseconds: (f * total).round()));
    }
    setState(() => _drag = null);
  }

  void _cancel() => setState(() => _drag = null);

  @override
  Widget build(BuildContext context) {
    final position = ref.watch(playerProvider.select((s) => s.position));
    final duration = ref.watch(playerProvider.select((s) => s.duration));
    // During a mix two songs play: there's no single point to seek.
    final mixing = ref.watch(playerProvider.select((s) => s.mixing));
    final total = duration.inMilliseconds;
    final live = total <= 0
        ? 0.0
        : (position.inMilliseconds / total).clamp(0.0, 1.0);
    final canSeek = total > 0 && !mixing;
    final dragging = _drag != null;
    final f = _drag ?? live;
    final accent = context.colors.accent;
    final thick = dragging ? 6.0 : (_hover && canSeek ? 4.0 : 2.0);

    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final x = f * w;
        return MouseRegion(
          cursor: canSeek ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: canSeek ? (d) => _grab(d.localPosition.dx, w) : null,
            onTapUp: canSeek ? (_) => _release() : null,
            onTapCancel: _cancel,
            onHorizontalDragStart: canSeek
                ? (d) => _grab(d.localPosition.dx, w)
                : null,
            onHorizontalDragUpdate: canSeek
                ? (d) => _grab(d.localPosition.dx, w)
                : null,
            onHorizontalDragEnd: canSeek ? (_) => _release() : null,
            onHorizontalDragCancel: _cancel,
            child: SizedBox(
              height: MiniProgress.height,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // The rest of the song: it appears only when the thread
                  // thickens, to show how far you can go.
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: AnimatedContainer(
                      duration: AppMotion.fast,
                      height: thick,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(
                          alpha: thick > 2 ? 0.12 : 0,
                        ),
                        borderRadius: BorderRadius.circular(thick),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    bottom: 0,
                    width: x,
                    child: AnimatedContainer(
                      duration: dragging ? Duration.zero : AppMotion.fast,
                      height: thick,
                      decoration: BoxDecoration(
                        color: accent,
                        borderRadius: BorderRadius.horizontal(
                          right: Radius.circular(thick),
                        ),
                      ),
                    ),
                  ),
                  // The head: a small blot where the song has reached.
                  Positioned(
                    left: x - 7,
                    bottom: thick / 2 - 7,
                    width: 14,
                    height: 14,
                    child: AnimatedScale(
                      scale: (_hover && canSeek) || dragging ? 1 : 0,
                      duration: AppMotion.fast,
                      curve: Curves.easeOutBack,
                      child: LiveSpotDot(color: accent, seed: 'seek-head'),
                    ),
                  ),
                  // The drop with the time, and the droplet that holds it to
                  // the thread. They grow from the thread upwards.
                  Positioned(
                    left: x - 4,
                    bottom: thick + 2,
                    width: 8,
                    height: 8,
                    child: AnimatedScale(
                      scale: dragging ? 1 : 0,
                      duration: AppMotion.fast,
                      curve: Curves.easeOutBack,
                      child: LiveSpotDot(color: accent, seed: 'seek-neck'),
                    ),
                  ),
                  Positioned(
                    left: (x - _drop.width / 2).clamp(
                      4.0,
                      math.max(4.0, w - _drop.width - 4),
                    ),
                    bottom: thick + 8,
                    width: _drop.width,
                    height: _drop.height,
                    child: IgnorePointer(
                      child: AnimatedScale(
                        scale: dragging ? 1 : 0,
                        alignment: Alignment.bottomCenter,
                        duration: const Duration(milliseconds: 260),
                        curve: dragging ? Curves.easeOutBack : Curves.easeIn,
                        child: TimeDrop(
                          text: formatDuration(
                            Duration(milliseconds: (f * total).round()),
                          ),
                          color: accent,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The drop with the time that rises while seeking a point in the song: here
/// above the thread, in the phone's bar above the cover.
class TimeDrop extends StatelessWidget {
  final String text;
  final Color color;

  const TimeDrop({super.key, required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return SpotMotionBuilder(
      builder: (context, t) => DecoratedBox(
        decoration: ShapeDecoration(
          color: color,
          shadows: const [
            BoxShadow(
              color: Color(0x66000000),
              blurRadius: 14,
              offset: Offset(0, 4),
            ),
          ],
          shape: SpotBorder(
            seed: 'seek-drop',
            wobble: 0.7,
            time: t == null ? null : t * 2.2,
            music: SpotMotion.musicOf(context),
          ),
        ),
        child: Center(
          child: Text(
            text,
            style: context.texts.titleMedium?.copyWith(
              color: AppColors.ink900,
              fontWeight: FontWeight.w800,
              fontFeatures: AppTypography.tabular,
            ),
          ),
        ),
      ),
    );
  }
}
