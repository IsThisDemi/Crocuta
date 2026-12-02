import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// The music being played at an instant, for the blobs that move with
/// it (see services/beat_pulse.dart, which computes it). All three 0-1:
/// [pulse] the kick and bass hits, [snap] those of snare and
/// hi-hat, [energy] how full the stretch is.
typedef SpotMusic = ({double pulse, double snap, double energy});

const SpotMusic silentMusic = (pulse: 0, snap: 0, energy: 0);

/// By how much a blob grows on a bass hit [pulse]: up to a
/// thirteenth, like a kick pushing the speaker cone.
double spotSwell(double pulse) => 1 + 0.075 * pulse.clamp(0.0, 2.0);

/// [rect] grown around its centre for the hit [pulse].
Rect swollenRect(Rect rect, double pulse) {
  final k = spotSwell(pulse);
  if (k == 1) return rect;
  return Rect.fromCenter(
    center: rect.center,
    width: rect.width * k,
    height: rect.height * k,
  );
}

/// The blob: Macchia's shape, cut out of the hyena's coat.
///
/// Each cover is an irregular blob instead of a rounded
/// square, and the shape depends on the [seed] — the cover's address,
/// the track id — so the same track has the same blob wherever it
/// appears: in the list, in the player, in the bar. It becomes a fingerprint.
///
/// It is an [OutlinedBorder] and not just a clipper because it is also
/// needed as the shape of solid surfaces — the play button is a blob in the
/// track's colour — and a border can be put in a [ShapeDecoration], in a
/// [Material], in a [ShapeBorderClipper] alike.
class SpotBorder extends OutlinedBorder {
  /// Where the shape comes from. Two blobs with the same seed are equal.
  final String seed;

  /// How far it departs from the circle: 0 is a circle, 1 a bold
  /// blob. Small blobs (list rows) sit rounder:
  /// at 40px a very irregular shape reads as a drawing mistake.
  final double wobble;

  /// The instant, in seconds, for a living blob (see [spotPath]). Without it,
  /// the shape is still.
  final double? time;

  /// The music being played (see [SpotMotion.musicOf]): it only counts for a
  /// living blob.
  final SpotMusic music;

  /// Whether it grows on bass hits. A solid surface does, past the sides
  /// of its box; the outline around a cover does not, because the
  /// cover already grows all together (see [Spot]).
  final bool swell;

  const SpotBorder({
    required this.seed,
    this.wobble = 1,
    this.time,
    this.music = silentMusic,
    this.swell = true,
    super.side,
  });

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => spotPath(
    swell ? swollenRect(rect, music.pulse) : rect,
    seed,
    wobble: wobble,
    time: time,
    music: music,
  );

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect.deflate(side.strokeInset));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none || side.width == 0) return;
    canvas.drawPath(
      getOuterPath(rect.deflate(side.strokeInset / 2)),
      side.toPaint(),
    );
  }

  @override
  SpotBorder copyWith({
    BorderSide? side,
    String? seed,
    double? wobble,
    double? time,
    SpotMusic? music,
    bool? swell,
  }) => SpotBorder(
    seed: seed ?? this.seed,
    wobble: wobble ?? this.wobble,
    time: time ?? this.time,
    music: music ?? this.music,
    swell: swell ?? this.swell,
    side: side ?? this.side,
  );

  @override
  ShapeBorder scale(double t) => copyWith(side: side.scale(t));

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) {
    if (a is SpotBorder && a.seed == seed) {
      return copyWith(
        side: BorderSide.lerp(a.side, side, t),
        wobble: lerpDouble(a.wobble, wobble, t),
      );
    }
    return super.lerpFrom(a, t);
  }

  @override
  bool operator ==(Object other) =>
      other is SpotBorder &&
      other.seed == seed &&
      other.wobble == wobble &&
      other.time == time &&
      other.music == music &&
      other.swell == swell &&
      other.side == side;

  @override
  int get hashCode => Object.hash(seed, wobble, time, music, swell, side);
}

