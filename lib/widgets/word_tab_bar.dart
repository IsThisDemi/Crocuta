import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../design/spot.dart';
import '../providers.dart';
import 'artwork_hero.dart';
import 'crocuta_mark.dart';
import 'den_rail.dart';
import 'mini_player.dart';
import 'spot_controls.dart';
import 'thumbnail.dart';
import 'track_tile.dart' show formatDuration;

/// The phone's navigation: the track being played and the sections are a
/// single thing.
///
/// In the centre the track's cover, as a blob, with the play attached and
/// the progress as a ring that follows its edge; around it the four
/// sections as satellite blobs, the same ones that splash out of the
/// cover in the player. The section you are in is the big satellite, full
/// of the track's colour; the others are dark blobs.
///
/// - Tapping a satellite makes it swell, the other deflates and the whole
///   ring wobbles around the cover, as if the impact had made it turn.
/// - Sliding the finger from one bubble to another swells the one under the
///   finger (with a little knock); on release, that one opens.
/// - Holding the cover and dragging sideways seeks within the track:
///   the ring thickens and the drop with the time rises above.
///
/// The bottom is not a band: it is a black halo around the ring, and at the
/// sides the list can be seen passing underneath.
class WordTabBar extends ConsumerWidget {
  /// The ring: cover and satellites.
  static const double orbitHeight = 88;

  /// Title and performers above the ring.
  static const double titleHeight = 34;

  /// How far the halo rises above the title.
  static const double fade = 10;

  final List<DenDestination> destinations;
  final int selected;
  final ValueChanged<int> onSelected;

  const WordTabBar({
    super.key,
    required this.destinations,
    required this.selected,
    required this.onSelected,
  });

  /// The bar's height without the safe area and without the halo.
  static double heightFor({required bool hasTrack}) =>
      orbitHeight + (hasTrack ? titleHeight : 0);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasTrack = ref.watch(playerProvider.select((s) => s.current != null));
    final bottom = MediaQuery.paddingOf(context).bottom;

    return CustomPaint(
      painter: const _Shade(),
      child: Padding(
        padding: EdgeInsets.only(top: fade, bottom: bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasTrack) const _TitleLine(),
            SizedBox(
              height: orbitHeight,
              child: _Orbit(
                labels: [for (final d in destinations) d.label],
                selected: selected,
                onSelected: onSelected,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The halo behind the ring: solid black in the centre, opening out towards
/// the sides and upwards. An ellipse and not a band, so at the sides of the
/// ring the page stays visible; at the bottom a light veil from edge to
/// edge, so the rows do not touch the system indicator.
class _Shade extends CustomPainter {
  const _Shade();

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height * 0.6);
    final rx = size.width * 0.66;
    final ry = size.height * 0.78;
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.scale(rx / ry, 1);
    canvas.drawCircle(
      Offset.zero,
      ry,
      Paint()
        ..shader = const RadialGradient(
          colors: [
            Color(0xFC000000),
            Color(0xF5000000),
            Color(0xC7000000),
            Color(0x00000000),
          ],
          stops: [0, 0.7, 0.88, 1],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: ry)),
    );
    canvas.restore();
    final floor = Rect.fromLTRB(0, size.height - 48, size.width, size.height);
    canvas.drawRect(
      floor,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x00000000), Color(0x8C000000)],
        ).createShader(floor),
    );
  }

  @override
  bool shouldRepaint(_Shade old) => false;
}

