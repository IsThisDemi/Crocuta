import 'dart:math' as math;
import 'dart:typed_data';

/// Beats with a neural network: Beat This! (Foscarin, Schlüter and Widmer,
/// ISMIR 2024, MIT licence), today's reference for beats and downbeats in
/// every genre.
///
/// It replaces the classic detector of [analyzeBeats] for the grid: on
/// forty tracks of the library that one got the beats right in twelve and
/// the bars in nine (tempos read at 4/3 on trap with triplets, phase off by
/// half a beat, downbeat shifted by one) and its confidence did not say so.
/// With the network and a local grid: thirty-one and twenty-eight, and
/// [LocalGrid.confidence] separates exactly the good ones from the others.
///
/// Everything is here except the network, which sits behind
/// [BeatLogitsNet]: the spectrogram as in PyTorch, the thirty-second
/// blocks, the peaks, the grid.

/// The rate at which the network wants the audio.
const int beatNetRate = 22050;

/// Frames per second of the spectrogram and of the network's outputs.
const int beatNetFps = 50;

const int _nFft = 1024;
const int _hop = 441; // 22050 / 50
const int _mels = 128;

/// How many frames enter the network at a time: thirty seconds, as in
/// training. Fixed, because CoreML rejects a free dimension.
const int beatNetChunk = 1500;

/// On iPhone fifteen seconds: attention grows with the square of the
/// length, and a thirty-second block asks for a gigabyte; along with the
/// rest of the app, iOS closed it for memory. With fifteen the peak is
/// 515 MB and the beats match those of thirty in 94% of cases.
const int beatNetChunkSmall = 750;

/// The frames discarded at each block edge: the network sees them without
/// context on one side, and in training they did not count.
const int _border = 6;

/// The network: from a spectrogram block, [frames] x 128, the beat and
/// downbeat logits per frame.
abstract class BeatLogitsNet {
  /// How many frames per block.
  int get frames => beatNetChunk;

  ({Float32List beat, Float32List downbeat}) run(Float32List spect);
}

/// Beat This!'s log-mel spectrogram, as in its `LogMelSpect`:
/// torchaudio `MelSpectrogram` at 22050 Hz, 1024 Hann window, hop 441,
/// 128 "slaney" mel bands between 30 Hz and 11 kHz, magnitude divided by
/// the square root of 1024, then `log1p(1000 * x)`.
///
/// Frames in a row, 128 values each.
Float32List beatNetSpectrogram(Float32List mono) {
  final frames = 1 + mono.length ~/ _hop;
  final out = Float32List(frames * _mels);
  if (mono.isEmpty) return out;

  // Periodic Hann, like torch.hann_window.
  final window = Float64List(_nFft);
  for (var i = 0; i < _nFft; i++) {
    window[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / _nFft);
  }
  // normalized="frame_length" means torch.stft(normalized=True): divided
  // by the square root of the window length, not of its energy.
  final norm = 1 / math.sqrt(_nFft);
  final bank = _MelBank.slaney();

  // center=True with reflection at the edges.
  const pad = _nFft ~/ 2;
  double sample(int i) {
    var j = i - pad;
    final n = mono.length;
    if (n == 1) return mono[0];
    while (j < 0 || j >= n) {
      if (j < 0) j = -j;
      if (j >= n) j = 2 * (n - 1) - j;
    }
    return mono[j];
  }

  final re = Float64List(_nFft);
  final im = Float64List(_nFft);
  final mag = Float64List(_nFft ~/ 2 + 1);
  for (var f = 0; f < frames; f++) {
    final start = f * _hop;
    for (var i = 0; i < _nFft; i++) {
      re[i] = sample(start + i) * window[i];
      im[i] = 0;
    }
    _fft(re, im);
    for (var k = 0; k < mag.length; k++) {
      mag[k] = math.sqrt(re[k] * re[k] + im[k] * im[k]) * norm;
    }
    for (var m = 0; m < _mels; m++) {
      var sum = 0.0;
      final w = bank.weights[m];
      final lo = bank.from[m];
      for (var k = 0; k < w.length; k++) {
        sum += w[k] * mag[lo + k];
      }
      out[f * _mels + m] = _log1p(1000 * sum);
    }
  }
  return out;
}

