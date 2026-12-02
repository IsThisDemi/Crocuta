import 'dart:math' as math;
import 'dart:typed_data';

import 'beat_analysis.dart';

/// How the blobs move at an instant of the track.
///
/// All 0-1. [pulse]: the kick and bass hits, which make them grow
/// and swell. [snap]: those of snare, hi-hat and voice, which
/// deform them at other points. [energy]: how full the stretch is, which
/// makes them sway wider and faster. It is the same type as SpotMusic
/// (design/spot.dart): records with the same fields are the same type.
typedef SpotBeat = ({double pulse, double snap, double energy});

const SpotBeat noSpotBeat = (pulse: 0, snap: 0, energy: 0);

/// The music of the track being played translated into blob movement,
/// like a visualizer.
///
/// With the analysis envelope ([BeatGrid.envelope]) the blobs follow
/// the real audio: each kick or bass hit swells them by how strong
/// it is, even off the grid, and a stretch full of snare,
/// hi-hat and voice makes them sway faster. The numbers are prepared
/// once per track; [at] only reads two values and interpolates them, because
/// it runs at every frame.
///
/// Without an envelope (a track analyzed by an earlier version, until
/// it is redone) there remains one hit on every beat of the grid, stronger
/// on the first of the bar and where the bass is full.
class BeatPulse {
  final BeatGrid grid;

  /// The bass hits, already with their tail, at [BeatGrid.envelopeRate].
  final Float32List? _hits;

  /// The hits above the bass, with their tail, at the same rate.
  final Float32List? _snaps;

  /// How full the stretch is, already smoothed, at the same rate.
  final Float32List? _energy;

  /// The bass level of the track's fullest stretch, in dB, for the
  /// grid without an envelope.
  final double _lowTop;

  /// The ending's grid, built only once: [at] runs at every
  /// frame.
  final BeatGrid _outro;

  BeatPulse._(this.grid, this._hits, this._snaps, this._energy)
    : _lowTop = _top(grid),
      _outro = grid.outro;

  factory BeatPulse(BeatGrid grid, {List<double>? envelope}) {
    final env = envelope ?? grid.envelope;
    const dims = BeatGrid.envelopeDims;
    if (env.length < dims * 30) return BeatPulse._(grid, null, null, null);
    final (hits, snaps, energy) = _prepare(env, grid);
    return BeatPulse._(grid, hits, snaps, energy);
  }

  /// True if the blobs follow the audio and not just the grid.
  bool get followsAudio => _hits != null;

  /// Below this confidence the grid is not reliable, and an off-beat blob
  /// looks like a defect: without an envelope, better that it just breathes.
  static const double minConfidence = 0.3;

  /// How long a hit's tail lasts: after this time it has dropped to about
  /// a third.
  static const double decay = 0.12;

  /// The hit arrives a moment before what the player says: the
  /// position is the one the decoder has already passed to the audio output,
  /// and the sound comes out of the speakers a little later.
  static const double lead = 0.04;

  /// How long a hit on the grid takes to reach its maximum.
  static const double attack = 0.025;

  /// The blobs at instant [t] of the track, in seconds.
  SpotBeat at(double t) {
    if (t < grid.musicStart || t > grid.musicEnd) return noSpotBeat;
    final hits = _hits;
    if (hits != null) {
      final p = (t + lead) * BeatGrid.envelopeRate;
      return (
        pulse: _lerp(hits, p),
        snap: _lerp(_snaps!, p),
        energy: _lerp(_energy!, p),
      );
    }
    // On the grid alone: hits on the beats, and a little energy where the
    // bass is full, so the chorus moves more there too.
    return (pulse: _onGrid(t), snap: 0, energy: 0.5 * _strength(t));
  }

  static double _lerp(Float32List x, double p) {
    if (p <= 0) return x.first;
    if (p >= x.length - 1) return x.last;
    final i = p.floor();
    final k = p - i;
    return x[i] * (1 - k) + x[i + 1] * k;
  }

