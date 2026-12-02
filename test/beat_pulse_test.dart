import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/design/spot.dart';
import 'package:crocuta/services/beat_analysis.dart';
import 'package:crocuta/services/beat_pulse.dart';

extension on BeatPulse {
  double at_(double t) => at(t).pulse;
}

/// The beat-timed blobs: one hit on every beat, stronger on the first
/// of the bar and where the bass is full, nothing outside the music.
void main() {
  // 120 BPM, one beat every half second, first downbeat at 1 s. The bass:
  // empty in the first 20 seconds, full after.
  final grid = BeatGrid(
    bpm: 120,
    firstBeat: 1,
    downbeat: 0,
    musicStart: 0.5,
    musicEnd: 60,
    confidence: 0.9,
    version: beatGridVersion,
    features: [
      for (var i = 0; i < 120; i++) ...[i < 40 ? -40.0 : -10.0, -20, -30, -20],
    ],
  );
  final pulse = BeatPulse(grid);
  // The hit arrives [BeatPulse.lead] before the beat and rises in
  // [BeatPulse.attack]: the maximum falls here.
  double peak(double beat) => beat - BeatPulse.lead + BeatPulse.attack;

  test('beats on the beat and dies out before the next', () {
    expect(pulse.followsAudio, isFalse);
    final on = pulse.at_(peak(31));
    final mid = pulse.at_(31.25);
    expect(on, greaterThan(0.9));
    expect(mid, lessThan(on * 0.15));
  });

  test('the first of the bar is stronger than the others', () {
    expect(pulse.at_(peak(31)), greaterThan(pulse.at_(peak(31.5)) * 1.4));
  });

  test('where the bass is empty it beats softly', () {
    expect(pulse.at_(peak(11)), lessThan(pulse.at_(peak(31)) * 0.4));
    expect(pulse.at_(peak(11)), greaterThan(0));
  });

  test(
    'nothing before and after the music, nothing with an uncertain grid',
    () {
      expect(pulse.at_(0.2), 0);
      expect(pulse.at_(61), 0);
      final shaky = BeatPulse(
        BeatGrid(
          bpm: 120,
          firstBeat: 1,
          downbeat: 0,
          musicStart: 0,
          musicEnd: 60,
          confidence: 0.1,
        ),
      );
      expect(shaky.at_(peak(30)), 0);
    },
  );

  group('like a visualizer, with the envelope', () {
    // Thirty seconds at 30 frames: low bass, with a kick hit
    // every 15 frames (half a second) that rises by 20 dB for one
    // frame. The attacks above the bass: sparse in the first 15 seconds,
    // dense after.
    const rate = BeatGrid.envelopeRate;
    final env = <double>[
      for (var i = 0; i < 30 * rate; i++) ...[
        i % 15 == 0 ? -10.0 : -30.0,
        i < 15 * rate ? -20.0 : 0.0,
      ],
    ];
    final g = BeatGrid(
      bpm: 120,
      firstBeat: 0,
      downbeat: 0,
      musicStart: 0,
      musicEnd: 30,
      confidence: 0.9,
    );
    final v = BeatPulse(g, envelope: env);
    double frame(int i) => i / rate - BeatPulse.lead;

    test('every kick hit swells, and the tail dies out', () {
      expect(v.followsAudio, isTrue);
      final hit = v.at(frame(300)).pulse;
      final after = v.at(frame(307)).pulse;
      expect(hit, greaterThan(0.8));
      expect(after, lessThan(hit * 0.3));
    });

    test('follows the audio even off the grid', () {
      // One extra hit between two beats: the grid does not see it.
      final extra = [...env];
      extra[307 * BeatGrid.envelopeDims] = -10;
      final w = BeatPulse(g, envelope: extra);
      expect(w.at(frame(307)).pulse, greaterThan(0.8));
    });

    test('a dense stretch has more energy than a sparse one', () {
      expect(v.at(frame(5 * 30)).energy, lessThan(0.2));
      expect(v.at(frame(25 * 30)).energy, greaterThan(0.8));
    });

    test('nothing outside the music', () {
      expect(v.at(31), noSpotBeat);
    });
  });

  test('from real audio: a kick every half second', () {
    // Twenty seconds at 11 kHz: a 60 Hz hit every half second, which
    // dies out in 80 ms, over a light hiss.
    const sr = analysisRate;
    final rnd = math.Random(3);
    final pcm = Int16List(sr * 20);
    for (var i = 0; i < pcm.length; i++) {
      final t = i / sr;
      final since = t % 0.5;
      final kick = math.sin(2 * math.pi * 60 * since) * math.exp(-since / 0.08);
      pcm[i] = ((kick * 0.8 + (rnd.nextDouble() - 0.5) * 0.02) * 32767).round();
    }
    final g = analyzeBeats(pcm);
    expect(g.envelope.length, greaterThan(19 * 30 * BeatGrid.envelopeDims));
    final v = BeatPulse(g);
    expect(v.followsAudio, isTrue);
    // On the hit and halfway between two hits, on all the hits from 5 to 15 s.
    var on = 0.0, off = 0.0;
    for (var k = 10; k < 30; k++) {
      on += v.at(k * 0.5 + 0.03 - BeatPulse.lead).pulse;
      off += v.at(k * 0.5 + 0.3 - BeatPulse.lead).pulse;
    }
    expect(on / 20, greaterThan(0.6));
    expect(off / 20, lessThan(on / 20 * 0.4));
  });

  group('the shape', () {
    const rect = Rect.fromLTWH(0, 0, 200, 200);
    const seed = 'https://example.com/cover.jpg';
    List<Offset> samples(Path p) => [
      for (final m in p.computeMetrics())
        for (var d = 0.0; d < m.length; d += m.length / 24)
          m.getTangentForOffset(d)!.position,
    ];
    double moved(Path a, Path b) {
      final sb = samples(b);
      return [
        for (final (i, p) in samples(a).indexed) (p - sb[i]).distance,
      ].reduce((x, y) => x > y ? x : y);
    }

    test('without a beat it is the usual one', () {
      expect(
        moved(
          spotPath(rect, seed, time: 3),
          spotPath(rect, seed, time: 3, music: silentMusic),
        ),
        lessThan(0.01),
      );
    });

    test('with the beat it bounces, staying in the box', () {
      final still = spotPath(rect, seed, time: 3);
      final kicked = spotPath(
        rect,
        seed,
        time: 3,
        music: (pulse: 1, snap: 0, energy: 0),
      );
      final snapped = spotPath(
        rect,
        seed,
        time: 3,
        music: (pulse: 0, snap: 1, energy: 0),
      );
      expect(moved(still, kicked), greaterThan(6));
      expect(moved(still, snapped), greaterThan(4));
      final b = kicked.getBounds();
      expect(b.left, closeTo(0, 0.5));
      expect(b.right, closeTo(200, 0.5));
    });

    test('a full surface grows on the hit, the outline does not', () {
      const loud = (pulse: 1.0, snap: 0.0, energy: 0.0);
      final full = const SpotBorder(
        seed: seed,
        time: 3,
        music: loud,
      ).getOuterPath(rect).getBounds();
      final rim = const SpotBorder(
        seed: seed,
        time: 3,
        music: loud,
        swell: false,
      ).getOuterPath(rect).getBounds();
      expect(full.width, closeTo(200 * spotSwell(1), 0.5));
      expect(rim.width, closeTo(200, 0.5));
    });

    test('a full stretch breathes wider', () {
      final calm = spotPath(rect, seed, time: 3);
      final full = spotPath(
        rect,
        seed,
        time: 3,
        music: (pulse: 0, snap: 0, energy: 1),
      );
      final rest = spotPath(rect, seed, time: 0);
      expect(moved(rest, full), greaterThan(moved(rest, calm) * 1.5));
    });
  });
}