/// 32-bit FNV-1a: the same number for the same string on every
/// platform and at every launch, which [String.hashCode] does not promise.
int spotSeed(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h;
}

/// A small pseudo-random generator (mulberry32), written by hand
/// instead of [math.Random]: the same algorithm is in Swift in the Mac's
/// mini player (MiniPlayerView.swift, `SpotShape`), and only this way does
/// the cover have the same blob inside and outside the app. Dart's
/// generator is not documented and could not be reproduced identically.
class SpotRandom {
  int _a;

  SpotRandom(int seed) : _a = seed & 0xffffffff;

  static int _imul(int a, int b) => (a * b) & 0xffffffff;

  /// A number in [0, 1).
  double nextDouble() {
    _a = (_a + 0x6D2B79F5) & 0xffffffff;
    var t = _a;
    t = _imul(t ^ (t >> 15), t | 1);
    t ^= (t + _imul(t ^ (t >> 7), t | 61)) & 0xffffffff;
    t &= 0xffffffff;
    return ((t ^ (t >> 14)) & 0xffffffff) / 4294967296.0;
  }

  /// An integer in [0, max).
  int nextInt(int max) => (nextDouble() * max).floor();
}

/// The outline of a blob inside [rect].
///
/// Six to eight points around the centre, at slightly offset distances and
/// angles, joined by a closed curve (Catmull-Rom converted to Bezier). Then
/// the shape is stretched until it touches the four sides of [rect]: a blob
/// that randomly leaves the corners empty would make covers look
/// different sizes even when they are not.
///
/// With [time] the blob is alive: each point sways around its place,
/// with its own rhythm and phase (taken from the same seed), like a liquid
/// breathing. At [time] zero the shape is exactly the still one: the
/// oscillations start from zero, so a cover that starts
/// moving does not jump. The same computation is in Swift
/// (MiniPlayerView.swift).
///
/// With [music] it moves with the music being played, like a visualizer:
/// at every bass hit some lobes swell and others give way, at every
/// snare hit still others, each as much as the seed says; and the fuller
/// the stretch, the wider the breathing. The shape is still stretched
/// to the sides of [rect]: growing on hits is up to whoever draws it
/// ([spotSwell]). In silence the shape is the one without music.
Path spotPath(
  Rect rect,
  String seed, {
  double wobble = 1,
  double? time,
  SpotMusic music = silentMusic,
}) {
  final rnd = SpotRandom(spotSeed(seed));
  final n = 6 + rnd.nextInt(3);
  final step = 2 * math.pi / n;
  final start = rnd.nextDouble() * step;
  final w = wobble.clamp(0.0, 1.0);

  final angles = <double>[];
  final radii = <double>[];
  for (var i = 0; i < n; i++) {
    angles.add(start + i * step + (rnd.nextDouble() - 0.5) * step * 0.45 * w);
    radii.add(1 - rnd.nextDouble() * 0.24 * w);
  }
  if (time != null) {
    // Phases and rhythms are drawn after the shape, so the still shape stays
    // what it always was. Small amplitudes: it must breathe, not deform.
    final amp = math.max(w, 0.5);
    // A full stretch breathes up to two and a half times wider.
    final breath = amp * (1 + 1.5 * music.energy.clamp(0.0, 2.0));
    for (var i = 0; i < n; i++) {
      final phase = rnd.nextDouble() * 2 * math.pi;
      final freq = 0.55 + rnd.nextDouble() * 0.5;
      double wave(double f, double ph) =>
          math.sin(time * f + ph) - math.sin(ph);
      radii[i] *= 1 + 0.065 * breath * wave(freq, phase);
      angles[i] += 0.09 * breath * wave(freq * 0.73, phase * 1.7);
    }
    // The hits too come after, for the same reason. They are always drawn,
    // music or not, so every blob always bounces the same way: the bass
    // pushes certain lobes, the snare others.
    // Up to 2: the Settings slider doubles the effect.
    final bass = music.pulse.clamp(0.0, 2.0);
    final snap = music.snap.clamp(0.0, 2.0);
    for (var i = 0; i < n; i++) {
      final kick = rnd.nextDouble() * 2 - 0.7;
      final tick = rnd.nextDouble() * 2 - 1;
      if (bass == 0 && snap == 0) continue;
      radii[i] *= 1 + amp * (0.16 * bass * kick + 0.09 * snap * tick);
      angles[i] += amp * (0.05 * bass * kick + 0.06 * snap * tick);
    }
  }
  final pts = [
    for (var i = 0; i < n; i++)
      Offset(math.cos(angles[i]) * radii[i], math.sin(angles[i]) * radii[i]),
  ];

  // Closed Catmull-Rom: each stretch from p1 to p2 uses the neighbours p0 and
  // p3 for the tangents, so the curve passes through all the points without
  // corners.
  final path = Path()..moveTo(pts[0].dx, pts[0].dy);
  for (var i = 0; i < n; i++) {
    final p0 = pts[(i - 1 + n) % n];
    final p1 = pts[i];
    final p2 = pts[(i + 1) % n];
    final p3 = pts[(i + 2) % n];
    final c1 = p1 + (p2 - p0) / 6;
    final c2 = p2 - (p3 - p1) / 6;
    path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p2.dx, p2.dy);
  }
  path.close();

  final b = path.getBounds();
  if (b.width == 0 || b.height == 0) return Path()..addOval(rect);
  final m = Matrix4.identity()
    ..translateByDouble(rect.left, rect.top, 0, 1)
    ..scaleByDouble(rect.width / b.width, rect.height / b.height, 1, 1)
    ..translateByDouble(-b.left, -b.top, 0, 1);
  return path.transform(m.storage);
}

