import 'dart:math' as math;
import 'dart:typed_data';

import 'automix.dart';
import 'stem_separator.dart';

/// The vocal and backing sample rate: that of the separation model.
const stemRate = 44100;

/// How much of the outgoing track needs separating for [plan].
///
/// From the start of the mix to the end, or to the end of the loop if the
/// music repeats. In the echo the loop is the beat *before* the mix: then
/// we start from there, or the stretch would be zero long.
({double start, double end}) outgoingWindow(BeatMixPlan plan) {
  final st = plan.stems;
  // The echo bar is always separated: when the music ends
  // right after the last phrase it falls beyond the end of the loop, and
  // without it the echo repeated silence.
  final echoEnd = st?.echoFrom == null
      ? 0.0
      : plan.outStart + st!.echoFrom! + st.echoLength;
  if (!plan.loops) {
    return (
      start: plan.outStart,
      end: math.max(plan.outStart + plan.length, echoEnd),
    );
  }
  // Beyond the end of the loop the backing does not go: it repeats.
  return (
    start: math.min(plan.outStart, plan.loopStart!),
    end: math.max(plan.loopEnd!, echoEnd),
  );
}

/// The outgoing track's stretch as it will play in the mix, rebuilt from
/// vocals and backing.
///
/// At instant zero it is identical to the track: the player that plays it
/// takes the outgoing one's place without it being heard. Then:
///
/// - where the music ends and the last bar repeats, only the backing
///   repeats — the vocals repeated in pieces are exactly the loop you notice;
/// - the last sung bar comes back as an echo, each time quieter;
/// - the vocals, echo included, go off in one beat before the incoming
///   one sings.
///
/// Interleaved stereo, [stemRate] samples per second, as long as the mix.
Float32List renderOutgoing(Stems stems, BeatMixPlan plan) {
  final st = plan.stems ?? const StemPlan();
  final window = outgoingWindow(plan);
  final frames = (plan.length * stemRate).round();
  final available = stems.baseL.length;
  final out = Float32List(frames * 2);
  final loopLen = plan.loops ? plan.loopEnd! - plan.loopStart! : 0.0;

  // From which point of the separated stretch instant [t] of the mix comes.
  double source(double t) {
    var src = plan.outStart + t;
    if (plan.loops && src >= plan.loopEnd!) {
      src = plan.loopStart! + (src - plan.loopStart!) % loopLen;
    }
    return src - window.start;
  }

  int at(double sec) => (sec * stemRate).round().clamp(0, available - 1);

  // Beyond the end of the file (the track ends before the echo bar)
  // is silence, not the last sample repeated, which would hum.
  bool inside(double sec) => sec >= 0 && sec * stemRate < available;

  // A short ramp at the edges of every piece: a hard cut on the vocals is
  // a click.
  const edge = 0.01;
  double ramp(double into, double length) {
    if (into < 0 || into >= length) return 0;
    return math.min(1, math.min(into / edge, (length - into) / edge));
  }

  final echoFrom = st.echoFrom;
  final echoEnd = echoFrom == null ? double.infinity : echoFrom + st.echoLength;

  // The loop seam: in the last 20 ms before each return the end
  // of the bar fades into what precedes its start, so the jump
  // back finds the wave already where it was. Without it, every lap had a
  // click: the loop that you hear being cut.
  const seam = 0.02;

  for (var i = 0; i < frames; i++) {
    final t = i / stemRate;
    final src = source(t);
    final j = at(src);
    var l = stems.baseL[j];
    var r = stems.baseR[j];
    if (plan.loops) {
      final toEnd = plan.loopEnd! - window.start - src;
      if (toEnd > 0 && toEnd <= seam) {
        final w = 1 - toEnd / seam;
        final k = at(src - loopLen);
        l = l * (1 - w) + stems.baseL[k] * w;
        r = r * (1 - w) + stems.baseR[k] * w;
      }
    }

    // The original vocals always go on with the track, even where the backing
    // repeats: to the end of the echo bar, if there is one — the last
    // phrase is heard whole — and otherwise to where the loop starts,
    // because vocals repeated in pieces are exactly the loop you notice.
    var vl = 0.0, vr = 0.0;
    final looping = plan.loops && plan.outStart + t >= plan.loopEnd!;
    final voiceUntil = echoFrom != null
        ? echoEnd
        : plan.loops
        ? plan.loopEnd! - plan.outStart
        : double.infinity;
    if (t < voiceUntil && (echoFrom != null || !looping)) {
      final g = voiceUntil.isFinite
          ? math.min(1.0, (voiceUntil - t) / edge).clamp(0.0, 1.0)
          : 1.0;
      final sv = plan.outStart - window.start + t;
      if (inside(sv)) {
        final jv = at(sv);
        vl += stems.vocalsL[jv] * g;
        vr += stems.vocalsR[jv] * g;
      }
    }

    // The echo: the bar sung last, repeated.
    if (echoFrom != null && t >= echoEnd) {
      final k = ((t - echoFrom) / st.echoLength).floor();
      if (k >= 1 && k <= st.echoRepeats) {
        final into = t - echoFrom - k * st.echoLength;
        final g = StemPlan.echoGain(k) * ramp(into, st.echoLength);
        final se = plan.outStart - window.start + echoFrom + into;
        if (inside(se)) {
          final e = at(se);
          vl += stems.vocalsL[e] * g;
          vr += stems.vocalsR[e] * g;
        }
      }
    }

    // Off before the incoming one sings.
    final duck = t <= st.duckAt - StemPlan.duckFade
        ? 1.0
        : t >= st.duckAt
        ? 0.0
        : (st.duckAt - t) / StemPlan.duckFade;
    l += vl * duck;
    r += vr * duck;

    out[2 * i] = l;
    out[2 * i + 1] = r;
  }
  // The beat-timed echo of the styles that want it: on the whole stretch,
  // vocals and backing together, as a DJ sends it from the mixer.
  final delay = plan.echoDelay;
  if (delay != null && plan.length > 0) {
    applyTempoEcho(
      out,
      delay: delay,
      send: (sec) => plan.stage(sec / plan.length, incoming: false).echo,
    );
  }
  return out;
}

