import 'dart:math' as math;
import 'dart:typed_data';

import 'automix.dart';

// --- Waiting for the pause in the vocals ---
//
// The plan decides where the outgoing vocal fades out (or hands over
// to the incoming one) from the synced lyrics: a line starts at a certain
// second, and the vocal ends four seconds after the last one. It's an estimate,
// and the text doesn't say where the singer breathes: the fade-out
// could land mid-word, and a vocal cut mid-phrase is
// exactly what a DJ never does. They wait for the pause.
//
// When the separation is done, the outgoing vocal is there, alone, for
// the whole mix: its volume is measured every 20 ms, and if the fade-out
// lands while the singer is singing, it's moved to the pause at least one
// beat closer — better if it starts on a beat, a bar or
// a phrase. Never beyond the plan's limits: never after the incoming
// starts singing (except in the vocal handover, where the incoming is muted until
// it's its turn), never past the end of the mix. Without a pause the plan
// stays as it is: it's not a fallback, there's just nothing better
// to do, and the log says so.

/// How often the vocal's volume is measured, in seconds.
const double vocalEnvelopeHop = 0.02;

/// How far below the typical singing volume the vocal must drop for it
/// to count as a pause, in dB. The separated vocal is never zero: a trace
/// of the backing track remains (some tens of dB down) and the reverb tail. Twenty
/// dB below full singing is already silence to the ear, above that
/// trace; and the reverb tail counts as vocal, so the pause starts
/// when that is over too.
const double vocalQuietDb = 20;

/// Below this volume, in dBFS, the vocal is muted anyway: a stretch without
/// singing has the typical volume of the remaining trace, and its relative
/// pauses would be noise.
const double vocalFloorDb = -55;

/// The outgoing vocal's volume over the mix stretch, in dB, one value
/// every [vocalEnvelopeHop] seconds from the start of the mix.
class VocalEnvelope {
  final Float32List db;

  const VocalEnvelope(this.db);

  /// How long it lasts, in seconds.
  double get length => db.length * vocalEnvelopeHop;

  /// Below which volume the vocal is silent: [vocalQuietDb] below full
  /// singing (the 90th percentile: the loudest notes, but not an isolated hit), and
  /// in any case not below [vocalFloorDb]. With no singing in the stretch it's the
  /// floor, and the whole stretch is a pause.
  double get quietBelow {
    if (db.isEmpty) return vocalFloorDb;
    final sorted = Float32List.fromList(db)..sort();
    final loud = sorted[((sorted.length - 1) * 0.9).round()];
    return math.max(loud - vocalQuietDb, vocalFloorDb);
  }

  /// Whether between [from] and [to] seconds the vocal sings, even for a moment.
  bool activeBetween(double from, double to) {
    final quiet = quietBelow;
    final a = (from / vocalEnvelopeHop).floor().clamp(0, db.length);
    final b = (to / vocalEnvelopeHop).ceil().clamp(a, db.length);
    for (var i = a; i < b; i++) {
      if (db[i] >= quiet) return true;
    }
    return false;
  }
}

/// The volume of the vocal [left]/[right] (at [rate] samples per second) from
/// [from] seconds for [length] seconds: one RMS value every
/// [vocalEnvelopeHop], in dB. Past the end of the samples it's silence.
VocalEnvelope vocalEnvelope(
  Float32List left,
  Float32List right, {
  required double from,
  required double length,
  required int rate,
}) {
  final frames = math.max(0, (length / vocalEnvelopeHop).floor());
  final hop = vocalEnvelopeHop * rate;
  final out = Float32List(frames);
  final n = math.min(left.length, right.length);
  for (var k = 0; k < frames; k++) {
    final a = ((from + k * vocalEnvelopeHop) * rate).round();
    final b = (a + hop).round();
    var sum = 0.0;
    var count = 0;
    for (var i = math.max(0, a); i < math.min(b, n); i++) {
      final m = (left[i] + right[i]) / 2;
      sum += m * m;
      count++;
    }
    final rms = count == 0 ? 0.0 : math.sqrt(sum / count);
    out[k] = rms <= 1e-6 ? -120 : 20 * math.log(rms) / math.ln10;
  }
  return VocalEnvelope(out);
}

/// The vocal pauses at least [minLength] seconds long: where the volume
/// stays below [VocalEnvelope.quietBelow], in order, in seconds from the start
/// of the mix.
List<({double start, double end})> vocalGaps(
  VocalEnvelope env, {
  required double minLength,
}) {
  final quiet = env.quietBelow;
  final gaps = <({double start, double end})>[];
  int? from;
  void close(int to) {
    final f = from;
    if (f == null) return;
    final start = f * vocalEnvelopeHop, end = to * vocalEnvelopeHop;
    if (end - start >= minLength - 1e-9) gaps.add((start: start, end: end));
    from = null;
  }

  for (var i = 0; i < env.db.length; i++) {
    if (env.db[i] < quiet) {
      from ??= i;
    } else {
      close(i);
    }
  }
  close(env.db.length);
  return gaps;
}