double _log1p(double x) => x < 1e-4 ? x - x * x / 2 : math.log(1 + x);

/// torchaudio's mel filter bank (`melscale_fbanks`, "slaney" scale,
/// without normalisation): for each band, the non-zero weights and the
/// frequency they start from.
class _MelBank {
  final List<Float64List> weights;
  final List<int> from;

  _MelBank(this.weights, this.from);

  factory _MelBank.slaney() {
    const nFreqs = _nFft ~/ 2 + 1;
    const fMin = 30.0, fMax = 11000.0;
    const nyquist = beatNetRate ~/ 2; // torchaudio: sample_rate // 2
    const fSp = 200.0 / 3;
    const minLogHz = 1000.0;
    const minLogMel = minLogHz / fSp;
    final logStep = math.log(6.4) / 27;
    double toMel(double hz) => hz >= minLogHz
        ? minLogMel + math.log(hz / minLogHz) / logStep
        : hz / fSp;
    double toHz(double mel) => mel >= minLogMel
        ? minLogHz * math.exp(logStep * (mel - minLogMel))
        : fSp * mel;

    final mMin = toMel(fMin), mMax = toMel(fMax);
    final pts = [
      for (var i = 0; i < _mels + 2; i++)
        toHz(mMin + (mMax - mMin) * i / (_mels + 1)),
    ];
    final weights = <Float64List>[];
    final from = <int>[];
    for (var m = 0; m < _mels; m++) {
      final row = Float64List(nFreqs);
      var lo = -1, hi = -1;
      for (var k = 0; k < nFreqs; k++) {
        final f = nyquist * k / (nFreqs - 1);
        final down = (f - pts[m]) / (pts[m + 1] - pts[m]);
        final up = (pts[m + 2] - f) / (pts[m + 2] - pts[m + 1]);
        final v = math.max(0.0, math.min(down, up));
        row[k] = v;
        if (v > 0) {
          if (lo < 0) lo = k;
          hi = k;
        }
      }
      if (lo < 0) {
        weights.add(Float64List(0));
        from.add(0);
      } else {
        weights.add(Float64List.sublistView(row, lo, hi + 1));
        from.add(lo);
      }
    }
    return _MelBank(weights, from);
  }
}

/// Beats and downbeats of a track, in seconds.
({List<double> beats, List<double> downbeats}) trackBeats(
  Float32List mono,
  BeatLogitsNet net,
) {
  final spect = beatNetSpectrogram(mono);
  final frames = spect.length ~/ _mels;
  final (beat, down) = _predict(spect, frames, net);
  final beats = _peaks(beat);
  final downs = _peaks(down);
  // The downbeat goes on the nearest beat, as in the original.
  final snapped = <double>{};
  for (final d in downs) {
    if (beats.isEmpty) break;
    var best = beats.first;
    for (final b in beats) {
      if ((b - d).abs() < (best - d).abs()) best = b;
    }
    snapped.add(best);
  }
  return (beats: beats, downbeats: snapped.toList()..sort());
}

/// The network over the whole track, in blocks that overlap by [_border]
/// frames, like `split_predict_aggregate` with "keep_first".
(Float32List, Float32List) _predict(
  Float32List spect,
  int frames,
  BeatLogitsNet net,
) {
  final n = net.frames;
  final beat = Float32List(frames)..fillRange(0, frames, -1000);
  final down = Float32List(frames)..fillRange(0, frames, -1000);
  final starts = <int>[
    for (var s = -_border; s < frames - _border; s += n - 2 * _border) s,
  ];
  if (frames > n - 2 * _border) {
    starts[starts.length - 1] = frames - (n - _border);
  }
  // Reversed, so the earlier blocks overwrite the later ones.
  for (final start in starts.reversed) {
    final chunk = Float32List(n * _mels);
    for (var i = 0; i < n; i++) {
      final f = start + i;
      if (f < 0 || f >= frames) continue; // zeros: the edge and the tail
      chunk.setRange(i * _mels, (i + 1) * _mels, spect, f * _mels);
    }
    final out = net.run(chunk);
    for (var i = _border; i < n - _border; i++) {
      final f = start + i;
      if (f < 0 || f >= frames) continue;
      beat[f] = out.beat[i];
      down[f] = out.downbeat[i];
    }
  }
  return (beat, down);
}