  /// The hits and energy from the envelope.
  ///
  /// A hit is how much the bass rises relative to the lowest point
  /// of the last fifth of a second: a sustained bass line does not swell
  /// the blob and leaves it there, every note that attacks swells it. Then
  /// the tail, which falls in [decay] and recovers at the next hit. To this
  /// is added a little of the level, so that a stretch with full bass is
  /// a hair more swollen than an empty one. The energy rises fast and falls
  /// slowly, in a second: speed changing at every hit would be a
  /// tremor.
  ///
  /// The hits above the bass the same way, but with a shorter tail and
  /// a lower threshold: a hi-hat rises by a few dB, and lasts less than
  /// a kick.
  static (Float32List, Float32List, Float32List) _prepare(
    List<double> env,
    BeatGrid g,
  ) {
    const dims = BeatGrid.envelopeDims;
    const rate = BeatGrid.envelopeRate;
    final n = env.length ~/ dims;
    final low = [for (var i = 0; i < n; i++) env[i * dims]];
    final air = [for (var i = 0; i < n; i++) env[i * dims + 1]];
    // The references from the stretch with music: the silence before and after
    // would lower everything.
    final a = (g.musicStart * rate).floor().clamp(0, n - 1);
    final b = (g.musicEnd * rate).ceil().clamp(a + 1, n);
    final lowTop = _percentile(low.sublist(a, b), 0.97);
    final airTop = _percentile(air.sublist(a, b), 0.95);
    final airFloor = _percentile(air.sublist(a, b), 0.2);
    final airSpan = math.max(airTop - airFloor, 3.0);

    final hits = Float32List(n);
    final snaps = Float32List(n);
    final energy = Float32List(n);
    final tail = math.exp(-1 / rate / decay);
    final snapTail = math.exp(-1 / rate / 0.08);
    final ease = math.exp(-1 / rate / 1.0);
    const window = 6; // a fifth of a second
    var held = 0.0, snapHeld = 0.0, e = 0.0;
    for (var i = 0; i < n; i++) {
      var floor = low[i], airMin = air[i];
      for (var j = math.max(0, i - window); j < i; j++) {
        if (low[j] < floor) floor = low[j];
        if (air[j] < airMin) airMin = air[j];
      }
      // Nine dB of rise is a full hit; and a loud hit counts
      // more than a soft one: by its height relative to the maximum.
      final loud = ((low[i] - (lowTop - 30)) / 30).clamp(0.0, 1.0);
      final kick = ((low[i] - floor) / 9).clamp(0.0, 1.0) * math.sqrt(loud);
      held = math.max(kick, held * tail);
      hits[i] = (0.85 * held + 0.15 * loud * loud).clamp(0.0, 1.0);
      final level = ((air[i] - airFloor) / airSpan).clamp(0.0, 1.0);
      final tick = ((air[i] - airMin) / 6).clamp(0.0, 1.0) * level;
      snapHeld = math.max(tick, snapHeld * snapTail);
      snaps[i] = snapHeld;
      e = level > e ? e + (level - e) * 0.35 : e * ease + level * (1 - ease);
      energy[i] = e;
    }
    return (hits, snaps, energy);
  }

  static double _percentile(List<double> v, double q) {
    if (v.isEmpty) return 0;
    final s = [...v]..sort();
    return s[((s.length - 1) * q).round()];
  }

  /// One hit on every beat of the grid, for tracks without an envelope.
  double _onGrid(double t) {
    if (grid.confidence < minConfidence || grid.bpm <= 0) return 0;
    // In the second half the ending's grid: a single one, over three minutes,
    // ends up half a beat off (see BeatGrid.ending).
    final g = t > (grid.musicStart + grid.musicEnd) / 2 ? _outro : grid;
    if (g.confidence < minConfidence) return 0;
    final beat = g.beatLength;
    final x = (t + lead - g.firstBeat) / beat;
    final n = x.floor();
    final since = (x - n) * beat;
    // It rises in [attack] and then dies out: as a step, from still to the
    // maximum in one frame, it looked like a jerk and not a hit.
    final hit = since < attack
        ? since / attack
        : math.exp(-(since - attack) / decay);
    final accent = (n - g.downbeat) % 4 == 0 ? 1.0 : 0.62;
    return hit * accent * _strength(t);
  }

  /// How full of bass the track is around [t], 0-1.
  double _strength(double t) {
    final low = _lowAt(t);
    if (low == null) return 0.7;
    // Twenty dB below the fullest stretch is already silence, for the bass;
    // a minimum remains, because even a verse without kick has a tempo.
    return (0.2 + 0.8 * ((low - (_lowTop - 20)) / 20)).clamp(0.2, 1.0);
  }

  double? _lowAt(double t) {
    final f = grid.features;
    const dims = BeatGrid.featureDims;
    final frames = f.length ~/ dims;
    if (frames > 1) {
      // Between two frames in a straight line: at two per second, in steps the
      // strength would change suddenly halfway through the bar.
      final p = (t * BeatGrid.featureRate).clamp(0.0, frames - 1.0);
      final i = p.floor().clamp(0, frames - 2);
      final k = p - i;
      return f[i * dims] * (1 - k) + f[(i + 1) * dims] * k;
    }
    final e = grid.energy;
    if (e.isEmpty) return null;
    return e[t.floor().clamp(0, e.length - 1)];
  }

  static double _top(BeatGrid g) {
    final f = g.features;
    const dims = BeatGrid.featureDims;
    final lows = f.length >= dims
        ? [for (var i = 0; i + dims <= f.length; i += dims) f[i]]
        : g.energy;
    // The 95th percentile and not the maximum: an isolated hit must not make
    // everything else look empty.
    return _percentile(lows, 0.95);
  }
}
