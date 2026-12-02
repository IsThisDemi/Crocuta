import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/services/automix.dart';
import 'package:crocuta/services/vocal_pause.dart';

/// A vocal singing at -12 dB for [length] seconds, except in the [gaps],
/// where the trace of the backing track stays at -45 dB.
VocalEnvelope _voice(double length, List<(double, double)> gaps) {
  final n = (length / vocalEnvelopeHop).round();
  return VocalEnvelope(
    Float32List.fromList([
      for (var k = 0; k < n; k++)
        gaps.any(
              (g) =>
                  k * vocalEnvelopeHop >= g.$1 - 1e-9 &&
                  k * vocalEnvelopeHop < g.$2 - 1e-9,
            )
            ? -45
            : -12,
    ]),
  );
}

/// A blend of eight bars at 120 BPM: half-second beat, two-second
/// bar, sixteen-second mix.
BeatMixPlan _plan(StemPlan stems) => BeatMixPlan(
  kind: MixKind.blend,
  outStart: 100,
  inStart: 0.5,
  bars: 8,
  length: 16,
  speed: 1,
  stems: stems,
  outBeat: 0.5,
  inBeat: 0.5,
  reason: 'test',
);

void main() {
  group('envelope and pauses', () {
    test('the vocal volume, and the pause where it is silent', () {
      const rate = 1000;
      final n = 6 * rate;
      final v = Float32List.fromList([
        for (var i = 0; i < n; i++)
          i >= 4 * rate && i < 5 * rate ? 0.0 : (i.isEven ? 0.5 : -0.5),
      ]);
      // From second 1 of the stretch: the pause is from 3 to 4 s of the mix.
      final env = vocalEnvelope(v, v, from: 1, length: 5, rate: rate);
      expect(env.length, closeTo(5, 1e-9));
      expect(env.db.first, closeTo(-6.02, 0.01)); // RMS 0.5
      final gaps = vocalGaps(env, minLength: 0.5);
      expect(gaps, hasLength(1));
      expect(gaps.single.start, closeTo(3, 1e-9));
      expect(gaps.single.end, closeTo(4, 1e-9));
    });

    test('a pause shorter than a beat does not count', () {
      final env = _voice(8, [(2, 2.3), (5, 6)]);
      final gaps = vocalGaps(env, minLength: 0.5);
      expect(gaps, hasLength(1));
      expect(gaps.single.start, closeTo(5, 1e-9));
    });

    test('without singing the whole stretch is a pause', () {
      final env = VocalEnvelope(Float32List(400)..fillRange(0, 400, -70));
      expect(env.activeBetween(0, 8), isFalse);
      expect(vocalGaps(env, minLength: 0.5), hasLength(1));
    });
  });

  group('choosing the pause', () {
    test('found: the beat inside the pause, closer than its start', () {
      final c = chooseVocalHandover(
        vocalGaps(_voice(16, [(10.2, 11)]), minLength: 0.5),
        planned: 12,
        earliest: 1.5,
        latest: 14,
        beat: 0.5,
      )!;
      // From 10.2 to 10.5 (the fade-out must end before the singer
      // resumes at 11): 10.5 is a beat.
      expect(c.at, closeTo(10.5, 1e-9));
      expect(c.level, 1);
      expect(c.gapStart, closeTo(10.2, 1e-9));
    });

    test('no pause: nothing', () {
      expect(
        chooseVocalHandover(
          vocalGaps(_voice(16, const []), minLength: 0.5),
          planned: 12,
          earliest: 1.5,
          latest: 14,
          beat: 0.5,
        ),
        isNull,
      );
    });

    test('prefers the pause on a bar to a closer one at random', () {
      // A, closer: 12.15-12.9, usable up to 12.4, no beat.
      // B, farther: 13.95-14.6, with the 14 s bar inside.
      final gaps = vocalGaps(
        _voice(16, [(12.15, 12.9), (13.95, 14.6)]),
        minLength: 0.5,
      );
      final c = chooseVocalHandover(
        gaps,
        planned: 12.9,
        earliest: 1.5,
        latest: 15,
        beat: 0.5,
      )!;
      expect(c.at, closeTo(14, 1e-9));
      expect(c.level, 2);
      // The "1" of a phrase (16 beats, 8 s) is worth even more.
      expect(handoverLevel(8, 0.5), 3);
      expect(handoverLevel(8.25, 0.5), 0);
    });

    test('never past the limit: the later pause is ignored even if closer', () {
      final gaps = vocalGaps(_voice(16, [(4, 5), (12.2, 13)]), minLength: 0.5);
      final c = chooseVocalHandover(
        gaps,
        planned: 12,
        earliest: 1.5,
        latest: 12,
        beat: 0.5,
      )!;
      // The earlier pause, on the last usable beat (up to 4.5): the
      // closest to 12.
      expect(c.at, closeTo(4.5, 1e-9));
      expect(
        chooseVocalHandover(
          [gaps.last],
          planned: 12,
          earliest: 1.5,
          latest: 12,
          beat: 0.5,
        ),
        isNull,
      );
    });
  });

  group('the plan', () {
    test('a mid-phrase fade-out goes into the pause, on the bar', () {
      // Fade-out planned at 12.5 (starts at 12): the singer sings
      // until 9.8 and resumes at 10.9.
      final plan = _plan(const StemPlan(duckAt: 12.5));
      final r = placeVocalHandover(plan, _voice(16, [(9.8, 10.9)]));
      final st = r.plan.stems!;
      expect(st.handoverStart, closeTo(10, 1e-9));
      expect(st.duckAt, closeTo(10.5, 1e-9));
      expect(st.exchangeAt, isNull);
      // The rest of the plan doesn't change.
      expect(r.plan.outStart, 100);
      expect(r.plan.length, 16);
      expect(r.plan.reason, 'test');
      expect(r.note, contains('9.80-10.90'));
      expect(r.note, contains('on a bar'));
    });

    test('the vocal handover can slide forward, up to the limit', () {
      // Handover at 12 (fade-out from 11.75), limit 14.25: the pause
      // after, 12.9-13.8, is fine, and the 13 s beat falls inside it.
      final plan = _plan(
        const StemPlan(duckAt: 12.25, exchangeAt: 12, latestDuck: 14.25),
      );
      final r = placeVocalHandover(plan, _voice(16, [(12.9, 13.8)]));
      final st = r.plan.stems!;
      expect(st.handoverStart, closeTo(13, 1e-9));
      expect(st.exchangeAt, closeTo(13.25, 1e-9));
      expect(st.duckAt, closeTo(13.5, 1e-9));
      expect(st.latestDuck, 14.25);
      // A fade-out without handover, instead, never goes later: the
      // incoming would sing over it.
      final duck = placeVocalHandover(
        _plan(const StemPlan(duckAt: 12.25)),
        _voice(16, [(12.9, 13.8)]),
      );
      expect(duck.plan.stems!.duckAt, 12.25);
      expect(duck.note, contains('stays'));
    });

    test('never past the end of the mix', () {
      // The only pause is in the last half second: the fade-out
      // would end after the mix.
      final plan = _plan(
        const StemPlan(duckAt: 15.3, exchangeAt: 15.05, latestDuck: 40),
      );
      final r = placeVocalHandover(plan, _voice(16, [(15.6, 16)]));
      expect(identical(r.plan, plan), isTrue);
      expect(r.note, contains('no pause'));
    });

    test('already in a pause, or without a pause: the plan stays the same', () {
      final plan = _plan(const StemPlan(duckAt: 12.5));
      final quiet = placeVocalHandover(plan, _voice(16, [(11.8, 13)]));
      expect(identical(quiet.plan, plan), isTrue);
      expect(quiet.note, contains('already in a pause'));
      final sung = placeVocalHandover(plan, _voice(16, const []));
      expect(identical(sung.plan, plan), isTrue);
      expect(sung.note, contains('mid-phrase'));
      // With the echo the phrase is already closed; without a fade-out
      // there's nothing to move.
      final echo = _plan(
        const StemPlan(
          duckAt: 12.5,
          echoFrom: 4,
          echoLength: 2,
          echoRepeats: 2,
        ),
      );
      expect(
        identical(placeVocalHandover(echo, _voice(16, [])).plan, echo),
        isTrue,
      );
      final none = _plan(const StemPlan());
      expect(
        identical(placeVocalHandover(none, _voice(16, [])).plan, none),
        isTrue,
      );
    });
  });
}