/// A beat-timed echo on [io] (interleaved stereo at [stemRate]), in place.
///
/// [delay] is the step of the repetitions in seconds — a fraction of a
/// beat, so they fall in time — and [send] says, second by second,
/// how much echo there is, 0-1. It is a DJ's send in reverse: instead of
/// adding the echo to the track, the echo takes its place. At 0 the stretch
/// comes out identical; at 1 the dry sound is gone and only the
/// repetitions of what was just heard remain, each at half of the
/// previous one and a bit thinner (a high-pass at [cutHz] on every pass:
/// no kick or bass coming back under the incoming one).
///
/// Never louder than the stretch as it was. With repetitions at half volume
/// the sum of their weights is 1/2 + 1/4 + ... = 1, so the echo does not
/// exceed the peak of the sound it repeats; and dry and echo share the
/// amplitude, (1 - send) and send, so the sum does not either. The high-pass
/// could stick out by a hair on transients: at the end the peak is measured,
/// and if it exceeds that of the original stretch the echo is lowered until
/// it fits.
///
/// The dry sound enters the echo in full as long as it is heard, and stops
/// entering it while it disappears: otherwise the echo would repeat a track
/// nobody is listening to any more, like a second delayed copy.
void applyTempoEcho(
  Float32List io, {
  required double delay,
  required double Function(double seconds) send,
  double feedback = 0.5,
  double cutHz = 250,
}) {
  final frames = io.length ~/ 2;
  if (frames == 0) return;
  final d = math.max(1, (delay * stemRate).round());
  final w = Float32List(frames);
  var any = false;
  for (var i = 0; i < frames; i++) {
    final v = send(i / stemRate).clamp(0.0, 1.0);
    w[i] = v;
    if (v > 0) any = true;
  }
  if (!any) return;
  final wet = Float32List(io.length);
  final a = math.exp(-2 * math.pi * cutHz / stemRate);
  var pzL = 0.0, pzR = 0.0, hL = 0.0, hR = 0.0;
  var peakIn = 0.0;
  for (var i = 0; i < frames; i++) {
    final l = io[2 * i].abs(), r = io[2 * i + 1].abs();
    if (l > peakIn) peakIn = l;
    if (r > peakIn) peakIn = r;
    if (i < d) continue;
    final j = i - d;
    // How much of the dry sound of the time enters the echo: all of it, until
    // the send is almost at the bottom.
    final x = ((w[j] - 0.9) / 0.1).clamp(0.0, 1.0);
    final capture = 1 - x * x * (3 - 2 * x);
    final zL = io[2 * j] * capture + wet[2 * j];
    final zR = io[2 * j + 1] * capture + wet[2 * j + 1];
    hL = a * (hL + zL - pzL);
    hR = a * (hR + zR - pzR);
    pzL = zL;
    pzR = zR;
    wet[2 * i] = feedback * hL;
    wet[2 * i + 1] = feedback * hR;
  }
  double peakWith(double scale) {
    var p = 0.0;
    for (var i = 0; i < frames; i++) {
      final g = w[i];
      if (g == 0) continue;
      final l = ((1 - g) * io[2 * i] + scale * g * wet[2 * i]).abs();
      final r = ((1 - g) * io[2 * i + 1] + scale * g * wet[2 * i + 1]).abs();
      if (l > p) p = l;
      if (r > p) p = r;
    }
    return p;
  }

  var scale = 1.0;
  for (var k = 0; k < 4; k++) {
    final p = peakWith(scale);
    if (p <= peakIn) break;
    scale *= peakIn / p;
  }
  // If it still sticks out, by halvings between zero (which always fits: only
  // the dry sound remains, lowered) and the scale found.
  if (peakWith(scale) > peakIn) {
    var lo = 0.0, hi = scale;
    for (var k = 0; k < 12; k++) {
      final mid = (lo + hi) / 2;
      if (peakWith(mid) <= peakIn) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    scale = lo;
  }
  for (var i = 0; i < frames; i++) {
    final g = w[i];
    if (g == 0) continue;
    io[2 * i] = (1 - g) * io[2 * i] + scale * g * wet[2 * i];
    io[2 * i + 1] = (1 - g) * io[2 * i + 1] + scale * g * wet[2 * i + 1];
  }
}

/// How much of the incoming track plays during the mix: from its first
/// downbeat, for the length of the mix at its speed.
({double start, double end}) incomingWindow(BeatMixPlan plan) => (
  start: plan.inStart,
  end: plan.inStart + plan.incomingSeconds(plan.wallLength),
);

/// The incoming one's stretch for the vocal handover: the full backing from
/// the start, the vocals only from when the outgoing one has finished its line.
///
/// At the end it is identical to the track, vocals included: the player
/// that plays it can give the place back to the real incoming one without
/// it being heard.
///
/// In seconds of the incoming one, which plays at the mix speed: instant
/// u of the stretch is instant u / speed of the mix.
Float32List renderIncoming(Stems stems, BeatMixPlan plan) {
  final st = plan.stems ?? const StemPlan();
  final n = stems.baseL.length;
  final out = Float32List(n * 2);
  for (var i = 0; i < n; i++) {
    final g = st.incomingVoice(i / stemRate / plan.speed * plan.outSpeed);
    out[2 * i] = stems.baseL[i] + stems.vocalsL[i] * g;
    out[2 * i + 1] = stems.baseR[i] + stems.vocalsR[i] * g;
  }
  return out;
}

/// The echo exit of the hard cut: the outgoing stretch up to the
/// release, then only the echo of its last beat.
///
/// As a DJ does when the tempos cannot be matched: on the last
/// beat the echo is turned on and the track closes. The beat repeats in time,
/// each time at 55%, and goes through a high-pass at 250 Hz: the echo carries
/// no kick or bass, which under the incoming one would be another tempo.
/// Without it, the hard cut was so discreet it seemed like no transition.
///
/// [left] and [right] start from the beginning of the mix; [drop] and [beat]
/// are in seconds; the result is interleaved stereo, [length] seconds long.
Float32List renderEchoOut(
  Float32List left,
  Float32List right, {
  required double drop,
  required double beat,
  required double length,
}) {
  final frames = (length * stemRate).round();
  final out = Float32List(frames * 2);
  final dropAt = (drop * stemRate).round();
  final period = math.max(1, (beat * stemRate).round());
  final grab = dropAt - period;
  final available = left.length;
  const fade = 441; // 10 ms: a hard cut is a click
  const feedback = 0.55;
  final hp = math.exp(-2 * math.pi * 250 / stemRate);
  var pl = 0.0, pr = 0.0, yl = 0.0, yr = 0.0;
  for (var i = 0; i < frames; i++) {
    var l = 0.0, r = 0.0;
    if (i < dropAt && i < available) {
      final g = i > dropAt - fade ? (dropAt - i) / fade : 1.0;
      l = left[i] * g;
      r = right[i] * g;
    }
    var wl = 0.0, wr = 0.0;
    if (i >= dropAt && grab >= 0) {
      final into = (i - dropAt) % period;
      final k = (i - dropAt) ~/ period + 1;
      final j = grab + into;
      if (j < available) {
        final edge = math.min(1.0, math.min(into / 220, (period - into) / 220));
        final g = math.pow(feedback, k).toDouble() * edge;
        wl = left[j] * g;
        wr = right[j] * g;
      }
    }
    // One-pole high-pass on the echo.
    yl = hp * (yl + wl - pl);
    yr = hp * (yr + wr - pr);
    pl = wl;
    pr = wr;
    out[2 * i] = l + yl;
    out[2 * i + 1] = r + yr;
  }
  return out;
}

/// A 32-bit float wav, stereo: what mpv reads without decoding
/// and without losing anything.
Uint8List wavFloat32(Float32List interleaved, {int rate = stemRate}) {
  final dataBytes = interleaved.length * 4;
  final b = ByteData(44 + dataBytes);
  void str(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      b.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  str(0, 'RIFF');
  b.setUint32(4, 36 + dataBytes, Endian.little);
  str(8, 'WAVE');
  str(12, 'fmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 3, Endian.little); // IEEE float
  b.setUint16(22, 2, Endian.little);
  b.setUint32(24, rate, Endian.little);
  b.setUint32(28, rate * 8, Endian.little);
  b.setUint16(32, 8, Endian.little);
  b.setUint16(34, 32, Endian.little);
  str(36, 'data');
  b.setUint32(40, dataBytes, Endian.little);
  final bytes = b.buffer.asUint8List();
  bytes.setRange(
    44,
    44 + dataBytes,
    interleaved.buffer.asUint8List(interleaved.offsetInBytes, dataBytes),
  );
  return bytes;
}