/// Clips [child] to a blob.
class Spot extends StatelessWidget {
  final String seed;
  final double wobble;
  final Widget child;

  /// An outline around the blob, for dark covers: on black their
  /// edge disappears and the shape — which is the whole point — can no
  /// longer be read.
  final Color? rim;

  /// The outline's thickness, normally thin.
  final double rimWidth;

  /// The blob's clock. Normally the app's ([SpotMotion]):
  /// all the blobs breathe together. The clip is redone at every step
  /// without rebuilding [child].
  final ValueListenable<double>? time;

  /// Still even if the app's clock runs: for the cover's flight
  /// between mini player and player, which lasts a moment.
  final bool still;

  const Spot({
    super.key,
    required this.seed,
    required this.child,
    this.wobble = 1,
    this.rim,
    this.rimWidth = 1.2,
    this.time,
    this.still = false,
  });

  @override
  Widget build(BuildContext context) {
    final time = still ? null : (this.time ?? SpotMotion.of(context));
    // The beat only with the app's clock: a blob with its own
    // clock (the flight, the sheets) does not know where the music is.
    final music = still || this.time != null
        ? null
        : SpotMotion.musicListenableOf(context);
    Widget spot = ClipPath(
      clipper: _SpotClipper(seed, wobble, time, music),
      child: child,
    );
    if (rim != null) {
      spot = CustomPaint(
        foregroundPainter: _RimPainter(
          SpotBorder(
            seed: seed,
            wobble: wobble,
            swell: false,
            side: BorderSide(color: rim!, width: rimWidth),
          ),
          time,
          music,
        ),
        child: spot,
      );
    }
    if (music == null) return spot;
    // On bass hits the whole cover grows, image included: the
    // clip alone cannot go outside its image.
    return _Swell(music: music, child: spot);
  }
}

/// Makes [child] grow around its centre on bass hits, without
/// rebuilding it: only the transform it is painted with changes.
class _Swell extends SingleChildRenderObjectWidget {
  final ValueListenable<SpotMusic> music;