class _TitleLine extends ConsumerWidget {
  const _TitleLine();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(playerProvider.select((s) => s.current));
    if (track == null) return const SizedBox.shrink();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => MiniPlayer.open(context),
      child: SizedBox(
        height: WordTabBar.titleHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.texts.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                track.author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.texts.bodySmall?.copyWith(
                  fontSize: 11.5,
                  height: 1.2,
                  color: context.colors.accentMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// How far the play sticks out of the cover, at the bottom right.
const double _playOut = 10;

/// The space between the cover and its progress ring.
const double _ringGap = 4;

/// Where each satellite sits, relative to the centre of the cover, on a
/// 430-wide phone: two at the top, two at the bottom and wider, like the
/// cover's ring in the player.
const _slots = [
  Offset(-150, 12), // Home
  Offset(-86, -14), // Search
  Offset(86, -14), // Library
  Offset(150, 12), // Queue
];

class _Orbit extends ConsumerStatefulWidget {
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;

  const _Orbit({
    required this.labels,
    required this.selected,
    required this.onSelected,
  });

  @override
  ConsumerState<_Orbit> createState() => _OrbitState();
}

class _OrbitState extends ConsumerState<_Orbit> with TickerProviderStateMixin {
  /// The passage from one bubble to another: the old one snaps and
  /// deflates, the colour flies to the new one like a trail of drops in an arc
  /// above the cover, the new one swells like jelly and the others
  /// are pushed away by the impact, and come back.
  late final _impact = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
    value: 1,
  );

  /// From which bubble to which the colour is passing (or has passed).
  late int _from = widget.selected;
  late int _to = widget.selected;

  /// The satellite under the finger, while sliding from one bubble to another.
  int? _hover;

  /// Where the satellites are in this frame, to know which one the
  /// finger touches.
  List<Offset> _centers = const [];

  /// The fraction of the track while seeking by holding the cover, and
  /// where it started from.
  double? _scrub;
  double _scrubFrom = 0;

  static const _cover = 62.0;

  /// The lens: the pointer (mouse over, or finger held down) and how much it
  /// is lit. Bubbles near the pointer grow, like the Dock's icons;
  /// moving away they go small again.
  Offset? _pointer;
  late final _lens = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );

  /// How much the lens magnifies a point at [at]: 1 far away, up to
  /// 1 + [gain] under the pointer.
  double _zoomAt(Offset at, {double gain = 0.55}) {
    final p = _pointer;
    if (p == null || _lens.value == 0) return 1;
    final d2 = (at - p).distanceSquared;
    return 1 + gain * _lens.value * math.exp(-d2 / (2 * 62 * 62));
  }

  void _point(Offset? at) {
    if (at != null) {
      _pointer = at;
      _lens.forward();
    } else {
      _lens.reverse();
    }
    setState(() {});
  }

  @override
  void didUpdateWidget(_Orbit old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected) _light(widget.selected);
  }