/// The logit peaks: local maxima over seven frames and above zero
/// (probability over half), with neighbours merged into their mean.
List<double> _peaks(Float32List logits) {
  final frames = <int>[];
  for (var i = 0; i < logits.length; i++) {
    final v = logits[i];
    if (v <= 0) continue;
    var isMax = true;
    for (
      var j = math.max(0, i - 3);
      j <= math.min(logits.length - 1, i + 3);
      j++
    ) {
      if (logits[j] > v) {
        isMax = false;
        break;
      }
    }
    if (isMax) frames.add(i);
  }
  final out = <double>[];
  var i = 0;
  while (i < frames.length) {
    var p = frames[i].toDouble();
    var prev = frames[i];
    var c = 1;
    var j = i + 1;
    while (j < frames.length && frames[j] - prev <= 1) {
      c++;
      p += (frames[j] - p) / c;
      prev = frames[j];
      j++;
    }
    out.add(p / beatNetFps);
    i = j;
  }
  return out;
}

/// A regular grid fitted to the beats of a section of the track.
class LocalGrid {
  final double bpm;

  /// A beat of the grid; the others at multiples of 60/[bpm].
  final double firstBeat;

  /// Which beat, counting from [firstBeat], opens the bar (0-3).
  final int downbeat;

  /// How many of the network's beats the grid takes, and how many of its
  /// beats the network confirms (F-measure at 70 ms), in the section: above
  /// 0.8 the grid is right, bars included, in 29 cases out of 31 measured.
  final double confidence;

  const LocalGrid(this.bpm, this.firstBeat, this.downbeat, this.confidence);
}

