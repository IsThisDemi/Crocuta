import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../design/spot.dart';
import '../models/track.dart';
import '../providers.dart';
import 'thumbnail.dart';
import '../services/subject_lift.dart';
import 'lifted_subject.dart';

/// Macchia's play button: a solid blob in the track's colour.
///
/// The shape is always the same (the seed is fixed): it is a control, it
/// must be recognisable at a glance, not change with every song like the
/// covers.
class SpotPlayButton extends StatelessWidget {
  final bool playing;
  final bool loading;
  final VoidCallback? onPressed;
  final double size;

  const SpotPlayButton({
    super.key,
    required this.playing,
    this.loading = false,
    this.onPressed,
    this.size = 56,
  });

  static const _seed = 'crocuta-play';

  @override
  Widget build(BuildContext context) {
    // The play blob breathes like all the others.
    return SpotMotionBuilder(builder: _build);
  }

  Widget _build(BuildContext context, double? t) {
    final accent = context.colors.accent;
    final shape = SpotBorder(
      seed: _seed,
      wobble: 0.9,
      time: t == null ? null : t * 1.4,
      music: SpotMotion.musicOf(context),
    );
    return Semantics(
      button: true,
      label: playing ? 'Pause' : 'Play',
      child: Tooltip(
        message: playing ? 'Pause' : 'Play',
        child: SizedBox.square(
          dimension: size,
          child: Material(
            color: accent,
            shape: shape,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              customBorder: shape,
              onTap: loading ? null : onPressed,
              child: Center(
                child: loading
                    ? SizedBox.square(
                        dimension: size * 0.34,
                        child: const CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: AppColors.ink900,
                        ),
                      )
                    : Icon(
                        playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: size * 0.5,
                        color: AppColors.ink900,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A blob cover with "satellite" blobs around it: small blobs in the
/// cover's colours, as if splashed away from it.
///
/// The widget's box is the cover's; the satellites stick out past the edges
/// (the parent must leave them room, or accept that they get clipped).
/// Their positions are fixed in proportion and vary only a little with the
/// track, so the composition stays balanced.
class SpotCover extends ConsumerWidget {
  final String url;
  final double size;
  final bool hiRes;

  /// How many satellites, from 0 to 4.
  final int satellites;

  /// In place of the plain cover: the player puts the looping music video
  /// and the gestures here. It is clipped to a blob here.
  final Widget? child;

  /// Width over height: 1 for a cover, 16/9 for a music video. [size] is
  /// the height; the satellites sit around the right edge and at the
  /// bottom left as always, measured on the height.
  final double aspect;

  /// How far it departs from the circle (see [SpotBorder.wobble]). A video
  /// wants it rounder: the lobes would cut the image.
  final double wobble;

  /// Raised covers: the image whose subject is to be cut out, which comes
  /// out of the blob (see [LiftedSubject]), and how it is aligned inside
  /// (BoxFit.cover). Null: flat.
  final String? liftUrl;
  final Alignment liftAlignment;

  const SpotCover({
    super.key,
    required this.url,
    required this.size,
    this.hiRes = false,
    this.satellites = 4,
    this.child,
    this.aspect = 1,
    this.wobble = 1,
    this.liftUrl,
    this.liftAlignment = Alignment.center,
  });

  /// Centre and diameter of each satellite, in fractions of the side.
  static const _layout = [
    (dx: 1.08, dy: 0.10, d: 0.28),
    (dx: 1.14, dy: 0.40, d: 0.14),
    (dx: 1.04, dy: 0.60, d: 0.07),
    (dx: -0.07, dy: 0.90, d: 0.09),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = context.colors.accent;
    final swatches = url.isEmpty
        ? const <Color>[]
        : ref
              .watch(artworkPaletteProvider(url))
              .maybeWhen(
                data: (p) => p.swatches,
                orElse: () => const <Color>[],
              );
    Color colorFor(int i) {
      if (swatches.isEmpty) {
        return Color.lerp(accent, Colors.black, i * 0.18)!;
      }
      return swatches[i % swatches.length];
    }

    final jitter = (spotSeed(url) % 7 - 3) / 100;

    final width = size * aspect;
    // The subject is there (and raised covers are on).
    final lift = liftUrl;
    final lifted =
        lift != null && ref.watch(subjectProvider(lift)).valueOrNull != null;
    // With the raise the photo to hold still while the blob shrinks is
    // needed: the given one, or the cover itself.
    final content =
        child ??
        (lift == null
            ? null
            : Thumbnail(url: url, fit: BoxFit.cover, hiRes: hiRes));
    return Builder(
      builder: (context) => SizedBox(
        width: width,
        height: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            for (var i = 0; i < satellites.clamp(0, 4); i++)
              // The satellites float around their place, each with its own
              // loop (rhythm and phase from the seed), like drops floating
              // near the cover; and meanwhile they deform faster than it
              // does: small drops move more than large ones.
              Positioned(
                // Those on the right follow the right edge, the one at the
                // bottom left the left one.
                left:
                    (_layout[i].dx > 0.5 ? width - size : 0) +
                    size * (_layout[i].dx + jitter) -
                    size * _layout[i].d / 2,
                top: size * (_layout[i].dy - jitter) - size * _layout[i].d / 2,
                width: size * _layout[i].d,
                height: size * _layout[i].d,
                child: TweenAnimationBuilder<Color?>(
                  tween: ColorTween(end: colorFor(i)),
                  duration: AppMotion.slow,
                  builder: (_, c, _) => SpotMotionBuilder(
                    builder: (_, t) {
                      final rnd = SpotRandom(spotSeed('$url#orbit$i'));
                      final phase = rnd.nextDouble() * 2 * math.pi;
                      final speed = 0.35 + rnd.nextDouble() * 0.3;
                      final reach = size * (0.025 + _layout[i].d * 0.12);
                      final offset = t == null
                          ? Offset.zero
                          : Offset(
                              reach *
                                  (math.sin(t * speed + phase) -
                                      math.sin(phase)),
                              reach *
                                  (math.cos(t * speed * 0.8 + phase) -
                                      math.cos(phase)),
                            );
                      return Transform.translate(
                        offset: offset,
                        child: DecoratedBox(
                          decoration: ShapeDecoration(
                            color: c,
                            shape: SpotBorder(
                              seed: '$url#$i',
                              wobble: 0.8,
                              time: t == null ? null : t * (1.3 + i * 0.15),
                              music: SpotMotion.musicOf(context),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            Positioned.fill(
              child: content == null
                  ? SpotThumbnail(url: url, hiRes: hiRes, wobble: wobble)
                  : LayoutBuilder(
                      // With the raise the blob shrinks a little and the
                      // photo inside stays large and still: the subject,
                      // above at full size, comes out of the edge (the head
                      // past a lobe, the hands in front). It shrinks slowly
                      // when the subject arrives.
                      builder: (context, box) => TweenAnimationBuilder<double>(
                        tween: Tween(end: lifted ? 0.1 : 0.0),
                        duration: AppMotion.slow,
                        curve: Curves.easeOutCubic,
                        builder: (context, inset, _) => Padding(
                          padding: EdgeInsets.all(
                            math.min(box.maxWidth, box.maxHeight) * inset,
                          ),
                          child: Spot(
                            seed: url,
                            wobble: wobble,
                            rim: Colors.white.withValues(alpha: 0.08),
                            child: OverflowBox(
                              minWidth: box.maxWidth,
                              maxWidth: box.maxWidth,
                              minHeight: box.maxHeight,
                              maxHeight: box.maxHeight,
                              child: content,
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
            if (liftUrl case final lift?)
              Positioned.fill(
                child: LiftedSubject(url: lift, alignment: liftAlignment),
              ),
          ],
        ),
      ),
    );
  }
}

/// Play and shuffle for a collection of tracks: the play blob and, next to
/// it, "Shuffle" as a word. The same group on every page that is listened
/// to in full (album, playlist, charts).
class SpotPlayRow extends ConsumerWidget {
  final List<Track> tracks;
  final double size;

  const SpotPlayRow({super.key, required this.tracks, this.size = 64});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.read(playerProvider.notifier);
    final colors = context.colors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SpotPlayButton(
          playing: false,
          size: size,
          onPressed: tracks.isEmpty
              ? null
              : () {
                  player.setShuffle(false);
                  player.playTrack(tracks.first, queue: tracks);
                },
        ),
        const SizedBox(width: AppSpacing.md),
        TextButton.icon(
          onPressed: tracks.isEmpty
              ? null
              : () {
                  player.setShuffle(true);
                  final start = tracks[math.Random().nextInt(tracks.length)];
                  player.playTrack(start, queue: tracks);
                },
          style: TextButton.styleFrom(
            foregroundColor: colors.textStrong,
            textStyle: context.texts.titleMedium,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
          icon: Icon(Icons.shuffle_rounded, size: 22, color: colors.accent),
          label: const Text('Shuffle'),
        ),
      ],
    );
  }
}

/// A solid small blob of [color] that breathes while the music plays: the
/// mark next to the active section, in the den and in the phone's bar.
class LiveSpotDot extends ConsumerWidget {
  final Color color;
  final String seed;

  const LiveSpotDot({super.key, required this.color, this.seed = 'den-marker'});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SpotMotionBuilder(
      builder: (context, t) => DecoratedBox(
        decoration: ShapeDecoration(
          color: color,
          shape: SpotBorder(
            seed: seed,
            time: t == null ? null : t * 1.8,
            music: SpotMotion.musicOf(context),
          ),
        ),
      ),
    );
  }
}