  /// Lights the bubble [to]: the passage starts from the one lit now.
  void _light(int to) {
    if (to == _to) return;
    _from = _to;
    _to = to;
    if (MediaQuery.disableAnimationsOf(context)) {
      _impact.value = 1;
    } else {
      _impact.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _impact.dispose();
    _lens.dispose();
    super.dispose();
  }

  // --- sliding from one bubble to another --------------------------------

  void _slide(Offset at) {
    int? best;
    var bestD = double.infinity;
    for (var i = 0; i < _centers.length; i++) {
      // Normalized distance on the satellite's ellipse, with a bit of
      // margin: the finger covers more than the tip.
      final d = at - _centers[i];
      const rx = _Satellite.big * _Satellite.aspect + 16;
      const ry = _Satellite.big + 16;
      final n = math.sqrt(
        (d.dx / rx) * (d.dx / rx) + (d.dy / ry) * (d.dy / ry),
      );
      if (n < 1 && n < bestD) {
        best = i;
        bestD = n;
      }
    }
    if (best != null && best != _hover) {
      HapticFeedback.selectionClick();
      _hover = best;
      _light(best);
    }
  }

  void _slideEnd() {
    final pick = _hover;
    _hover = null;
    if (pick != null && pick != widget.selected) {
      widget.onSelected(pick);
    } else {
      _light(widget.selected);
    }
  }

  // --- seeking in the track by holding the cover -------------------------

  bool get _canScrub {
    final s = ref.read(playerProvider);
    return s.duration > Duration.zero && !s.mixing;
  }

  void _scrubStart() {
    if (!_canScrub) return;
    final s = ref.read(playerProvider);
    _scrubFrom = (s.position.inMilliseconds / s.duration.inMilliseconds).clamp(
      0.0,
      1.0,
    );
    HapticFeedback.mediumImpact();
    setState(() => _scrub = _scrubFrom);
  }

  void _scrubMove(double dx, double width) {
    if (_scrub == null) return;
    // Three quarters of the width cover the whole track: fine enough to
    // find a chorus, short enough not to leave the screen.
    setState(() => _scrub = (_scrubFrom + dx / (width * 0.75)).clamp(0.0, 1.0));
  }

  void _scrubEnd() {
    final f = _scrub;
    if (f == null) return;
    final total = ref.read(playerProvider).duration.inMilliseconds;
    ref
        .read(playerProvider.notifier)
        .seek(Duration(milliseconds: (f * total).round()));
    setState(() => _scrub = null);
  }

  @override
  Widget build(BuildContext context) {
    final track = ref.watch(playerProvider.select((s) => s.current));
    final isPlaying = ref.watch(playerProvider.select((s) => s.isPlaying));
    final isLoading = ref.watch(playerProvider.select((s) => s.isLoading));
    final player = ref.read(playerProvider.notifier);
    final accent = context.colors.accent;

    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final scale = (w / 430).clamp(0.8, 1.15);
        final center = Offset(w / 2, box.maxHeight / 2);
        const cover = _cover;

        Widget core;
        if (track == null) {
          core = SizedBox.square(
            dimension: cover,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: AppColors.ink700,
                shape: SpotBorder(seed: 'orbit-core'),
              ),
              child: const Center(child: CrocutaMark(size: 30)),
            ),
          );
        } else {
          core = GestureDetector(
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
            onLongPressStart: (_) => _scrubStart(),
            onLongPressMoveUpdate: (d) => _scrubMove(d.offsetFromOrigin.dx, w),
            onLongPressEnd: (_) => _scrubEnd(),
            onLongPressCancel: () => setState(() => _scrub = null),
            // The box includes ring and play, which stick out: outside the
            // box they would not receive touches.
            child: SizedBox.square(
              dimension: cover + _ringGap * 2 + _playOut,
              child: Stack(
                children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    width: cover + _ringGap * 2,
                    height: cover + _ringGap * 2,
                    child: _Ring(seed: track.thumbnailUrl, scrub: _scrub),
                  ),
                  Positioned(
                    left: _ringGap,
                    top: _ringGap,
                    width: cover,
                    height: cover,
                    child: ArtworkHero(
                      url: track.thumbnailUrl,
                      radius: AppRadius.xs,
                      child: SpotThumbnail(url: track.thumbnailUrl),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: SpotPlayButton(
                      playing: isPlaying,
                      loading: isLoading,
                      onPressed: player.toggle,
                      size: 30,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return AnimatedBuilder(
          animation: Listenable.merge([_impact, _lens]),
          builder: (context, _) {
            final t = _impact.value;
            _centers = [
              for (var i = 0; i < widget.labels.length; i++)
                center + _slots[i % _slots.length] * scale,
            ];
            final total = ref.read(playerProvider).duration;
            final moving = _from != _to && t < 1;
            final a = _centers[_from];
            final b = _centers[_to];

            // The trail: five drops that leave one after another from the old
            // bubble and fly in an arc above the cover to the new one,
            // swelling halfway and shrinking on arrival.
            final arcTop = math.min(math.min(a.dy, b.dy), center.dy) - 40;
            final control = Offset((a.dx + b.dx) / 2, arcTop);
            final trail = <(Offset, double)>[
              if (moving)
                for (var k = 0; k < 5; k++)
                  if (((t - k * 0.045) / 0.4) case final tk
                      when tk > 0 && tk < 1)
                    (
                      _bezier(
                        a,
                        control,
                        b,
                        Curves.easeInOutCubic.transform(tk),
                      ),
                      (11.5 - k * 1.6) * math.sqrt(math.sin(math.pi * tk)),
                    ),
            ];

            // The cover jolts when the trail passes over it.
            final over = ((t - 0.08) / 0.34).clamp(0.0, 1.0);
            final coverKick = moving ? 0.06 * math.sin(math.pi * over) : 0.0;

            return MouseRegion(
              onHover: (e) => _point(e.localPosition),
              onExit: (_) => _point(null),
              child: Listener(
                // With the finger the lens lights up when held down, and
                // follows it.
                onPointerDown: (e) {
                  if (e.kind != PointerDeviceKind.mouse)
                    _point(e.localPosition);
                },
                onPointerMove: (e) {
                  if (e.kind != PointerDeviceKind.mouse)
                    _point(e.localPosition);
                },
                onPointerUp: (e) {
                  if (e.kind != PointerDeviceKind.mouse) _point(null);
                },
                onPointerCancel: (e) {
                  if (e.kind != PointerDeviceKind.mouse) _point(null);
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onPanStart: (d) => _slide(d.localPosition),
                  onPanUpdate: (d) => _slide(d.localPosition),
                  onPanEnd: (_) => _slideEnd(),
                  onPanCancel: () {
                    _hover = null;
                    _light(widget.selected);
                  },
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      for (var i = 0; i < widget.labels.length; i++)
                        _placed(i, _centers[i], t, moving),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: SpotMotionBuilder(
                            builder: (context, clock) => CustomPaint(
                              painter: _TrailPainter(
                                trail,
                                accent,
                                clock,
                                SpotMotion.musicOf(context),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: center.dx - cover / 2 - _ringGap,
                        top: center.dy - cover / 2 - _ringGap,
                        child: Transform.scale(
                          scale: (1 + coverKick) * _zoomAt(center, gain: 0.35),
                          // From the centre of the cover, not of the box with
                          // the play that sticks out.
                          origin: Offset(-(_playOut) / 2, -(_playOut) / 2),
                          child: core,
                        ),
                      ),
                      // The drop with the time, above the cover, while seeking.
                      Positioned(
                        left: center.dx - 33,
                        top: center.dy - cover / 2 - _ringGap - 46,
                        width: 66,
                        height: 38,
                        child: IgnorePointer(
                          child: AnimatedScale(
                            scale: _scrub != null ? 1 : 0,
                            alignment: Alignment.bottomCenter,
                            duration: const Duration(milliseconds: 260),
                            curve: _scrub != null
                                ? Curves.easeOutBack
                                : Curves.easeIn,
                            child: TimeDrop(
                              text: formatDuration(total * (_scrub ?? 0)),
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
      },
    );
  }

  static Offset _bezier(Offset p0, Offset p1, Offset p2, double t) =>
      p0 * ((1 - t) * (1 - t)) + p1 * (2 * (1 - t) * t) + p2 * (t * t);

  Widget _placed(int i, Offset at, double t, bool moving) {
    // How lit it is, and how it deforms, in this frame.
    var on = i == _to ? 1.0 : 0.0;
    var sx = 1.0, sy = 1.0;
    var push = Offset.zero;
    if (moving) {
      if (i == _from) {
        // It snaps: it widens for a moment and deflates, while the colour
        // goes away.
        final u = (t / 0.32).clamp(0.0, 1.0);
        on = 1 - Curves.easeInCubic.transform(u);
        final pop = math.sin(math.pi * u);
        sx = 1 + 0.16 * pop;
        sy = 1 - 0.12 * pop;
      } else if (i == _to) {
        // The jelly: the colour arrives, swells and wobbles, squashed
        // and stretched, until it settles.
        final u = ((t - 0.34) / 0.66).clamp(0.0, 1.0);
        on = Curves.easeOutCubic.transform((u * 2.4).clamp(0.0, 1.0));
        final jelly = 0.2 * math.sin(u * math.pi * 3.4) * math.pow(1 - u, 1.6);
        sx = 1 + jelly;
        sy = 1 - jelly * 0.9;
      }
      if (i != _to) {
        // The impact on arrival pushes the others away, the near ones first.
        final away = _centers[i] - _centers[_to];
        final d = away.distance;
        final delay = 0.36 + d / 2400;
        final u = ((t - delay) / 0.6).clamp(0.0, 1.0);
        if (d > 0) {
          push = away / d * (10 * math.sin(u * math.pi * 2) * (1 - u));
        }
      }
    }

    // The box is the big satellite's: so growing it does not
    // move, and the drops have room around.
    const box = Size(
      _Satellite.big * _Satellite.aspect * 2 + 8,
      _Satellite.big * 2,
    );
    final zoom = _zoomAt(at);
    return Positioned(
      left: at.dx + push.dx - box.width / 2,
      top: at.dy + push.dy - box.height / 2,
      width: box.width,
      height: box.height,
      child: Transform(
        alignment: Alignment.center,
        transform: Matrix4.diagonal3Values(sx * zoom, sy * zoom, 1),
        child: _Satellite(
          label: widget.labels[i],
          on: on,
          selected: i == widget.selected,
          // The drops splash outwards for the satellites at the top; for
          // those at the bottom, which already sit on the screen edge,
          // inwards.
          outward: () {
            final slot = _slots[i % _slots.length];
            final side = slot.dx < 0 ? -1.0 : 1.0;
            return slot.dy < 0 ? side : -side;
          }(),
          onTap: () => widget.onSelected(i),
        ),
      ),
    );
  }
}

/// The trail of drops between one bubble and another.
class _TrailPainter extends CustomPainter {
  final List<(Offset, double)> drops;
  final Color color;
  final double? time;
  final SpotMusic music;

  _TrailPainter(this.drops, this.color, this.time, this.music);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    var k = 0;
    for (final (at, r) in drops) {
      if (r <= 0.3) continue;
      canvas.drawPath(
        spotPath(
          swollenRect(Rect.fromCircle(center: at, radius: r), music.pulse),
          'trail-${k++}',
          wobble: 0.7,
          time: time == null ? null : time! * 3,
          music: music,
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_TrailPainter old) => true;
}

/// The track's progress: a ring that follows the cover's edge,
/// of the same shape and moved by the same clock, just wider.
/// While seeking it thickens.
class _Ring extends ConsumerWidget {
  final String seed;
  final double? scrub;

  const _Ring({required this.seed, required this.scrub});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final position = ref.watch(playerProvider.select((s) => s.position));
    final duration = ref.watch(playerProvider.select((s) => s.duration));
    final total = duration.inMilliseconds;
    final live = total <= 0
        ? 0.0
        : (position.inMilliseconds / total).clamp(0.0, 1.0);
    final accent = context.colors.accent;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: scrub != null ? 5 : 2.5),
      duration: const Duration(milliseconds: 200),
      builder: (context, width, _) => SpotMotionBuilder(
        builder: (context, t) => CustomPaint(
          painter: _RingPainter(
            seed: seed,
            fraction: scrub ?? live,
            time: t,
            music: SpotMotion.musicOf(context),
            width: width,
            color: accent,
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final String seed;
  final double fraction;
  final double? time;
  final SpotMusic music;
  final double width;
  final Color color;

  _RingPainter({
    required this.seed,
    required this.fraction,
    required this.time,
    this.music = silentMusic,
    required this.width,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final path = spotPath(
      swollenRect((Offset.zero & size).deflate(width / 2), music.pulse),
      seed,
      time: time,
      music: music,
    );
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(path, stroke..color = Colors.white.withValues(alpha: 0.1));
    final metric = path.computeMetrics().firstOrNull;
    if (metric == null || fraction <= 0) return;
    canvas.drawPath(
      metric.extractPath(0, metric.length * fraction),
      stroke..color = color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.fraction != fraction ||
      old.time != time ||
      old.music != music ||
      old.width != width ||
      old.color != color ||
      old.seed != seed;
}

class _Satellite extends StatelessWidget {
  /// The vertical radius of the lit satellite and of the unlit ones.
  static const double big = 27;
  static const double small = 20;

  /// How much wider they are than tall: the words have to fit.
  static const double aspect = 1.45;

  final String label;

  /// How lit it is, from 0 to 1: size, colour, text and drops.
  final double on;
  final bool selected;
  final double outward;
  final VoidCallback onTap;

  const _Satellite({
    required this.label,
    required this.on,
    required this.selected,
    required this.outward,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final accent = colors.accent;
    // Unlit ones are not grey: a black just tinted with the track's colour.
    final dark = Color.lerp(AppColors.ink700, accent, 0.14)!;
    final v = on.clamp(0.0, 1.0);
    final ry = lerpDouble(small, big, v)!;
    final rx = ry * aspect;

    return SpotMotionBuilder(
      builder: (context, t) {
        // Each satellite floats on its own around its place.
        final rnd = SpotRandom(spotSeed('orbit-$label'));
        final phase = rnd.nextDouble() * 2 * math.pi;
        final speed = 0.4 + rnd.nextDouble() * 0.3;
        final float = t == null
            ? Offset.zero
            : Offset(
                3 * (math.sin(t * speed + phase) - math.sin(phase)),
                3 * (math.cos(t * speed * 0.8 + phase) - math.cos(phase)),
              );
        return Transform.translate(
          offset: float,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              // The drops around the lit satellite.
              for (final (dx, dy, r, seed) in [
                (0.95, -0.95, 5.0, 'a'),
                (1.22, -0.25, 3.5, 'b'),
              ])
                Transform.translate(
                  offset: Offset(outward * dx * rx, dy * ry),
                  child: Transform.scale(
                    scale: v,
                    child: SizedBox.square(
                      dimension: r * 2,
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: accent,
                          shape: SpotBorder(
                            seed: 'orbit-drop-$label-$seed',
                            time: t == null ? null : t * 2,
                            music: SpotMotion.musicOf(context),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              Semantics(
                button: true,
                selected: selected,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTap,
                  child: SizedBox(
                    width: rx * 2,
                    height: ry * 2,
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        color: Color.lerp(dark, accent, v),
                        shape: SpotBorder(
                          seed: 'orbit-$label',
                          wobble: 0.85,
                          time: t == null ? null : t * 1.4,
                          music: SpotMotion.musicOf(context),
                        ),
                      ),
                      child: Center(
                        child: Text(
                          label,
                          maxLines: 1,
                          style: context.texts.titleLarge!.copyWith(
                            fontSize: lerpDouble(12, 14.5, v),
                            fontWeight: v > 0.5
                                ? FontWeight.w800
                                : FontWeight.w700,
                            height: 1,
                            color: Color.lerp(
                              colors.accentMuted,
                              AppColors.ink900,
                              v,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
