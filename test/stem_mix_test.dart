import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/services/automix.dart';
import 'package:crocuta/services/stem_mix.dart';
import 'package:crocuta/services/stem_separator.dart';

/// Constant backing 0.1, vocals rising with time (0.5 + seconds/100): so
/// from the value you can also tell *where* the vocals come from.
Stems _stems(double seconds) {
  final n = (seconds * stemRate).round();
  final base = Float32List(n)..fillRange(0, n, 0.1);
  final voice = Float32List.fromList([
    for (var i = 0; i < n; i++) 0.5 + i / stemRate / 100,
  ]);
  return (vocalsL: voice, vocalsR: voice, baseL: base, baseR: base);
}

double _left(Float32List out, double t) => out[2 * (t * stemRate).round()];

BeatMixPlan _plan({StemPlan? stems, double? loopStart, double? loopEnd}) =>
    BeatMixPlan(
      kind: MixKind.blend,
      outStart: 100,
      inStart: 0.5,
      bars: 8,
      length: 16,
      speed: 1,
      loopStart: loopStart,
      loopEnd: loopEnd,
      stems: stems,
    );

void main() {
  test('at the start it is the track as it is: vocals plus backing', () {
    final out = renderOutgoing(_stems(16), _plan(stems: const StemPlan()));
    expect(out.length, 16 * stemRate * 2);
    expect(_left(out, 0), closeTo(0.6, 1e-6));
    expect(_left(out, 10), closeTo(0.1 + 0.6, 1e-3));
  });

  test(
    'the vocals go off a beat before the incoming one, the backing stays',
    () {
      final out = renderOutgoing(
        _stems(16),
        _plan(stems: const StemPlan(duckAt: 6)),
      );
      expect(_left(out, 5), closeTo(0.1 + 0.55, 1e-3));
      // Halfway through the fade-out, half vocals.
      expect(_left(out, 5.75), closeTo(0.1 + 0.5575 / 2, 2e-3));
      expect(_left(out, 6.5), closeTo(0.1, 1e-6));
      expect(_left(out, 15), closeTo(0.1, 1e-6));
    },
  );

  test('the last sung bar comes back as an echo, ever quieter', () {
    final out = renderOutgoing(
      _stems(16),
      _plan(stems: const StemPlan(echoFrom: 2, echoLength: 2, echoRepeats: 3)),
    );
    // Before the echo the real vocals.
    expect(_left(out, 3), closeTo(0.1 + 0.53, 1e-3));
    // First repetition: the 1 s vocals inside the bar (at 3 s), reduced.
    expect(_left(out, 5), closeTo(0.1 + 0.53 * StemPlan.echoGain(1), 1e-3));
    expect(_left(out, 7), closeTo(0.1 + 0.53 * StemPlan.echoGain(2), 1e-3));
    expect(_left(out, 9), closeTo(0.1 + 0.53 * StemPlan.echoGain(3), 1e-3));
    // Once the repetitions are over, only backing.
    expect(_left(out, 11), closeTo(0.1, 1e-6));
  });

  test('where the music repeats, only the backing repeats', () {
    // The music ends at 110: the last bar (108-110) loops.
    final out = renderOutgoing(
      _stems(10),
      _plan(stems: const StemPlan(), loopStart: 108, loopEnd: 110),
    );
    expect(_left(out, 9), closeTo(0.1 + 0.59, 1e-3));
    expect(_left(out, 12), closeTo(0.1, 1e-6));
  });

  test('the wav has the float stereo header and the right samples', () {
    final data = Float32List.fromList([0.25, -0.5, 1, 0]);
    final wav = wavFloat32(data);
    final b = ByteData.sublistView(wav);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(b.getUint16(20, Endian.little), 3);
    expect(b.getUint16(22, Endian.little), 2);
    expect(b.getFloat32(44 + 4, Endian.little), -0.5);
    expect(wav.length, 44 + 16);
  });

  test(
    'in the echo the stretch starts from the beat before the mix, and the backing repeats',
    () {
      // Echo: the beat 99.5-100 repeated for the whole mix.
      final plan = _plan(
        stems: const StemPlan(),
        loopStart: 99.5,
        loopEnd: 100,
      );
      final w = outgoingWindow(plan);
      expect(w.start, 99.5);
      expect(w.end, 100);
      final out = renderOutgoing(_stems(0.5), plan);
      expect(out.length, 16 * stemRate * 2);
      // Only backing, no repeated vocals.
      expect(_left(out, 3.2), closeTo(0.1, 1e-6));
    },
  );

  test(
    'the incoming one: backing at once, vocals from the handover, at the end as it is',
    () {
      final plan = BeatMixPlan(
        kind: MixKind.blend,
        outStart: 100,
        inStart: 0.5,
        bars: 8,
        length: 16,
        speed: 1.0,
        stems: const StemPlan(exchangeAt: 4),
      );
      final w = incomingWindow(plan);
      expect(w.start, 0.5);
      expect(w.end, 16.5);
      final out = renderIncoming(_stems(16), plan);
      expect(_left(out, 2), closeTo(0.1, 1e-6)); // backing only
      // Halfway through the handover:
      expect(_left(out, 4), closeTo(0.1 + 0.54 / 2, 1e-3));
      expect(_left(out, 10), closeTo(0.1 + 0.6, 1e-3)); // the track as it is
    },
  );

  test('without a handover the incoming one is the track as it is', () {
    final plan = _plan(stems: const StemPlan());
    final out = renderIncoming(_stems(4), plan);
    expect(_left(out, 1), closeTo(0.1 + 0.51, 1e-3));
  });

  test(
    'echo after the end of the music: the bar is separated and heard whole',
    () {
      // The music (and the loop) ends at 102, the last sung phrase is the
      // bar 102-104: beyond the loop, but it must be separated and played.
      final plan = _plan(
        stems: const StemPlan(echoFrom: 2, echoLength: 2, echoRepeats: 3),
        loopStart: 100,
        loopEnd: 102,
      );
      final w = outgoingWindow(plan);
      expect(w.end, 104);
      final out = renderOutgoing(_stems(4), plan);
      // At 3 s: backing in loop (0.1) and the real vocals of 103 s (0.53),
      // not silenced.
      expect(_left(out, 3), closeTo(0.1 + 0.53, 1e-3));
      // At 5 s: the first echo, of that same bar.
      expect(_left(out, 5), closeTo(0.1 + 0.53 * StemPlan.echoGain(1), 1e-3));
    },
  );

  test(
    'exit echo: the track up to the release, then the last beat ever quieter',
    () {
      const rate = stemRate;
      const drop = 1.0, beat = 0.25, length = 2.0;
      final n = (drop * rate).round();
      // An A at 1 kHz (passes the high-pass) plus a constant bass (does not).
      final l = Float32List(n);
      for (var i = 0; i < n; i++) {
        l[i] = 0.5 * math.sin(2 * math.pi * 1000 * i / rate) + 0.3;
      }
      final out = renderEchoOut(l, l, drop: drop, beat: beat, length: length);
      expect(out.length, (length * rate).round() * 2);
      // Before the release: the track as it is.
      expect(out[2 * 1000], closeTo(l[1000], 1e-6));
      // After: repetitions, each weaker, without the constant part.
      double peak(double from, double to) {
        var m = 0.0, sum = 0.0;
        final a = (from * rate).round(), b = (to * rate).round();
        for (var i = a; i < b; i++) {
          m = math.max(m, out[2 * i].abs());
          sum += out[2 * i];
        }
        expect((sum / (b - a)).abs(), lessThan(0.05), reason: 'no bass');
        return m;
      }

      final first = peak(drop + 0.05, drop + 0.2);
      final second = peak(drop + beat + 0.05, drop + beat + 0.2);
      expect(first, greaterThan(0.15));
      expect(second, lessThan(first * 0.7));
      expect(second, greaterThan(first * 0.4));
    },
  );

  test('beat-timed echo: at zero send the stretch comes out identical', () {
    final rnd = math.Random(1);
    final x = Float32List.fromList([
      for (var i = 0; i < stemRate * 2; i++) rnd.nextDouble() * 1.6 - 0.8,
    ]);
    final y = Float32List.fromList(x);
    applyTempoEcho(y, delay: 0.375, send: (_) => 0);
    expect(y, x);
  });

  test('beat-timed echo: the repetitions fall in time, each at half', () {
    // One hit at 0.1 s, then silence; the echo is fully sent from 0.2 s: the
    // dry hit is still there, then only its repetitions.
    final y = Float32List(stemRate * 2 * 2);
    final click = (0.1 * stemRate).round();
    y[2 * click] = 1;
    y[2 * click + 1] = 1;
    const delay = 0.25;
    applyTempoEcho(y, delay: delay, send: (t) => t < 0.2 ? 0 : 1);
    final d = (delay * stemRate).round();
    expect(y[2 * click], 1);
    expect(y[2 * (click + d)], closeTo(0.5, 0.05));
    expect(y[2 * (click + 2 * d)], closeTo(0.25, 0.05));
    expect(y[2 * (click + 3 * d)], closeTo(0.125, 0.04));
    // Between one repetition and the next, almost nothing.
    expect(y[2 * (click + d + d ~/ 2)].abs(), lessThan(0.01));
  });

  test('beat-timed echo: never louder than the stretch as it was', () {
    // Loud noise and a beat-timed kick, with the send rising: the
    // worst case for an echo that adds up.
    final rnd = math.Random(4);
    final n = stemRate * 4;
    final x = Float32List(n * 2);
    for (var i = 0; i < n; i++) {
      final t = i / stemRate;
      final kick = math.exp(-((t % 0.5) * 30)) * math.sin(2 * math.pi * 55 * t);
      final v = 0.6 * kick + 0.35 * (rnd.nextDouble() * 2 - 1);
      x[2 * i] = v;
      x[2 * i + 1] = -v;
    }
    var peakIn = 0.0;
    for (final v in x) {
      peakIn = math.max(peakIn, v.abs());
    }
    for (final delay in [0.25, 0.375, 0.5]) {
      final y = Float32List.fromList(x);
      applyTempoEcho(y, delay: delay, send: (t) => (t / 3).clamp(0.0, 1.0));
      var peakOut = 0.0;
      for (final v in y) {
        peakOut = math.max(peakOut, v.abs());
      }
      expect(peakOut, lessThanOrEqualTo(peakIn + 1e-6), reason: '$delay');
    }
  });

  test(
    'the rise with the filter brings the echo into the separated stretch',
    () {
      final plan = BeatMixPlan(
        kind: MixKind.filterBuild,
        outStart: 100,
        inStart: 0.5,
        bars: 8,
        length: 16,
        speed: 1,
        stems: const StemPlan(),
        echoDelay: 0.25,
      );
      final out = renderOutgoing(_stems(16), plan);
      // At the start the track as it is: the echo is not yet sent.
      expect(_left(out, 0), closeTo(0.6, 1e-6));
      expect(_left(out, 4), closeTo(0.1 + 0.54, 1e-3));
      // At the end the dry sound is gone: repetitions remain, ever
      // weaker, never above the stretch.
      expect(_left(out, 15.9).abs(), lessThan(0.3));
      for (final v in out) {
        expect(v.abs(), lessThanOrEqualTo(0.1 + 0.66 + 1e-6));
      }
    },
  );
}