  const _Swell({required this.music, super.child});

  @override
  _RenderSwell createRenderObject(BuildContext context) => _RenderSwell(music);

  @override
  void updateRenderObject(BuildContext context, _RenderSwell r) =>
      r.music = music;
}

class _RenderSwell extends RenderProxyBox {
  _RenderSwell(this._music);

  ValueListenable<SpotMusic> _music;
  set music(ValueListenable<SpotMusic> v) {
    if (v == _music) return;
    if (attached) {
      _music.removeListener(markNeedsPaint);
      v.addListener(markNeedsPaint);
    }
    _music = v;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _music.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _music.removeListener(markNeedsPaint);
    super.detach();
  }

  Matrix4 get _transform {
    final k = spotSwell(_music.value.pulse);
    final c = size.center(Offset.zero);
    return Matrix4.identity()
      ..translateByDouble(c.dx, c.dy, 0, 1)
      ..scaleByDouble(k, k, 1, 1)
      ..translateByDouble(-c.dx, -c.dy, 0, 1);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    final k = spotSwell(_music.value.pulse);
    if (k == 1) {
      layer = null;
      context.paintChild(child!, offset);
      return;
    }
    layer = context.pushTransform(
      needsCompositing,
      offset,
      _transform,
      super.paint,
      oldLayer: layer is TransformLayer ? layer as TransformLayer : null,
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.multiply(_transform);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintTransform(
        transform: _transform,
        position: position,
        hitTest: (r, p) => super.hitTestChildren(r, position: p),
      );
}

class _SpotClipper extends CustomClipper<Path> {
  final String seed;
  final double wobble;
  final ValueListenable<double>? time;
  final ValueListenable<SpotMusic>? music;

  // The clock is enough: the music changes in the same step.
  _SpotClipper(this.seed, this.wobble, this.time, this.music)
    : super(reclip: time);

  @override
  Path getClip(Size size) => spotPath(
    Offset.zero & size,
    seed,
    wobble: wobble,
    time: time?.value,
    music: music?.value ?? silentMusic,
  );

  @override
  bool shouldReclip(_SpotClipper old) =>
      old.seed != seed ||
      old.wobble != wobble ||
      old.time != time ||
      old.music != music;
}

/// The clock of all the app's blobs: only one, at the top of the tree.
///
/// Each blob reads it by itself ([SpotMotion.of]) and redraws when it
/// advances, without rebuilding what it contains. One clock and not one
/// per blob: a Home shows dozens, and dozens of tickers would be
/// dozens of callbacks at every frame. It advances at thirty frames per
/// second — the movement is slow, more is not visible — and stops with
/// the app hidden or with reduced motion on in the system.
///
/// With [beat] the blobs move with the music, like a visualizer:
/// at every step the clock asks the track being played how much to swell them
/// (the kick or bass hit of that instant) and how full the
/// stretch is, which makes the clock run up to three times faster: a
/// dense chorus makes them sway more than a verse. While there is
/// music it runs at sixty frames: a hit lasts a tenth of a second, and
/// at thirty it would be three jerks.
class SpotMotionHost extends StatefulWidget {
  final Widget child;

  /// The music at this instant: how much the blobs swell and how
  /// full the stretch is, both 0-1.
  final SpotMusic Function()? beat;

  /// How much the hits and energy count: 0 the blobs only breathe,
  /// 1 the default effect, 2 double. The Settings slider.
  final double intensity;

  const SpotMotionHost({
    super.key,
    required this.child,
    this.beat,
    this.intensity = 1,
  });

  @override
  State<SpotMotionHost> createState() => _SpotMotionHostState();
}

class _SpotMotionHostState extends State<SpotMotionHost>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _time = ValueNotifier<double>(0);
  final _music = ValueNotifier<SpotMusic>(silentMusic);
  late final Ticker _ticker = createTicker(_onTick);
  bool _visible = true;

  /// The real clock, which runs faster when the music is full: it
  /// is summed step by step, and [_time] publishes it only now and then.
  double _clock = 0;
  Duration _last = Duration.zero;

  /// The last instant of the clock at which the music was beating.
  double _beatSeenAt = -1e9;

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    final k = widget.intensity;
    final raw = k > 0 ? widget.beat?.call() ?? silentMusic : silentMusic;
    final m = k == 1
        ? raw
        : (pulse: raw.pulse * k, snap: raw.snap * k, energy: raw.energy * k);
    // A full stretch makes the clock run up to four times: the usual
    // slow breathing becomes a swaying.
    _clock += dt * (1 + 3 * m.energy);
    final t = _clock;
    final playing = m.pulse > 0.002 || m.snap > 0.002 || m.energy > 0.002;
    if (playing) _beatSeenAt = t;
    // Sixty frames while the music beats, even between one hit and the
    // next of a slow track: going back to thirty in the silence between two
    // beats, the attack of the next would fall between two frames.
    final beating = t - _beatSeenAt < 1.5;
    if (t - _time.value < (beating ? 1 / 60 : 1 / 30) - 1e-4) return;
    // The beat before the clock: whoever listens to the clock redraws
    // reading the beat, and must find it already new.
    _music.value = playing ? m : silentMusic;
    _time.value = t;
  }

