import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/lyrics.dart';
import 'package:crocuta/services/automix.dart';
import 'package:crocuta/services/beat_analysis.dart';
import 'package:crocuta/services/key_analysis.dart';
import 'package:crocuta/services/phrase_analysis.dart';

import 'sectioned_grid.dart';

Duration s(int seconds) => Duration(seconds: seconds);

void main() {
  test('the vocals end at the last line with text', () {
    final lyrics = Lyrics(
      title: 't',
      artist: 'a',
      lines: [
        LyricsLine(time: s(10), text: 'uno'),
        LyricsLine(time: s(150), text: 'ultimo'),
        LyricsLine(time: s(170), text: ''),
      ],
    );
    expect(vocalsEndOf(lyrics), s(154));
    expect(vocalsEndOf(null), isNull);
  });

  BeatGrid grid(double bpm, {double end = 200, double conf = 0.8}) => BeatGrid(
    bpm: bpm,
    firstBeat: 0.5,
    downbeat: 0,
    musicStart: 0.4,
    musicEnd: end,
    confidence: conf,
  );

  test('speed to beat together, double and half tempo included', () {
    expect(beatMatchSpeed(120, 124), closeTo(120 / 124, 1e-9));
    expect(beatMatchSpeed(140, 71), closeTo(140 / 142, 1e-9));
    expect(beatMatchSpeed(120, 100), isNull, reason: 'twenty percent: no');
  });

  test('the beat-matched mix sits on the bars and ends with the music', () {
    final p = planBeatMix(out: grid(120), incoming: grid(124))!;
    final out = grid(120);
    expect(p.speed, closeTo(120 / 124, 1e-9));
    // Close tempos and sure beats: the long transition, sixteen bars.
    expect(p.kind, MixKind.blend);
    expect(p.bars, 16);
    expect(p.length, closeTo(32, 1e-9));
    // On a downbeat.
    final bars = (p.outStart - out.firstBar) / out.barLength;
    expect((bars - bars.roundToDouble()).abs(), lessThan(1e-9));
    expect(p.outStart + p.length, lessThanOrEqualTo(out.musicEnd));
    expect(p.loops, isFalse);
    // The incoming track from its first downbeat after the silence.
    expect(p.inStart, closeTo(0.5, 1e-9));
  });

  test('long tail after the vocals: it starts right after the line', () {
    // Vocals ended at 2:30 of 3:20: jumping all the way there would cut more
    // than thirty seconds of ending. The mix ends with the music.
    final p = planBeatMix(out: grid(120), incoming: grid(120), vocalsEnd: 150)!;
    expect(p.outStart, closeTo(166.5, 1e-9));
  });

  test('vocals until the end: wait for the line and the last bar loops', () {
    final p = planBeatMix(out: grid(120), incoming: grid(120), vocalsEnd: 197)!;
    expect(p.outStart, greaterThanOrEqualTo(196));
    expect(p.loops, isTrue);
    expect(p.loopEnd! - p.loopStart!, closeTo(2, 1e-9)); // one bar
    expect(p.loopEnd, lessThanOrEqualTo(200));
  });

  test('distant tempos or uncertain beats: hard cut, no shared beats', () {
    for (final p in [
      planBeatMix(out: grid(120), incoming: grid(90))!,
      planBeatMix(out: grid(120, conf: 0.1), incoming: grid(120))!,
      planBeatMix(out: grid(120), incoming: grid(120, conf: 0.6))!,
    ]) {
      expect(p.kind, MixKind.cut);
      expect(p.matched, isFalse);
      expect(p.speed, 1.0);
      expect(p.length, greaterThan(6));
      expect(p.loops, isFalse);
      // The release before the end of the music: after it there's only the tail.
      expect(p.outStart + cutLength * cutDrop, lessThanOrEqualTo(200));
    }
    expect(planBeatMix(out: grid(120), incoming: grid(124))!.matched, isTrue);
  });

  test('filtered transition: only one drum kit at a time', () {
    for (var t = 0.0; t <= 1.0; t += 0.01) {
      final o = cutStage(t, incoming: false);
      final i = cutStage(t, incoming: true);
      if (o.volume > 0.1 && i.volume > 0.1) {
        expect(math.min(o.low, i.low), lessThanOrEqualTo(-12), reason: '$t');
      }
    }
    // Before the swap the incoming track is heard, but "underwater".
    final early = cutStage(0.4, incoming: true);
    expect(early.volume, greaterThan(0.9));
    expect(early.low, lowCutDb);
    expect(early.high, lessThan(-6));
    // At the end the incoming track remains, full and flat.
    final end = cutStage(1, incoming: true);
    expect(end.volume, closeTo(1, 1e-9));
    expect([end.low, end.mid, end.high], everyElement(closeTo(0, 1e-9)));
    expect(cutStage(1, incoming: false).volume, closeTo(0, 1e-9));
  });

  test('filtered transition: the swap falls on the downbeat of both', () {
    final out = grid(120);
    final inc = grid(90);
    final p = planBeatMix(out: out, incoming: inc)!;
    expect(p.kind, MixKind.cut);
    final swapIn = p.inStart + p.length * cutDrop;
    final swapOut = p.outStart + p.length * cutDrop;
    double off(BeatGrid g, double t) {
      final b = (t - g.firstBar) / g.barLength;
      return (b - b.roundToDouble()).abs();
    }

    expect(off(inc, p.inStart), lessThan(1e-9));
    expect(off(inc, swapIn), lessThan(1e-6));
    expect(off(out, swapOut), lessThan(1e-9));
    expect(swapOut, lessThanOrEqualTo(out.musicEnd));
    expect(p.length, inInclusiveRange(6, 12));
  });

  test('tempos up to 25% apart: they meet halfway', () {
    final b = tempoBlend(85, 98)!;
    expect(85 * b.out, closeTo(98 * b.inc, 1e-9));
    expect((b.out - 1).abs(), lessThan(0.081));
    expect((b.inc - 1).abs(), lessThan(0.081));
    // 140 and 120: 7-8% each. 98 and 77 (27%): too much, no tempo.
    expect(tempoBlend(140, 120), isNotNull);
    expect(tempoBlend(98, 77), isNull);
    final far = tempoBlend(125, 100)!;
    expect((far.out - 1).abs(), lessThan(0.121));
    expect(
      tempoBlend(120, 124)!.out,
      1,
      reason: 'close: the incoming track moves',
    );
    expect(tempoBlend(120, 90), isNull);
    final p = planBeatMix(out: grid(85), incoming: grid(98))!;
    expect(p.matched, isTrue);
    expect(p.outSpeed, closeTo(b.out, 1e-9));
    expect(p.kind, MixKind.quick);
    expect(p.wallLength, closeTo(p.length / p.outSpeed, 1e-9));
  });

  test('late: the plan is redone from there on instead of giving up', () {
    final p = planBeatMix(out: grid(120), incoming: grid(124), notBefore: 190)!;
    expect(p.outStart, greaterThanOrEqualTo(190));
    expect(p.outStart + p.length, lessThanOrEqualTo(200));
    final q = planBeatMix(out: grid(120), incoming: grid(124), notBefore: 170)!;
    expect(q.outStart, greaterThanOrEqualTo(170));
    expect(q.kind, isNot(MixKind.cut), reason: "there's still room for a mix");
  });

  test('the mix starts on a four-bar phrase', () {
    // The end of the music doesn't fall on a phrase: the mix, which ends with
    // it, would start mid-phrase; it moves to the nearby phrase.
    final out = grid(120, end: 203.5);
    final p = planBeatMix(out: out, incoming: grid(124))!;
    final phrases = (p.outStart - out.firstBar) / (4 * out.barLength);
    expect((phrases - phrases.roundToDouble()).abs(), lessThan(1e-9));
  });

  BeatGrid withEnergy(double bpm, List<double> energy) => BeatGrid(
    bpm: bpm,
    firstBeat: 0.5,
    downbeat: 0,
    musicStart: 0.4,
    musicEnd: energy.length.toDouble(),
    confidence: 0.8,
    energy: energy,
  );

  test('it exits at the start of the calm part of the ending', () {
    // Three and a half minutes at -10 dB, then an outro at -18 from 170: the
    // volume finds it at the bar of 170.5, the real phrase starts at 168.5 — a
    // bar earlier — and it exits there.
    final e = [for (var i = 0; i < 210; i++) i < 170 ? -10.0 : -18.0];
    final p = planBeatMix(out: withEnergy(120, e), incoming: grid(120))!;
    expect(p.outStart, closeTo(168.5, 1e-9));
  });

  test('the transition ends before the incoming track sings', () {
    // The incoming track sings after 10 s: only four bars fit.
    final p = planBeatMix(
      out: grid(120),
      incoming: grid(120),
      inVocalsStart: 10.5,
    )!;
    expect(p.bars, 4);
    expect(p.kind, MixKind.quick);
    expect(p.inStart + p.length * p.speed, lessThanOrEqualTo(10.5));
  });

  test('if the incoming track sings right away, it exits in echo', () {
    final p = planBeatMix(
      out: grid(120),
      incoming: grid(120),
      inVocalsStart: 3,
    )!;
    expect(p.kind, MixKind.echo);
    expect(p.bars, 2);
    // The last beat before the mix repeats.
    expect(p.loopEnd, p.outStart);
    expect(p.loopEnd! - p.loopStart!, closeTo(0.5, 1e-9));
  });

  test(
    "with separated vocals, the clash doesn't shorten the mix: the vocals go off",
    () {
      // The same case as the echo: the incoming track sings after 2.5 s.
      final p = planBeatMix(
        out: grid(120),
        incoming: grid(120),
        inVocalsStart: 3,
        stems: true,
      )!;
      expect(p.kind, MixKind.blend);
      expect(p.bars, 16);
      // Off a beat before the incoming track sings.
      expect(p.stems!.duckAt, closeTo(2.5 - 0.5, 1e-9));
    },
  );

  test("without a clash the outgoing vocals don't go off", () {
    final p = planBeatMix(out: grid(120), incoming: grid(120), stems: true)!;
    expect(p.stems!.duckAt, double.infinity);
    expect(p.stems!.echoFrom, isNull);
  });

  test("the last sung bar repeats in echo, if there's room", () {
    // The vocals last almost to the end: the mix starts with the line still
    // going and the last vocals bar repeats over the music.
    final p = planBeatMix(
      out: grid(120),
      incoming: grid(120),
      vocalsEnd: 173,
      stems: true,
    )!;
    final st = p.stems!;
    expect(st.echoFrom, isNotNull);
    expect(st.echoLength, closeTo(2, 1e-9)); // one bar
    expect(st.echoRepeats, 3);
    // The echo bar contains the end of the vocals.
    final from = p.outStart + st.echoFrom!;
    expect(from, lessThanOrEqualTo(173));
    expect(from + st.echoLength, greaterThan(173));
    expect(StemPlan.echoGain(1), lessThan(1));
    expect(StemPlan.echoGain(3), lessThan(StemPlan.echoGain(2)));
  });

  test('with separated vocals the mix starts a bar before the last sung one', () {
    // Without stems it would wait for the end of the line (at 185 of 200); with
    // stems it enters earlier, and the last sung bar goes into echo.
    final p = planBeatMix(
      out: grid(120),
      incoming: grid(120),
      vocalsEnd: 185,
      stems: true,
    )!;
    final st = p.stems!;
    expect(st.echoFrom, closeTo(2, 1e-9)); // one bar into the mix
    expect(p.outStart + st.echoFrom!, lessThanOrEqualTo(185));
    expect(p.outStart + st.echoFrom! + 2, greaterThan(185));
    expect(st.echoRepeats, greaterThanOrEqualTo(2));
    final classic = planBeatMix(
      out: grid(120),
      incoming: grid(120),
      vocalsEnd: 185,
    )!;
    expect(p.outStart, lessThan(classic.outStart));
  });

  test('incoming track that sings right away: no vocals cut mid-phrase', () {
    // The "moment" case: it sings as soon as it starts. The echo doesn't fit and
    // vocals turned off at instant zero would cut the outgoing track: we wait
    // for the line.
    final p = planBeatMix(
      out: grid(120),
      incoming: grid(120),
      vocalsEnd: 185,
      inVocalsStart: 0.8,
      stems: true,
    )!;
    expect(p.stems!.echoFrom, isNull);
    expect(p.stems!.duckAt, double.infinity);
    expect(p.outStart, greaterThanOrEqualTo(185));
  });

  test(
    'vocal handover: the outgoing track finishes the line, then the incoming one sings',
    () {
      // The incoming track would sing at 2.5 s from the start; the outgoing one
      // has a line that ends at 3.7 s from the start (170.2 with the mix from
      // 166.5).
      final p = planBeatMix(
        out: grid(120),
        incoming: grid(120),
        inVocalsStart: 3,
        outLines: const [150, 170.2],
        stems: true,
      )!;
      expect(p.outStart, 166.5);
      expect(p.kind, MixKind.blend); // not shortened
      final st = p.stems!;
      expect(st.exchangeAt, closeTo(3.7, 1e-9));
      // The outgoing track fades around the end of the line...
      expect(st.duckAt, closeTo(3.95, 1e-9));
      // In the singing pause the handover can slide up to two bars after the
      // incoming track would have started (2.5 + 4 s).
      expect(st.latestDuck, closeTo(6.75, 1e-9));
      expect(st.handoverStart, closeTo(3.45, 1e-9));
      // The two tracks' grids, for the tempo control.
      expect(p.outBeat, 0.5);
      expect(p.inBeat, 0.5);
      // ...while the incoming vocals come in there.
      expect(st.incomingVoice(3.0), 0);
      expect(st.incomingVoice(3.7), closeTo(0.5, 1e-9));
      expect(st.incomingVoice(4.0), 1);
    },
  );

  test('without a line that ends in time, no handover', () {
    final p = planBeatMix(
      out: grid(120),
      incoming: grid(120),
      inVocalsStart: 3,
      outLines: const [150, 180], // the line ends too late
      stems: true,
    )!;
    expect(p.stems!.exchangeAt, isNull);
    expect(p.stems!.incomingVoice(1), 1);
  });

  test('the echo never goes over the incoming vocals', () {
    final p = planBeatMix(
      out: grid(120),
      incoming: grid(120),
      vocalsEnd: 173,
      inVocalsStart: 12,
      stems: true,
    )!;
    final st = p.stems!;
    if (st.echoFrom != null) {
      final end = st.echoFrom! + st.echoLength * (st.echoRepeats + 1);
      expect(end, lessThanOrEqualTo(st.duckAt + 1e-9));
    }
  });

  test('slightly distant tempos: medium transition', () {
    final p = planBeatMix(out: grid(120), incoming: grid(126))!;
    expect(p.kind, MixKind.quick);
    expect(p.bars, 8);
  });

  test(
    'in stages: one kick at a time, and at the end only the incoming track remains',
    () {
      for (var t = 0.0; t <= 1.0; t += 0.05) {
        final o = blendStage(t, incoming: false);
        final i = blendStage(t, incoming: true);
        // Never two full basses together: at least one of the two cut by 12 dB.
        if (o.volume > 0.1 && i.volume > 0.1) {
          expect(math.min(o.low, i.low), lessThanOrEqualTo(-12), reason: '$t');
        }
      }
      expect(blendStage(0, incoming: true).volume, closeTo(0, 1e-9));
      expect(blendStage(1, incoming: true).low, 0);
      expect(blendStage(1, incoming: false).volume, closeTo(0, 1e-9));
      // The outgoing track stays full until the incoming one has taken the bass.
      expect(blendStage(0.6, incoming: false).volume, closeTo(1, 1e-9));
    },
  );

  test("the incoming level aligns to the outgoing track's stretch", () {
    // The outro at -18, the other's intro at -10: the incoming track goes down
    // by 3 (not 8: the limit is three, more and the mix feels like a dip).
    expect(levelTrimDb(outLevel: -18, inLevel: -10), -3);
    expect(levelTrimDb(outLevel: -14, inLevel: -12), -2);
    // Never up: a master at 0 dBFS raised saturates. The outgoing track goes down.
    expect(levelTrimDb(outLevel: -8, inLevel: -16), 0);
    expect(outgoingCutDb(outLevel: -8, inLevel: -16), 3);
    expect(outgoingCutDb(outLevel: -18, inLevel: -10), 0);
  });

  test("in the mix the two tracks together don't exceed a single track", () {
    // It was the "full volume" entrance: both full for a stretch, and the sum
    // saturated.
    for (final stage in [blendStage, echoStage]) {
      for (var k = 0; k <= 100; k++) {
        final t = k / 100;
        for (final cut in [0.0, 3.0, 6.0]) {
          final g = mixGains(
            stage(t, incoming: false).volume,
            stage(t, incoming: true).volume,
            outCutDb: cut,
          );
          expect(
            g.out * g.out + g.inc * g.inc,
            lessThanOrEqualTo(1 + 1e-9),
            reason: 't=$t cut=$cut',
          );
        }
      }
    }
    // At the ends a single track remains, full: the start and end of the mix
    // don't change, and the handover to the incoming track makes no steps.
    final start = mixGains(1, 0, outCutDb: 6);
    expect(start.out, closeTo(1, 1e-9));
    final end = mixGains(0, 1, outCutDb: 6);
    expect(end.inc, closeTo(1, 1e-9));
    // The outgoing track goes down toward the incoming level as it enters.
    expect(mixGains(1, 0.5, outCutDb: 6).out, lessThan(mixGains(1, 0.5).out));

    // With the bands: the real power of the two doesn't exceed a single track,
    // and an incoming track still without bass or mids barely lowers the
    // outgoing one.
    for (var k = 0; k <= 100; k++) {
      final t = k / 100;
      final o = blendStage(t, incoming: false);
      final i = blendStage(t, incoming: true);
      final g = mixGains(o.volume, i.volume, outShape: o, inShape: i);
      final eo = g.out * bandEnergy(o), ei = g.inc * bandEnergy(i);
      expect(eo * eo + ei * ei, lessThanOrEqualTo(1 + 1e-9), reason: '$t');
    }
    final thin = blendStage(0.3, incoming: true);
    final full = blendStage(0.3, incoming: false);
    final g = mixGains(1, 1, outShape: full, inShape: thin);
    expect(g.out, greaterThan(0.9), reason: 'before -3 dB, now less than 1');
  });

  test(
    "after the outgoing track's last line, the incoming vocals don't count",
    () {
      // The outgoing track has finished singing: its tail is instrumental, and
      // the incoming track singing right away sits over it without clashes.
      final p = planBeatMix(
        out: grid(120),
        incoming: grid(120),
        vocalsEnd: 150,
        inVocalsStart: 3,
      )!;
      expect(p.kind, isNot(MixKind.echo));
      expect(p.bars, greaterThanOrEqualTo(8));
    },
  );

  test('with the loop, at most eight bars', () {
    final p = planBeatMix(out: grid(120), incoming: grid(120), vocalsEnd: 197)!;
    expect(p.loops, isTrue);
    expect(p.bars, 8);
  });

  // --- Phrases, styles and effects ---

  test('the style per pair: the rules, in a table', () {
    const rollingPair = MixFacts(
      phrased: true,
      closeTempo: true,
      keyDistance: 0.3,
      lowOutro: true,
      outroBars: 16,
      introBars: 16,
    );
    final cases = <(String, MixFacts, MixKind)>[
      (
        'no sections, close tempos',
        const MixFacts(closeTempo: true),
        MixKind.blend,
      ),
      ('no sections, distant tempos', const MixFacts(), MixKind.quick),
      ('calm outro, long intro, close keys', rollingPair, MixKind.rolling),
      (
        'the same pair, unknown key',
        const MixFacts(
          phrased: true,
          closeTempo: true,
          lowOutro: true,
          outroBars: 16,
          introBars: 16,
        ),
        MixKind.blend,
      ),
      (
        'the same pair, less close tempos',
        const MixFacts(
          phrased: true,
          keyDistance: 0,
          lowOutro: true,
          outroBars: 16,
          introBars: 16,
        ),
        MixKind.quick,
      ),
      (
        'calm but short outro',
        const MixFacts(
          phrased: true,
          closeTempo: true,
          keyDistance: 0,
          lowOutro: true,
          outroBars: 8,
          introBars: 16,
        ),
        MixKind.blend,
      ),
      (
        'clashing keys',
        const MixFacts(
          phrased: true,
          closeTempo: true,
          keyDistance: 1,
          introBars: 8,
          dropRise: 6,
        ),
        MixKind.filterBuild,
      ),
      (
        'drop after eight bars, full outgoing track',
        const MixFacts(
          phrased: true,
          closeTempo: true,
          keyDistance: 0,
          introBars: 8,
          dropRise: 6,
        ),
        MixKind.dropSwap,
      ),
      (
        'drop too weak',
        const MixFacts(
          phrased: true,
          closeTempo: true,
          introBars: 8,
          dropRise: 2,
        ),
        MixKind.blend,
      ),
      (
        'drop, but the outgoing track leaves from a calm outro',
        const MixFacts(
          phrased: true,
          closeTempo: true,
          lowOutro: true,
          outroBars: 8,
          introBars: 8,
          dropRise: 6,
        ),
        MixKind.blend,
      ),
      (
        'full incoming track over full outgoing track',
        const MixFacts(phrased: true, closeTempo: true),
        MixKind.filterBuild,
      ),
      (
        'full incoming track over calm outro',
        const MixFacts(phrased: true, lowOutro: true, outroBars: 16),
        MixKind.quick,
      ),
    ];
    for (final (name, facts, kind) in cases) {
      final a = chooseMixStyle(facts), b = chooseMixStyle(facts);
      expect(a.kind, kind, reason: name);
      expect(a.reason, isNotEmpty, reason: name);
      // Nothing random: the same pair, the same mix.
      expect((b.kind, b.reason), (a.kind, a.reason), reason: name);
    }
  });

  final styles = <String, MixStage Function(double, {required bool incoming})>{
    'blend': blendStage,
    'rolling': rollingStage,
    'learned': learnedStage,
    'dropSwap': (t, {required incoming}) =>
        dropSwapStage(t, incoming: incoming, swapAt: 0.8, swapWidth: 0.025),
    'filterBuild': filterBuildStage,
    'echo': echoStage,
    'cut': cutStage,
    'fade': fadeStage,
  };

  // The amplitude of a player's bass, mids and highs, 0-1: the volume times
  // the band's gain.
  List<double> bandAmps(MixStage s) => [
    for (final db in [s.low, s.mid, s.high])
      s.volume * math.pow(10, db / 20).toDouble(),
  ];

  bool neutralFilters(MixStage s) =>
      highpassSetting(s.highpass).mix == 0 &&
      lowpassSetting(s.lowpass).mix == 0;

  for (final MapEntry(key: name, value: stage) in styles.entries) {
    test('$name: ends of the mix, monotone curves, nothing ever rises', () {
      // At the start the outgoing track as it is and the incoming one muted; at
      // the end the opposite, the incoming one full and flat.
      final o0 = stage(0, incoming: false), i0 = stage(0, incoming: true);
      final o1 = stage(1, incoming: false), i1 = stage(1, incoming: true);
      expect(o0.volume, closeTo(1, 1e-9));
      expect([o0.low, o0.mid, o0.high, o0.echo], everyElement(0));
      expect(neutralFilters(o0), isTrue);
      expect(i0.volume, closeTo(0, 1e-9));
      expect(o1.volume, closeTo(0, 1e-9));
      expect(i1.volume, closeTo(1, 1e-9));
      expect([i1.low, i1.mid, i1.high], everyElement(closeTo(0, 1e-9)));
      expect(neutralFilters(i1), isTrue);
      expect(i1.echo, 0);

      MixStage? po, pi;
      for (var k = 0; k <= 400; k++) {
        final t = k / 400;
        final o = stage(t, incoming: false), i = stage(t, incoming: true);
        for (final x in [o, i]) {
          expect(x.volume, inInclusiveRange(0, 1), reason: '$t');
          expect(x.low, lessThanOrEqualTo(0), reason: '$t');
          expect(x.mid, lessThanOrEqualTo(0), reason: '$t');
          expect(x.high, lessThanOrEqualTo(0), reason: '$t');
          expect(x.echo, inInclusiveRange(0, 1), reason: '$t');
        }
        expect(i.echo, 0, reason: "the echo is only on the outgoing track");
        if (po != null && pi != null) {
          const e = 1e-12;
          expect(o.volume, lessThanOrEqualTo(po.volume + e), reason: '$t');
          expect(i.volume, greaterThanOrEqualTo(pi.volume - e), reason: '$t');
          // Each band, as heard: volume times gain. It goes down in the outgoing
          // track and up in the incoming one, always.
          for (final (now, before) in [
            (bandAmps(o), bandAmps(po)),
            (bandAmps(pi), bandAmps(i)),
          ]) {
            for (var b = 0; b < 3; b++) {
              expect(now[b], lessThanOrEqualTo(before[b] + 1e-9), reason: '$t');
            }
          }
          // And the knobs themselves. Not in the DJ curves: there the outgoing mids
          // leave before its highs, the volume goes down with them and the highs,
          // which drop in absolute terms, rise back toward zero relative to the
          // volume.
          if (name != 'learned') {
            expect(o.low, lessThanOrEqualTo(po.low + e), reason: '$t');
            expect(o.mid, lessThanOrEqualTo(po.mid + e), reason: '$t');
            expect(o.high, lessThanOrEqualTo(po.high + e), reason: '$t');
          }
          expect(i.low, greaterThanOrEqualTo(pi.low - e), reason: '$t');
          expect(i.mid, greaterThanOrEqualTo(pi.mid - e), reason: '$t');
          expect(i.high, greaterThanOrEqualTo(pi.high - e), reason: '$t');
          expect(o.highpass, greaterThanOrEqualTo(po.highpass - e));
          expect(i.lowpass, greaterThanOrEqualTo(pi.lowpass - e));
          expect(o.echo, greaterThanOrEqualTo(po.echo - e));
        }
        po = o;
        pi = i;
        // Only one kick at a time: never two full basses together. Except the
        // fade, which is chosen exactly when one of the two has no drums.
        if (name != 'fade' && o.volume > 0.1 && i.volume > 0.1) {
          expect(
            math.min(o.low, i.low) + 0.0,
            lessThanOrEqualTo(-12),
            reason: '$name at $t',
          );
        }
        // And together, with cuts and filters, never more than a single track.
        for (final cut in [0.0, 3.0, 6.0]) {
          final g = mixGains(
            o.volume,
            i.volume,
            outCutDb: cut,
            outShape: o,
            inShape: i,
          );
          expect(g.out, lessThanOrEqualTo(1 + 1e-9));
          expect(g.inc, lessThanOrEqualTo(1 + 1e-9));
          final eo = g.out * bandEnergy(o), ei = g.inc * bandEnergy(i);
          expect(eo * eo + ei * ei, lessThanOrEqualTo(1 + 1e-9), reason: '$t');
        }
      }
    });
  }

  group('DJ curves', () {
    // At what point of the mix an amplitude passes a threshold, in steps of a
    // thousandth.
    double when(double Function(double t) f, bool Function(double) hit) {
      for (var k = 0; k <= 1000; k++) {
        if (hit(f(k / 1000))) return k / 1000;
      }
      return double.infinity;
    }

    double outAmp(int band, double t) =>
        bandAmps(learnedStage(t, incoming: false))[band];
    double inAmp(int band, double t) =>
        bandAmps(learnedStage(t, incoming: true))[band];
    const half = 0.5; // -6 dB in amplitude

    test("DJtransGAN's median timings", () {
      // The outgoing track: bass at -6 dB at 0.41, mids full until 0.73, highs at
      // -6 dB at 0.70 and still there when the mids are gone.
      expect(when((t) => outAmp(0, t), (a) => a <= half), closeTo(0.41, 0.01));
      expect(learnedStage(0.73, incoming: false).volume, 1);
      expect(learnedStage(0.73, incoming: false).mid, 0);
      expect(when((t) => outAmp(2, t), (a) => a <= half), closeTo(0.70, 0.01));
      final tail = learnedStage(0.95, incoming: false);
      expect(tail.high, 0);
      expect(tail.mid, midCutDb);
      // The incoming track: first the highs (-6 dB at 0.38, full at 0.60), with
      // bass and mids at the cut; then mids and bass together (-6 dB at 0.69 and
      // 0.76).
      expect(when((t) => inAmp(2, t), (a) => a >= half), closeTo(0.375, 0.01));
      final early = learnedStage(0.6, incoming: true);
      expect(early.volume, 1);
      expect(early.high, 0);
      expect(early.low, lowCutDb);
      expect(early.mid, midCutDb);
      expect(when((t) => inAmp(1, t), (a) => a >= half), closeTo(0.685, 0.01));
      expect(when((t) => inAmp(0, t), (a) => a >= half), closeTo(0.76, 0.01));
    });

    test('the volume is the highest band, the others below', () {
      for (var k = 0; k <= 200; k++) {
        for (final incoming in [false, true]) {
          final s = learnedStage(k / 200, incoming: incoming);
          if (s.volume == 0) continue;
          expect(math.max(s.low, math.max(s.mid, s.high)), 0, reason: '$k');
          expect(s.low, greaterThanOrEqualTo(lowCutDb));
          expect(s.mid, greaterThanOrEqualTo(midCutDb));
          expect(s.high, greaterThanOrEqualTo(highCutDb));
        }
      }
    });

    test('one kick at a time, but no hole in the bass', () {
      // The model leaves the bass sum at -13 dB at 0.62; here never below
      // -9, and the two kicks are never full together: when they
      // cross they're at -12 dB or less each.
      final floor = math.pow(10, -9 / 20).toDouble();
      var worst = double.infinity;
      for (var k = 0; k <= 1000; k++) {
        final t = k / 1000;
        final o = learnedStage(t, incoming: false);
        final i = learnedStage(t, incoming: true);
        final lo = bandAmps(o)[0], li = bandAmps(i)[0];
        expect(math.min(lo, li), lessThanOrEqualTo(0.25), reason: '$t');
        final g = mixGains(o.volume, i.volume, outShape: o, inShape: i);
        final heard =
            g.out * math.pow(10, o.low / 20) + g.inc * math.pow(10, i.low / 20);
        worst = math.min(worst, heard);
      }
      expect(worst, greaterThanOrEqualTo(floor));
      // And the hole is really there, in the model's ramps: 0.22 against 0.10.
      double modelOut(double t) => 1 - ((t - 0.02) / 0.77).clamp(0.0, 1.0);
      double modelIn(double t) => ((t - 0.62) / 0.28).clamp(0.0, 1.0);
      expect(modelOut(0.62) + modelIn(0.62), lessThan(floor));
    });

    test('the rolling uses the DJ curves, and says so', () {
      final p = planBeatMix(
        out: sectionedGrid(sections: clubSong, key: const MusicalKey(9, true)),
        incoming: sectionedGrid(
          sections: clubSong,
          key: const MusicalKey(9, true),
          bpm: 122,
        ),
        vocalsEnd: 150,
      )!;
      expect(p.kind, MixKind.rolling);
      expect(p.reason, contains('DJ curves'));
      for (var k = 0; k <= 20; k++) {
        for (final incoming in [false, true]) {
          expect(
            p.stage(k / 20, incoming: incoming),
            learnedStage(k / 20, incoming: incoming),
          );
        }
      }
      // The blend stays the usual one.
      final b = planBeatMix(out: grid(120), incoming: grid(121))!;
      expect(b.kind, isNot(MixKind.rolling));
      expect(
        b.stage(0.5, incoming: true),
        isNot(learnedStage(0.5, incoming: true)),
      );
    });
  });

  test('drop swap: the bass swaps on the 1, in one beat', () {
    const at = 0.8, w = 0.025;
    final before = at - w, after = at + w;
    expect(
      dropSwapStage(before, incoming: true, swapAt: at, swapWidth: w).low,
      lowCutDb,
    );
    expect(
      dropSwapStage(before, incoming: false, swapAt: at, swapWidth: w).low,
      0,
    );
    expect(
      dropSwapStage(after, incoming: true, swapAt: at, swapWidth: w).low,
      0,
    );
    expect(
      dropSwapStage(after, incoming: false, swapAt: at, swapWidth: w).low,
      lowCutDb,
    );
    // Until the drop the outgoing track plays full.
    expect(
      dropSwapStage(before, incoming: false, swapAt: at, swapWidth: w).volume,
      1,
    );
  });

  test('filter build: the highpass rises, the lowpass opens', () {
    expect(
      filterBuildStage(0, incoming: true).lowpass,
      closeTo(buildLowpassFrom, 1e-9),
    );
    expect(
      filterBuildStage(0.9, incoming: true).lowpass,
      closeTo(lowpassOpen, 1e-6),
    );
    expect(
      filterBuildStage(0.85, incoming: false).highpass,
      closeTo(buildHighpassTop, 1e-6),
    );
    // Halfway the outgoing track is already without bass and the incoming one
    // still closed: the two bands don't touch.
    final o = filterBuildStage(0.5, incoming: false);
    final i = filterBuildStage(0.5, incoming: true);
    expect(o.highpass, greaterThan(150));
    expect(i.lowpass, lessThan(3000));
    // And the echo arrives before the outgoing track disappears.
    expect(filterBuildStage(0.8, incoming: false).echo, closeTo(1, 1e-9));
    expect(filterBuildStage(0.8, incoming: false).volume, greaterThan(0.5));
  });

  test('filters: off with the mix at zero, turned on gently', () {
    expect(highpassSetting(0), (f: highpassOff, mix: 0.0));
    expect(highpassSetting(highpassOff).mix, 0);
    expect(highpassSetting(30).mix, inExclusiveRange(0, 1));
    expect(highpassSetting(40).mix, 1);
    expect(highpassSetting(800), (f: 800.0, mix: 1.0));
    expect(lowpassSetting(lowpassOpen).mix, 0);
    expect(lowpassSetting(20000).mix, 0);
    expect(lowpassSetting(300), (f: 300.0, mix: 1.0));
    expect(lowpassSetting(8000).mix, 1);
    final top = lowpassSetting(14000);
    expect(top.mix, inExclusiveRange(0, 1));
    // Never beyond 12 kHz: a 32 kHz track doesn't hold a filter above half of
    // its sampling rate.
    expect(top.f, 12000);
    // The energy that remains: a 2.5 kHz highpass removes almost everything, a
    // 300 Hz lowpass leaves the bass.
    expect(bandEnergy(MixStage.flat), closeTo(1, 1e-9));
    expect(
      bandEnergy(const MixStage(volume: 1, highpass: 2500)),
      lessThan(0.5),
    );
    expect(bandEnergy(const MixStage(volume: 1, lowpass: 300)), lessThan(0.8));
    expect(
      bandEnergy(const MixStage(volume: 1, lowpass: 300)),
      greaterThan(0.6),
    );
  });

  test('the filter chain: neutral outside mixes, with values during them', () {
    expect(mixFilterChain(MixStage.flat), [
      '@lo:lavfi=[bass=f=120:g=0.0]',
      '@mid:lavfi=[equalizer=f=1000:t=o:w=2:g=0.0]',
      '@hi:lavfi=[treble=f=5000:g=0.0]',
      '@hp:lavfi=[highpass=f=20:mix=0.000]',
      '@lp:lavfi=[lowpass=f=12000:mix=0.000]',
    ]);
    // The fade doesn't touch the filters: the chain stays the usual one.
    expect(
      mixFilterChain(fadeStage(0.5, incoming: true)),
      mixFilterChain(MixStage.flat),
    );
    expect(
      mixFilterChain(
        const MixStage(volume: 0.5, low: -26, highpass: 800, lowpass: 300),
      ),
      [
        '@lo:lavfi=[bass=f=120:g=-26.0]',
        '@mid:lavfi=[equalizer=f=1000:t=o:w=2:g=0.0]',
        '@hi:lavfi=[treble=f=5000:g=0.0]',
        '@hp:lavfi=[highpass=f=800:mix=1.000]',
        '@lp:lavfi=[lowpass=f=300:mix=1.000]',
      ],
    );
  });

  test('commands: only what changes, the frequency before the mix', () {
    final flat = MixFilterState.of(MixStage.flat);
    expect(mixFilterCommands(flat, MixStage.flat).commands, isEmpty);
    expect(
      mixFilterCommands(
        flat,
        const MixStage(volume: 1, highpass: 800),
      ).commands,
      [
        ['af-command', 'hp', 'f', '800'],
        ['af-command', 'hp', 'mix', '1.000'],
      ],
    );
    // The return to neutral arrives exactly, even from a small step.
    final near = MixFilterState.of(const MixStage(volume: 1, low: -0.1));
    expect(mixFilterCommands(near, MixStage.flat).commands, [
      ['af-command', 'lo', 'g', '0.0'],
    ]);
  });

  test('commands: a slow curve gets to the end, in small steps', () {
    // The bass of a long blend: 26 dB in a thousand 40 ms steps, a fortieth of
    // a decibel per step. Before, each step was compared with the previous one,
    // under the threshold, and nothing was ever sent.
    var applied = MixFilterState.of(MixStage.flat);
    var sent = 0;
    for (var k = 1; k <= 1000; k++) {
      final step = mixFilterCommands(
        applied,
        MixStage(volume: 1, low: lowCutDb * k / 1000, highpass: 20 + k * 1.0),
      );
      sent += step.commands.length;
      applied = step.applied;
    }
    expect(applied.low, closeTo(lowCutDb, 0.25));
    expect(applied.hpF, closeTo(1020, 1020 * 0.02));
    expect(applied.hpMix, 1);
    expect(sent, inInclusiveRange(150, 400));
  });

  const am = MusicalKey(9, true);

  test(
    'rolling: it exits on the outro, the incoming drop falls at the end',
    () {
      final out = sectionedGrid(sections: clubSong, key: am);
      final inc = sectionedGrid(sections: clubSong, key: am, bpm: 122);
      final p = planBeatMix(
        out: out,
        incoming: inc,
        vocalsEnd: 150,
        stems: true,
      )!;
      expect(p.kind, MixKind.rolling);
      expect(p.bars, 16);
      // The outro starts at bar 96, at 192.5 s.
      expect(p.outStart, closeTo(192.5, 1e-9));
      // The incoming intro lasts sixteen bars: it starts from its first
      // downbeat and its drop arrives exactly when the mix ends.
      final drop = analyzePhrases(inc).introEnd!;
      expect(p.inStart + p.incomingSeconds(p.wallLength), closeTo(drop, 0.02));
      expect(p.reason, contains('calm outro'));
      expect(p.notes, contains('section boundary'));
      expect(p.notes, contains('outro@192.5'));
    },
  );

  test('thirty-two-bar rolling when outro and intro have them', () {
    const long = <FakeSection>[
      (bars: 32, level: -20, low: -30),
      (bars: 64, level: -10, low: -12),
      (bars: 32, level: -20, low: -30),
    ];
    final p = planBeatMix(
      out: sectionedGrid(sections: long, key: am, bpm: 128),
      incoming: sectionedGrid(sections: long, key: am, bpm: 128),
      vocalsEnd: 150,
    )!;
    expect(p.kind, MixKind.rolling);
    expect(p.bars, 32);
    expect(p.wallLength, lessThanOrEqualTo(64));
  });

  const pumping = <FakeSection>[
    (bars: 8, level: -18, low: -12),
    (bars: 40, level: -10, low: -12),
    (bars: 16, level: -16, low: -14),
    (bars: 48, level: -10, low: -12),
  ];
  const withDrop = <FakeSection>[
    (bars: 8, level: -15, low: -26),
    (bars: 40, level: -9, low: -11),
    (bars: 64, level: -10, low: -12),
  ];

  test(
    'drop swap: the drop falls on the 1 of a phrase of the outgoing track',
    () {
      final out = sectionedGrid(sections: pumping, key: am);
      final inc = sectionedGrid(
        sections: withDrop,
        key: const MusicalKey(4, true),
      );
      final p = planBeatMix(
        out: out,
        incoming: inc,
        vocalsEnd: 150,
        stems: true,
      )!;
      expect(p.kind, MixKind.dropSwap);
      expect(p.bars, 10);
      expect(p.swapAt, closeTo(0.8, 1e-9));
      final outMap = analyzePhrases(out);
      // The swap on the outgoing track falls on an 8-bar phrase...
      final swapOut = p.outStart + p.swapAt * p.length;
      expect(
        outMap.levelOf(swapOut),
        anyOf('8-bar phrase', 'section boundary'),
      );
      expect(
        outMap.levelOf(p.outStart),
        anyOf('8-bar phrase', 'section boundary'),
      );
      // ...and on the incoming track right on its drop.
      final drop = analyzePhrases(inc).introEnd!;
      expect(
        p.inStart + p.incomingSeconds(p.swapAt * p.wallLength),
        closeTo(drop, 0.02),
      );
      // Half a beat per side: the swap lasts one beat.
      expect(p.swapWidth * p.length, closeTo(out.beatLength / 2, 1e-9));
    },
  );

  test('clashing keys: filter build, half-beat echo', () {
    final out = sectionedGrid(sections: pumping, key: am);
    final inc = sectionedGrid(
      sections: clubSong,
      key: const MusicalKey(3, false),
    );
    final p = planBeatMix(
      out: out,
      incoming: inc,
      vocalsEnd: 150,
      stems: true,
    )!;
    expect(p.kind, MixKind.filterBuild);
    expect(p.echoDelay, closeTo(out.beatLength / 2, 1e-9));
    // The sixteen-bar intro is skipped halfway: the drop at the end of the mix.
    final drop = analyzePhrases(inc).introEnd!;
    expect(p.inStart + p.incomingSeconds(p.wallLength), closeTo(drop, 0.02));
    expect(p.stage(0.5, incoming: false).highpass, greaterThan(100));
    // The outgoing track ends with the music, on a phrase.
    expect(p.outStart + p.length, lessThanOrEqualTo(out.musicEnd + 1e-9));
    expect(analyzePhrases(out).levelOf(p.outStart), isNot('bar'));
  });

  test('the echo exit has a tempo echo of three quarters of a beat', () {
    final p = planBeatMix(
      out: grid(120),
      incoming: grid(120),
      inVocalsStart: 3,
    )!;
    expect(p.kind, MixKind.echo);
    expect(p.echoDelay, closeTo(0.375, 1e-9));
    // The other styles without echo.
    expect(planBeatMix(out: grid(120), incoming: grid(124))!.echoDelay, isNull);
  });

  test("tempos that don't agree and an ending that fades out: fade", () {
    final out = sectionedGrid(sections: clubSong, key: am);
    final p = planBeatMix(
      out: out,
      incoming: sectionedGrid(sections: clubSong, bpm: 90),
      vocalsEnd: 150,
    )!;
    expect(p.kind, MixKind.fade);
    expect(p.matched, isFalse);
    expect(p.length, fadeLength);
    expect(p.echoBeat, isNull);
    expect(p.stems!.duckAt, double.infinity);
    // The center at the start of the outro, after the vocals.
    expect(p.outStart + p.length / 2, closeTo(192.5, 1e-9));
    expect(p.reason, contains('fading out'));
  });

  test('with phrases the mix always starts on the 1 of a phrase', () {
    // A track that ends full and mid-way through an 8-bar phrase: it exits
    // earlier, on the phrase, instead of where the ending would leave it.
    const odd = <FakeSection>[
      (bars: 16, level: -18, low: -12),
      (bars: 85, level: -10, low: -12),
    ];
    final out = sectionedGrid(sections: odd);
    final m = analyzePhrases(out);
    for (final inc in [
      sectionedGrid(sections: clubSong),
      sectionedGrid(sections: withDrop),
      sectionedGrid(sections: pumping, bpm: 124),
    ]) {
      final p = planBeatMix(
        out: out,
        incoming: inc,
        vocalsEnd: 150,
        stems: true,
      )!;
      expect(m.levelOf(p.outStart), isNot('bar'), reason: '${p.kind}');
      expect(p.outStart + p.length, lessThanOrEqualTo(out.musicEnd + 1e-9));
      expect(p.notes, contains('exit'));
    }
  });

  // --- One-semitone key correction ---

  group('key shift', () {
    // The wheel: A minor is 8A.
    const bbm = MusicalKey(10, true); // 3A: clashes with 8A
    const abm = MusicalKey(8, true); // 1A
    const cMaj = MusicalKey(0, false); // 8B, the relative
    const em = MusicalKey(4, true); // 9A, adjacent
    const dbMaj = MusicalKey(1, false); // 3B
    const fsm = MusicalKey(6, true); // 11A
    const ebm = MusicalKey(3, true); // 2A, the tritone on the wheel

    test('transposed: one semitone up is seven slots forward', () {
      expect(am.transposed(1).pitchClass, 10);
      expect(am.transposed(-1).pitchClass, 8);
      expect(cMaj.transposed(-1).pitchClass, 11);
      expect(identical(am.transposed(0), am), isTrue);
      for (var pc = 0; pc < 12; pc++) {
        for (final minor in [false, true]) {
          final k = MusicalKey(pc, minor, 0.4);
          expect(k.transposed(1).camelot, (k.camelot + 6) % 12 + 1);
          expect(k.transposed(-1).camelot, (k.camelot + 4) % 12 + 1);
          expect(k.transposed(1).confidence, 0.4);
        }
      }
    });

    test('which shift for which pair', () {
      final table = <(MusicalKey?, MusicalKey?, double, int)>[
        // Already compatible: never shift.
        (am, am, 1, 0),
        (am, cMaj, 1, 0),
        (am, em, 1, 0),
        // They clash, and a semitone brings them to the same slot...
        (am, bbm, 1, -1),
        (am, abm, 1, 1),
        // ...or to the relative.
        (am, dbMaj, 1, -1),
        // No semitone gets there.
        (am, fsm, 1, 0),
        // The tritone: both get there, by one slot. The one that asks less of
        // scaletempo2 wins: still, up (the label goes to 0.944); slowed for the
        // mix, down (almost 1).
        (am, ebm, 1, 1),
        (am, ebm, 0.95, -1),
        (am, ebm, 1.05, 1),
        // Beyond 12% of stretch no: 1.08 / 0.944 makes 1.144.
        (am, bbm, 1.05, -1),
        (am, bbm, 1.08, 0),
        // Without a key.
        (null, bbm, 1, 0),
        (am, null, 1, 0),
      ];
      for (final (out, inc, speed, want) in table) {
        expect(
          keyShiftFor(out, inc, speed: speed),
          want,
          reason: '${out?.camelotName} > ${inc?.camelotName} at $speed',
        );
      }
    });

    test('low confidence: no shift', () {
      const unsure = MusicalKey(10, true, 0.06);
      const sure = MusicalKey(10, true, keyShiftMinConfidence);
      expect(keyShiftFor(am, unsure), 0);
      expect(keyShiftFor(const MusicalKey(9, true, 0.09), bbm), 0);
      expect(keyShiftFor(am, sure), -1);
      expect(keyShiftNote(am, unsure, 0), contains('low confidence'));
      expect(keyShiftNote(am, bbm, -1), contains('-1 semitone'));
      expect(keyShiftNote(am, em, 0), contains('compatible'));
      expect(keyShiftNote(am, bbm, 0, speed: 1.08), contains('12%'));
    });

    test('pitch of 2^(1/12), mix tempo intact', () {
      expect(keyShiftRateFor(0), 48000);
      expect(keyShiftRateFor(1), 50854);
      expect(keyShiftRateFor(-1), 45306);
      expect(keyShiftRatio(0), 1);
      for (final s in [1, -1]) {
        final r = keyShiftRatio(s);
        expect(r, closeTo(math.pow(2, s / 12), 1e-5));
        // Less than a hundredth of a cent from the exact semitone.
        expect(1200 * math.log(r) / math.ln2, closeTo(100.0 * s, 0.01));
        for (final tempo in [0.9, 0.983, 1.0, 1.02, 1.12]) {
          // What you hear: mpv's speed (scaletempo2) for the label's ratio.
          expect(mpvSpeedFor(tempo, s) * r, closeTo(tempo, 1e-12));
        }
      }
      expect(mpvSpeedFor(1.02, 0), 1.02);
      const plan = BeatMixPlan(
        kind: MixKind.blend,
        outStart: 100,
        inStart: 1,
        bars: 16,
        length: 32,
        speed: 1.02,
        keyShift: 1,
      );
      expect(plan.mpvSpeed, closeTo(1.02 * 48000 / 50854, 1e-12));
      expect(plan.mpvSpeed * keyShiftRatio(1), closeTo(plan.speed, 1e-12));
      // The incoming track's expected position is counted with the tempo, not with mpv.
      expect(plan.incomingSeconds(10), closeTo(10.2, 1e-12));
    });

    test('chain: without a shift identical to before', () {
      const eq = '@eq:lavfi=[equalizer=f=60:t=o:w=1:g=2]';
      expect(keyShiftChain(0), isEmpty);
      expect(
        playerFilterChain(automix: true),
        mixFilterChain(MixStage.flat).join(','),
      );
      expect(
        playerFilterChain(automix: true, eq: eq),
        [...mixFilterChain(MixStage.flat), eq].join(','),
      );
      expect(playerFilterChain(automix: false), '');
      expect(playerFilterChain(automix: false, eq: eq), eq);
      const stage = MixStage(volume: 0.5, low: -12, highpass: 300);
      expect(
        playerFilterChain(automix: true, stage: stage),
        mixFilterChain(stage).join(','),
      );
    });

    test('chain: the label at the head, and it stays even without AutoMix', () {
      const head =
          '@key:format=srate=48000:out-srate=50854,'
          '@keyrs:format=srate=48000';
      expect(keyShiftChain(1).join(','), head);
      expect(
        keyShiftChain(-1).first,
        '@key:format=srate=48000:out-srate=45306',
      );
      expect(
        playerFilterChain(automix: true, keyShift: 1),
        '$head,${mixFilterChain(MixStage.flat).join(',')}',
      );
      expect(playerFilterChain(automix: false, keyShift: 1), head);
    });

    test('the plan shifts the incoming track and the style knows it', () {
      final out = sectionedGrid(sections: pumping, key: am);
      final inc = sectionedGrid(sections: clubSong, key: bbm);
      final p = planBeatMix(
        out: out,
        incoming: inc,
        vocalsEnd: 150,
        stems: true,
      )!;
      expect(p.keyShift, -1);
      expect(p.matched, isTrue);
      // Brought in agreement by the shift: no filter build for the keys.
      expect(p.reason, isNot(contains('clashing keys')));
      expect(p.keyNote, contains('-1 semitone'));
      final line = describeBeatMix(
        p,
        from: 'Uno',
        to: 'Due',
        out: out,
        incoming: inc,
      );
      expect(line, startsWith('mix: plan Uno > Due: '));
      expect(line, contains('shift -1 semitones'));
      expect(line, contains('(mpv ${p.mpvSpeed.toStringAsFixed(3)})'));
      expect(line, contains('8A > 3A'));

      // The same incoming track with an uncertain estimate: as it was, filter.
      final unsure = planBeatMix(
        out: out,
        incoming: sectionedGrid(
          sections: clubSong,
          key: const MusicalKey(10, true, 0.06),
        ),
        vocalsEnd: 150,
        stems: true,
      )!;
      expect(unsure.keyShift, 0);
      expect(unsure.kind, MixKind.filterBuild);
      expect(unsure.reason, contains('clashing keys'));
      expect(unsure.keyNote, contains('low confidence'));
    });

    test('long blend after the shift, and says so', () {
      final p = planBeatMix(
        out: sectionedGrid(sections: clubSong, key: am),
        incoming: sectionedGrid(sections: clubSong, key: bbm, bpm: 122),
        vocalsEnd: 150,
        stems: true,
      )!;
      expect(p.keyShift, -1);
      expect(p.kind, MixKind.rolling);
      expect(p.reason, contains('shifted by -1 semitone'));
      // Mix tempo: the usual one. mpv goes 5.9% faster.
      expect(p.speed, closeTo(120 / 122, 1e-9));
      expect(p.mpvSpeed, closeTo(120 / 122 * 48000 / 45306, 1e-9));
    });

    test('already compatible or without beats: no shift', () {
      final p = planBeatMix(out: grid(120), incoming: grid(124))!;
      expect(p.keyShift, 0);
      final line = describeBeatMix(
        p,
        from: 'a',
        to: 'b',
        out: grid(120),
        incoming: grid(124),
      );
      expect(line, contains('shift 0 semitones'));
      expect(line, isNot(contains('(mpv')));
      // Tempos that don't agree: the plan without a tempo doesn't shift.
      final cut = planBeatMix(
        out: sectionedGrid(sections: clubSong, key: am),
        incoming: sectionedGrid(sections: clubSong, key: bbm, bpm: 90),
        vocalsEnd: 150,
      )!;
      expect(cut.matched, isFalse);
      expect(cut.keyShift, 0);
    });

    test('the already shifted outgoing track counts with the pitch you hear', () {
      final out = sectionedGrid(sections: pumping, key: am);
      final inc = sectionedGrid(sections: clubSong, key: bbm);
      // A minor raised by a semitone is B-flat minor: with the incoming track in
      // B-flat minor there's nothing left to shift.
      final p = planBeatMix(
        out: out,
        incoming: inc,
        vocalsEnd: 150,
        stems: true,
        outKeyShift: 1,
      )!;
      expect(p.keyShift, 0);
      expect(p.keyNote, contains('compatible'));
    });
  });
}