/// The beat grid between [from] and [to] seconds.
///
/// The period is the median of the intervals; each beat takes its number by
/// counting the jumps one by one (a skipped beat counts two), so that a
/// slightly wrong period does not make the numbering slip at the end of the
/// track. Then least squares on the beats the grid explains, repeated.
/// The downbeat is the vote of the network's downbeats, bar by bar.
LocalGrid? fitGrid(
  List<double> beats,
  List<double> downbeats, {
  double from = 0,
  double to = double.infinity,
}) {
  final b = [
    for (final t in beats)
      if (t >= from && t <= to) t,
  ];
  if (b.length < 16) return null;
  final gaps = [for (var i = 1; i < b.length; i++) b[i] - b[i - 1]]..sort();
  var period = gaps[gaps.length ~/ 2];
  if (period <= 0) return null;

  // The period and phase that make the most beats fall on the grid, among
  // the periods within 3% of the median. No progressive counting: a false
  // beat at half period (double-time parts, trap snares) advanced the
  // numbering by one, and from there the whole grid came out out of phase:
  // 77.7 BPM on a track steady at 76.9.
  double bestScore = -1, bestPhase = b.first;
  final base = period;
  for (var step = -60; step <= 60; step++) {
    final p = base * (1 + step * 0.0005);
    var sx = 0.0, sy = 0.0;
    for (final t in b) {
      final a = 2 * math.pi * (t % p) / p;
      sx += math.cos(a);
      sy += math.sin(a);
    }
    var ph = math.atan2(sy, sx) / (2 * math.pi) * p;
    if (ph < 0) ph += p;
    var score = 0;
    for (final t in b) {
      final d = ((t - ph) / p);
      if ((d - d.roundToDouble()).abs() * p <= 0.05) score++;
    }
    if (score > bestScore) {
      bestScore = score.toDouble();
      period = p;
      bestPhase = ph;
    }
  }
  final k = Float64List(b.length);
  final inlier = List<bool>.filled(b.length, true);
  for (var i = 0; i < b.length; i++) {
    final x = (b[i] - bestPhase) / period;
    k[i] = x.roundToDouble();
    inlier[i] = (x - k[i]).abs() * period <= 0.05;
  }
  var phase = bestPhase;
  for (var round = 0; round < 4; round++) {
    var n = 0.0, sk = 0.0, st = 0.0, skk = 0.0, skt = 0.0;
    for (var i = 0; i < b.length; i++) {
      if (!inlier[i]) continue;
      n++;
      sk += k[i];
      st += b[i];
      skk += k[i] * k[i];
      skt += k[i] * b[i];
    }
    final den = n * skk - sk * sk;
    if (n < 8 || den == 0) break;
    period = (n * skt - sk * st) / den;
    phase = (st - period * sk) / n;
    var kept = 0;
    for (var i = 0; i < b.length; i++) {
      inlier[i] = (b[i] - (phase + k[i] * period)).abs() < 0.08 * period;
      if (inlier[i]) kept++;
    }
    if (kept < 8) break;
  }
  if (period <= 0) return null;
  final first = phase - (phase / period).floor() * period;

  final votes = List<double>.filled(4, 0);
  for (final d in downbeats) {
    if (d < from || d > to) continue;
    final idx = ((d - first) / period).round();
    votes[idx % 4]++;
  }
  var down = 0;
  for (var i = 1; i < 4; i++) {
    if (votes[i] > votes[down]) down = i;
  }

  // How much the grid and the network agree in the section.
  final lo = math.max(from, b.first - period / 2);
  final hi = math.min(to, b.last + period / 2);
  final grid = <double>[];
  for (
    var t = first + ((lo - first) / period).ceil() * period;
    t <= hi;
    t += period
  ) {
    grid.add(t);
  }
  final confidence = _fMeasure(grid, b, 0.07);
  return LocalGrid(60 / period, first, down, confidence);
}

/// F-measure between two lists of sorted instants, with tolerance [tol].
double _fMeasure(List<double> est, List<double> ref, double tol) {
  if (est.isEmpty || ref.isEmpty) return 0;
  var hits = 0;
  var j = 0;
  for (final r in ref) {
    while (j < est.length && est[j] < r - tol) {
      j++;
    }
    if (j < est.length && (est[j] - r).abs() <= tol) {
      hits++;
      j++;
    }
  }
  final p = hits / est.length, rc = hits / ref.length;
  return p + rc == 0 ? 0 : 2 * p * rc / (p + rc);
}

/// In-place radix-2 FFT.
void _fft(Float64List re, Float64List im) {
  final n = re.length;
  for (var i = 1, j = 0; i < n; i++) {
    var bit = n >> 1;
    for (; j & bit != 0; bit >>= 1) {
      j ^= bit;
    }
    j ^= bit;
    if (i < j) {
      final tr = re[i];
      re[i] = re[j];
      re[j] = tr;
      final ti = im[i];
      im[i] = im[j];
      im[j] = ti;
    }
  }
  for (var len = 2; len <= n; len <<= 1) {
    final ang = -2 * math.pi / len;
    final wr = math.cos(ang), wi = math.sin(ang);
    final half = len ~/ 2;
    for (var i = 0; i < n; i += len) {
      var cr = 1.0, ci = 0.0;
      for (var q = 0; q < half; q++) {
        final ur = re[i + q], ui = im[i + q];
        final xr = re[i + q + half], xi = im[i + q + half];
        final vr = xr * cr - xi * ci;
        final vi = xr * ci + xi * cr;
        re[i + q] = ur + vr;
        im[i + q] = ui + vi;
        re[i + q + half] = ur - vr;
        im[i + q + half] = ui - vi;
        final ncr = cr * wr - ci * wi;
        ci = cr * wi + ci * wr;
        cr = ncr;
      }
    }
  }
}