/// Where an instant falls on the mix grid: 3 on the "1" of a four-bar
/// phrase, 2 on a bar, 1 on a beat, 0 elsewhere. The mix
/// starts on the "1" of a phrase, so the grid starts from zero.
int handoverLevel(double t, double beat) {
  final k = (t / beat).round();
  if ((t - k * beat).abs() > 1e-6) return 0;
  if (k % 16 == 0) return 3;
  if (k % 4 == 0) return 2;
  return 1;
}

/// What it's worth, in beats of distance, to land on a beat, a bar,
/// a phrase: a pause on the bar is better than one mid-beat a
/// beat closer; one on the phrase is worth two beats of walking.
const List<double> _levelBonus = [0, 0.25, 1, 2];

/// The point where the vocal fade-out should start, in one of the
/// [gaps]: the closest to [planned], between [earliest] and [latest], with
/// preference for the boundaries of [_levelBonus]. Null if no pause fits.
///
/// In each pause the fade-out, [fade] long, can start from the beginning
/// of the pause up to [fade] before its end — it ends before the
/// singer resumes — and within the plan's limits. The start of
/// that stretch and every beat falling inside it are tried; the lowest cost
/// wins, distance in beats minus the boundary bonus, and at equal cost the
/// earliest. Always the same result for the same measurements.
({double at, double gapStart, double gapEnd, int level})? chooseVocalHandover(
  List<({double start, double end})> gaps, {
  required double planned,
  required double earliest,
  required double latest,
  required double beat,
  double fade = StemPlan.duckFade,
}) {
  ({double at, double gapStart, double gapEnd, int level})? best;
  var bestCost = double.infinity;
  void consider(double at, ({double start, double end}) gap) {
    final level = handoverLevel(at, beat);
    final cost = (at - planned).abs() / beat - _levelBonus[level];
    if (cost < bestCost - 1e-9) {
      bestCost = cost;
      best = (at: at, gapStart: gap.start, gapEnd: gap.end, level: level);
    }
  }

  for (final gap in gaps) {
    final lo = math.max(gap.start, earliest);
    final hi = math.min(math.max(gap.start, gap.end - fade), latest);
    if (lo > hi + 1e-9) continue;
    consider(lo, gap);
    for (var k = ((lo - 1e-6) / beat).ceil(); k * beat <= hi + 1e-6; k++) {
      final at = k * beat;
      if (at < lo - 1e-6) continue;
      consider(at, gap);
    }
  }
  return best;
}

/// A mix instant for the log: seconds from the start of the mix, in the
/// outgoing track's time, like all those of [StemPlan].
String _s(double x) => x.toStringAsFixed(2);

const _levelNames = [
  'at the start of the pause',
  'on a beat',
  'on a bar',
  'on the 1 of a phrase',
];

/// The plan's vocal handover moved to the nearest pause in the
/// singing, measured on [env], and the log line that tells it.
///
/// The plan stays the same (the same object) when the vocal doesn't
/// fade out, when it comes back as an echo (the phrase is already closed on the echo's
/// bar), when the fade-out already falls in a pause, or when a
/// pause of at least one beat doesn't exist: then the line says why.
({BeatMixPlan plan, String note}) placeVocalHandover(
  BeatMixPlan plan,
  VocalEnvelope env,
) {
  final st = plan.stems;
  final start = st?.handoverStart;
  if (st == null || start == null) {
    return (plan: plan, note: 'vocals: does not fade out in the mix');
  }
  if (st.echoFrom != null) {
    return (plan: plan, note: 'vocals: closed by the echo, nothing to move');
  }
  final beat = plan.outBeat;
  if (beat == null || beat <= 0) {
    return (plan: plan, note: 'vocals: no beats, nothing to move');
  }
  const fade = StemPlan.duckFade;
  final what = st.exchangeAt == null ? 'fade-out' : 'handover';
  if (!env.activeBetween(start, start + fade)) {
    return (
      plan: plan,
      note: 'vocals: $what at ${_s(start)} s of the mix already in a pause',
    );
  }
  // Not before one bar of mix, like the plan's fade-out; never
  // past its limit, and never ending past the end of the mix.
  final earliest = math.max(0.0, 4 * beat - fade);
  final latest = math.min(st.latestHandoverStart, plan.length - fade);
  final gaps = vocalGaps(env, minLength: beat);
  final choice = chooseVocalHandover(
    gaps,
    planned: start,
    earliest: earliest,
    latest: latest,
    beat: beat,
    fade: fade,
  );
  if (choice == null) {
    return (
      plan: plan,
      note:
          'vocals: $what at ${_s(start)} s of the mix mid-phrase, no pause of '
          'at least one beat between ${_s(earliest)} and ${_s(latest)} s: stays',
    );
  }
  if ((choice.at - start).abs() < 1e-6) {
    return (
      plan: plan,
      note: 'vocals: $what at ${_s(start)} s of the mix, stays',
    );
  }
  return (
    plan: plan.withStems(st.handoverAt(choice.at)),
    note:
        'vocals: $what from ${_s(start)} to ${_s(choice.at)} s of the mix, in the pause '
        '${_s(choice.gapStart)}-${_s(choice.gapEnd)} s '
        '${_levelNames[choice.level]}',
  );
}
