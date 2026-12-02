import 'automix.dart';

// --- Timing control during the mix ---
//
// A beat-matched mix holds if the beats of the two tracks fall together for
// the whole transition. At the start they fall together by construction:
// the incoming one starts on its downbeat when the outgoing one is on its
// own. Then each goes its own way, and before this it was kept tied to the
// clock: the incoming one had to be at inStart + elapsed seconds times the
// speed. But what you hear is not the clock, it is the two tracks: if the
// outgoing one slides (the output latency changing, a speed ramp that
// arrives a hair early or late, a player restarting from the loop), the
// incoming one perfectly on the clock is still out of time relative to it.
//
// Here the two players are compared with each other, on their grids: where
// each one is relative to its last beat, in real seconds. The two grids
// beat together (same beat, or double and half tempo), so the offset
// between the two phases is the offset you hear between the two kicks.
// Above [syncTolerance] the incoming one goes a hair faster or slower —
// never a jump, which would be audible — and returns to the mix speed when
// the offset comes back within range.

/// The offset beyond which it is corrected, in seconds: 25 ms, the threshold
/// below which two kick hits are still heard as one.
const double syncTolerance = 0.025;

/// How much of the speed shifts per second of offset: 40 ms late
/// is 2.4% more, and in half a second they recover 12 ms. A third
/// of the offset at each check: it comes back within range in a few seconds
/// without oscillating.
const double syncGain = 0.6;

/// The maximum speed shift, as a fraction: 3%. With scaletempo2
/// the pitch does not change, and for a few seconds nobody hears 3% of
/// tempo.
const double syncMaxNudge = 0.03;

/// How many measurements a check needs: one per mix frame
/// (16 ms), and mpv's positions arrive in jumps. With fewer than eight the
/// median does not remove the jumps, and that check is skipped.
const int syncMinSamples = 8;

/// The phase offset between outgoing and incoming, in real seconds: positive
/// if the incoming one is behind — its kick arrives after the outgoing
/// one's — and negative if it is ahead. Null in mixes without shared beats.
///
/// [outAt] and [inAt] are the positions in the two tracks, in seconds of
/// each. The mix starts on a downbeat of both (outStart and inStart), so
/// each one's phase is counted from there: how much has passed since the
/// last beat, in real seconds, that is divided by the speed it plays at.
/// The common period is the shorter beat of the two: with double tempo
/// each beat of one is one beat in two of the other, and the shorter
/// one's phase is enough. The offset is brought between minus and plus
/// half a period: a kick 10 ms before the next is 10 ms ahead, not a beat
/// behind minus 10.
///
/// Counting on the grid and not on the exact position makes the measure
/// indifferent to the loop: the outgoing one going back by a bar (or by
/// a beat, in the echo) stays in the same phase.
double? mixPhaseOffset(
  BeatMixPlan plan, {
  required double outAt,
  required double inAt,
}) {
  final ob = plan.outBeat, ib = plan.inBeat;
  if (!plan.matched || ob == null || ib == null || ob <= 0 || ib <= 0) {
    return null;
  }
  final outWall = ob / plan.outSpeed;
  final inWall = ib / plan.speed;
  final period = outWall < inWall ? outWall : inWall;
  final a = (outAt - plan.outStart) / plan.outSpeed;
  final b = (inAt - plan.inStart) / plan.speed;
  var d = (a - b) % period;
  if (d >= period / 2) d -= period;
  return d;
}

/// The speed shift for an offset of [offset] seconds (see [mixPhaseOffset]),
/// as a fraction: zero up to and including [syncTolerance], then
/// [syncGain] times the offset, up to [syncMaxNudge]. Positive, faster: the
/// late incoming one catches up.
double syncNudge(double offset) {
  if (offset.abs() <= syncTolerance) return 0;
  return (offset * syncGain).clamp(-syncMaxNudge, syncMaxNudge).toDouble();
}

/// The median of [values], without touching them. Zero if empty.
double medianOf(List<double> values) {
  if (values.isEmpty) return 0;
  final v = [...values]..sort();
  final m = v.length ~/ 2;
  return v.length.isOdd ? v[m] : (v[m - 1] + v[m]) / 2;
}