  void _sync() {
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final run = _visible && !reduce;
    if (run && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible =
        state != AppLifecycleState.hidden && state != AppLifecycleState.paused;
    _sync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _time.dispose();
    _music.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SpotMotion(time: _time, music: _music, child: widget.child);
}

/// Carries the blobs' clock down the tree.
class SpotMotion extends InheritedWidget {
  final ValueListenable<double> time;

  /// The music being played, updated in the same step as [time].
  final ValueListenable<SpotMusic> music;

  const SpotMotion({
    super.key,
    required this.time,
    required this.music,
    required super.child,
  });

  /// The clock, or null outside a [SpotMotionHost] (in tests, for
  /// example): then the blobs stand still.
  static ValueListenable<double>? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SpotMotion>()?.time;

  /// The music as a changing value, for whoever redraws by itself.
  static ValueListenable<SpotMusic>? musicListenableOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SpotMotion>()?.music;

  /// The music now: for blobs built in a [SpotMotionBuilder],
  /// which rebuilds at every step and rereads it.
  static SpotMusic musicOf(BuildContext context) =>
      musicListenableOf(context)?.value ?? silentMusic;

  @override
  bool updateShouldNotify(SpotMotion old) =>
      old.time != time || old.music != music;
}

/// Rebuilds [builder] at every step of the blobs' clock, for
/// blobs drawn as solid surfaces (a [SpotBorder] in a
/// decoration). [time] is null outside a [SpotMotionHost].
class SpotMotionBuilder extends StatelessWidget {
  final Widget Function(BuildContext context, double? time) builder;

  const SpotMotionBuilder({super.key, required this.builder});

  @override
  Widget build(BuildContext context) {
    final clock = SpotMotion.of(context);
    if (clock == null) return builder(context, null);
    return ValueListenableBuilder<double>(
      valueListenable: clock,
      builder: (context, t, _) => builder(context, t),
    );
  }
}

class _RimPainter extends CustomPainter {
  final SpotBorder shape;
  final ValueListenable<double>? time;
  final ValueListenable<SpotMusic>? music;

  _RimPainter(this.shape, this.time, this.music) : super(repaint: time);

  @override
  void paint(Canvas canvas, Size size) => shape
      .copyWith(time: time?.value, music: music?.value ?? silentMusic)
      .paint(canvas, Offset.zero & size);

  @override
  bool shouldRepaint(_RimPainter old) =>
      old.shape != shape || old.time != time || old.music != music;
}
