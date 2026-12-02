import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/services/automix.dart';
import 'package:crocuta/services/mix_sync.dart';

BeatMixPlan _plan({
  double speed = 1,
  double outSpeed = 1,
  double outBeat = 0.5,
  double inBeat = 0.5,
  bool matched = true,
}) => BeatMixPlan(
  kind: matched ? MixKind.blend : MixKind.cut,
  outStart: 100,
  inStart: 2,
  bars: 8,
  length: 16,
  speed: speed,
  outSpeed: outSpeed,
  matched: matched,
  outBeat: matched ? outBeat : null,
  inBeat: matched ? inBeat : null,
);

void main() {
  group('the phase offset', () {
    test('in time is zero; the sign says who is behind', () {
      final p = _plan();
      expect(mixPhaseOffset(p, outAt: 105, inAt: 7), closeTo(0, 1e-9));
      // The incoming one is 40 ms behind: positive.
      expect(mixPhaseOffset(p, outAt: 105, inAt: 6.96), closeTo(0.04, 1e-9));
      // 30 ms ahead: negative.
      expect(mixPhaseOffset(p, outAt: 105, inAt: 7.03), closeTo(-0.03, 1e-9));
    });

    test('one whole beat apart the phase is the same', () {
      // The outgoing one restarting from a one-bar loop, or half a beat of
      // extra measure: only where it falls inside the beat counts.
      final p = _plan();
      expect(mixPhaseOffset(p, outAt: 103, inAt: 6.96), closeTo(0.04, 1e-9));
      // An offset of 480 ms over 500 is 20 ms ahead, not behind.
      expect(mixPhaseOffset(p, outAt: 105, inAt: 6.52), closeTo(-0.02, 1e-9));
    });

    test('with speed and double tempo, in real seconds', () {
      // The incoming one at 0.96x: 40 ms of its track are 41.7 real ms.
      final p = _plan(speed: 0.96, inBeat: 0.48);
      expect(
        mixPhaseOffset(p, outAt: 105, inAt: 2 + 5 * 0.96 - 0.04),
        closeTo(0.04 / 0.96, 1e-9),
      );
      // Incoming at double tempo: its beat is half of the
      // outgoing one's, and the phase is counted on the shorter one.
      final d = _plan(outBeat: 0.5, inBeat: 0.25);
      expect(mixPhaseOffset(d, outAt: 105, inAt: 6.98), closeTo(0.02, 1e-9));
      expect(mixPhaseOffset(d, outAt: 105, inAt: 6.75), closeTo(0, 1e-9));
    });

    test('without shared beats there is no phase', () {
      expect(
        mixPhaseOffset(_plan(matched: false), outAt: 105, inAt: 7),
        isNull,
      );
    });
  });

  group('the correction', () {
    test('none below the threshold, above it with the sign of the offset', () {
      expect(syncNudge(0), 0);
      expect(syncNudge(0.02), 0);
      expect(syncNudge(-0.025), 0);
      expect(syncNudge(0.04), closeTo(0.024, 1e-9)); // behind: faster
      expect(syncNudge(-0.04), closeTo(-0.024, 1e-9)); // ahead: slower
    });

    test('never beyond the limit', () {
      expect(syncNudge(0.2), syncMaxNudge);
      expect(syncNudge(-0.2), -syncMaxNudge);
      expect(syncMaxNudge, lessThanOrEqualTo(0.03));
    });

    test('the median removes the position jumps', () {
      expect(medianOf([0.01, 0.2, 0.012, -0.15, 0.011]), 0.011);
      expect(medianOf([1, 3]), 2);
      expect(medianOf(const []), 0);
    });
  });
}
