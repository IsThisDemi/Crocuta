import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'key_analysis.dart';

/// How a track is laid out in time: where the beats fall, where the music
/// starts and ends. It's what AutoMix needs to mix in time.
class BeatGrid {
  /// Beats per minute.
  final double bpm;

  /// The first beat of the grid, in seconds. The grid is regular: beat n
  /// falls at [firstBeat] + n * [beatLength].
  final double firstBeat;

  /// Which beat of the bar is the first one (0-3), counting from
  /// [firstBeat]: where the kick is strongest.
  final int downbeat;

  /// Where the sound starts and ends, in seconds: the silence before and
  /// after isn't played, it's skipped.
  final double musicStart;
  final double musicEnd;

  /// How far the grid can be trusted, 0-1. Below a threshold there's no
  /// beatmatching: a wrong beat sounds worse than none.
  final double confidence;

  /// The track's loudness second by second, in dB (RMS). It tells where the
  /// quiet part of the ending is and how loud a stretch is compared to
  /// another track: at equal average loudness, a quiet ending followed by
  /// a loud start is a jump you can hear.
  final List<double> energy;

  /// The key, for harmonic reordering of playlists. Null if it couldn't be
  /// estimated.
  final MusicalKey? key;

  /// The grid of the ending, where a mix exits. The one in this class
  /// belongs to the start, where a mix enters: a tempo that barely drifts
  /// over three minutes still puts a single grid for the whole track off by
  /// half a beat, and the mix only looks at one stretch at a time anyway.
  /// Null in analyses made without the beat network.
  final ({double bpm, double firstBeat, int downbeat, double confidence})?
  ending;

  /// Which analysis it comes from: 4 is Beat This! with the phrase
  /// features, 3 is without them, 2 has the grid counted beat by beat, 1 is
  /// the classic detector.
  final int version;

  /// The track's timbre over time, to find phrases and sections (see
  /// phrase_analysis.dart): [featureRate] frames per second, and for each
  /// one [featureDims] values in a row: the energy of the lows (below
  /// 150 Hz, kick and bass), of the mids (up to 2 kHz, vocals and chords),
  /// of the highs (cymbals and hi-hat), all in dB, and how dense it is in
  /// onsets, also in dB. Half a second is enough: a bar holds four of them
  /// at 120 BPM, and phrases are searched bar by bar. Empty in earlier
  /// analyses.
  final List<double> features;

  static const int featureDims = 4;
  static const double featureRate = 2;

  /// The envelope for the blobs that pulse with the music, like a
  /// visualizer: [envelopeRate] frames per second, and for each one
  /// [envelopeDims] values: the peak of the lows (below 150 Hz) in dB, and
  /// how dense the onsets above 150 Hz are (snare, hi-hat, vocals), also in
  /// dB. Thirty per second to catch every kick hit in its place. It isn't
  /// in the json saved with the grid but in a file of its own (see
  /// TrackAnalyzer.envelopeFor): it's about ten kilobytes per track, and
  /// the grid store lives entirely in memory.
  final List<double> envelope;

  static const int envelopeDims = 2;
  static const double envelopeRate = 30;

  const BeatGrid({
    required this.bpm,
    required this.firstBeat,
    required this.downbeat,
    required this.musicStart,
    required this.musicEnd,
    required this.confidence,
    this.energy = const [],
    this.key,
    this.ending,
    this.version = 1,
    this.features = const [],
    this.envelope = const [],
  });

  BeatGrid withKey(MusicalKey? key) => BeatGrid(
    bpm: bpm,
    firstBeat: firstBeat,
    downbeat: downbeat,
    musicStart: musicStart,
    musicEnd: musicEnd,
    confidence: confidence,
    energy: energy,
    key: key,
    ending: ending,
    version: version,
    features: features,
    envelope: envelope,
  );

  /// The same grid seen from the ending: the one to use for the track
  /// that's leaving. Without an ending grid, the usual one.
  BeatGrid get outro {
    final e = ending;
    if (e == null) return this;
    return BeatGrid(
      bpm: e.bpm,
      firstBeat: e.firstBeat,
      downbeat: e.downbeat,
      musicStart: musicStart,
      musicEnd: musicEnd,
      confidence: e.confidence,
      energy: energy,
      key: key,
      version: version,
      features: features,
      envelope: envelope,
    );
  }

  /// The average loudness between [from] and [to], in dB. Null without
  /// measurements.
  double? levelBetween(double from, double to) {
    if (energy.isEmpty) return null;
    final a = from.floor().clamp(0, energy.length - 1);
    final b = to.ceil().clamp(a + 1, energy.length);
    // Average in power, not in dB: a second of silence must not weigh as
    // much as a second of chorus.
    var sum = 0.0;
    for (var i = a; i < b; i++) {
      sum += math.pow(10, energy[i] / 10);
    }
    return 10 * math.log(sum / (b - a)) / math.ln10;
  }

  /// The track's typical loudness, between the start and end of the music.
  double? get medianLevel {
    if (energy.isEmpty) return null;
    final a = musicStart.floor().clamp(0, energy.length - 1);
    final b = musicEnd.ceil().clamp(a + 1, energy.length);
    final v = energy.sublist(a, b)..sort();
    return v[v.length ~/ 2];
  }

  double get beatLength => 60 / bpm;
  double get barLength => beatLength * 4;

  /// The first downbeat of the grid.
  double get firstBar => firstBeat + downbeat * beatLength;

  /// The nearest downbeat to [t], going forward or backward.
  double barAtOrBefore(double t) =>
      firstBar + ((t - firstBar) / barLength).floorToDouble() * barLength;

  double barAtOrAfter(double t) =>
      firstBar + ((t - firstBar) / barLength).ceilToDouble() * barLength;

  /// The start of the next phrase from [t] onward: groups of four bars
  /// counted from the first downbeat of the music.
  double phraseAtOrAfter(double t) {
    final origin = barAtOrAfter(musicStart - 0.05);
    final phrase = 4 * barLength;
    if (t <= origin) return origin;
    return origin + ((t - origin) / phrase - 1e-9).ceilToDouble() * phrase;
  }

  Map<String, dynamic> toJson() => {
    'bpm': bpm,
    'firstBeat': firstBeat,
    'downbeat': downbeat,
    'musicStart': musicStart,
    'musicEnd': musicEnd,
    'confidence': confidence,
    'energy': [for (final e in energy) double.parse(e.toStringAsFixed(1))],
    // The key is present even without a tonality: it says it was looked for.
    'key': key == null
        ? -1
        : {
            'pc': key!.pitchClass,
            'minor': key!.minor,
            'conf': double.parse(key!.confidence.toStringAsFixed(3)),
          },
    if (ending != null)
      'ending': {
        'bpm': ending!.bpm,
        'firstBeat': ending!.firstBeat,
        'downbeat': ending!.downbeat,
        'confidence': ending!.confidence,
      },
    'v': version,
    // One byte per value, at half a decibel: in base64 that's three
    // kilobytes per track instead of ten as numbers, and the grid store
    // lives entirely in memory.
    if (features.isNotEmpty) 'feat': encodeFeatures(features),
    if (envelope.isNotEmpty) 'env': encodeFeatures(envelope),
  };

  factory BeatGrid.fromJson(Map<String, dynamic> j) => BeatGrid(
    bpm: (j['bpm'] as num).toDouble(),
    firstBeat: (j['firstBeat'] as num).toDouble(),
    downbeat: (j['downbeat'] as num).toInt(),
    musicStart: (j['musicStart'] as num).toDouble(),
    musicEnd: (j['musicEnd'] as num).toDouble(),
    confidence: (j['confidence'] as num).toDouble(),
    energy: [
      for (final e in (j['energy'] as List?) ?? const []) (e as num).toDouble(),
    ],
    key: switch (j['key']) {
      final Map k => MusicalKey(
        (k['pc'] as num).toInt(),
        k['minor'] as bool,
        (k['conf'] as num?)?.toDouble() ?? 1,
      ),
      _ => null,
    },
    ending: switch (j['ending']) {
      final Map e => (
        bpm: (e['bpm'] as num).toDouble(),
        firstBeat: (e['firstBeat'] as num).toDouble(),
        downbeat: (e['downbeat'] as num).toInt(),
        confidence: (e['confidence'] as num).toDouble(),
      ),
      _ => null,
    },
    version: (j['v'] as num?)?.toInt() ?? 1,
    features: switch (j['feat']) {
      final String f => decodeFeatures(f),
      _ => const [],
    },
    envelope: switch (j['env']) {
      final String e => decodeFeatures(e),
      _ => const [],
    },
  );
}

/// The latest analysis version: older grids are redone when a mix needs
/// them, because without features there are no phrases. Version 5 adds the
/// envelope for the blobs ([BeatGrid.envelope]).
const int beatGridVersion = 5;

/// The features at one byte each, from -100 to +27.5 dB in half-decibel
/// steps: below -100 it's silence anyway, and no band of a master goes far
/// above zero.
String encodeFeatures(List<double> values) => base64Encode(
  Uint8List.fromList([
    for (final v in values) ((v + 100) * 2).round().clamp(0, 255),
  ]),
);

List<double> decodeFeatures(String encoded) => [
  for (final b in base64Decode(encoded)) b / 2 - 100,
];

/// Sample rate of the audio to analyze. Eleven thousand is enough: beats
/// live in the lows and in the transients, not in the top kHz.
const int analysisRate = 11025;

const int _fftSize = 512;
const int _hop = 128; // ~11.6 ms: the precision with which a beat is found.

/// Analyzes a track from mono samples at [analysisRate] Hz.
///
/// The method is the classic one of tempo detectors: a "novelty" signal
/// from the spectrum (how much the energy grows from one instant to the
/// next, band by band), its autocorrelation to find the repeating period,
/// a comb for the phase, and the lows to tell which beat opens the bar.
BeatGrid analyzeBeats(Int16List samples) {
  final fps = analysisRate / _hop;
  final frames = (samples.length - _fftSize) ~/ _hop;
  if (frames < fps * 10) {
    // Under ten seconds: nothing to measure.
    return const BeatGrid(
      bpm: 120,
      firstBeat: 0,
      downbeat: 0,
      musicStart: 0,
      musicEnd: 0,
      confidence: 0,
    );
  }

  final window = Float64List(_fftSize);
  for (var i = 0; i < _fftSize; i++) {
    window[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / (_fftSize - 1));
  }
  final re = Float64List(_fftSize);
  final im = Float64List(_fftSize);
  const bins = _fftSize ~/ 2;
  // Up to ~5 kHz for the general flux, up to ~150 Hz for the kick.
  final topBin = (5000 * _fftSize / analysisRate).floor().clamp(1, bins);
  final lowBin = (150 * _fftSize / analysisRate).ceil().clamp(2, bins);

  final onset = Float64List(frames);
  final lowOnset = Float64List(frames);
  final rmsDb = Float64List(frames);
  // The energy of lows, mids and highs frame by frame, for the phrase
  // features: it comes from the same FFT, nearly for free.
  final midBin = (2000 * _fftSize / analysisRate).ceil().clamp(
    lowBin + 1,
    bins,
  );
  final bandLow = Float64List(frames);
  final bandMid = Float64List(frames);
  final bandHigh = Float64List(frames);
  var prev = Float64List(bins);
  var cur = Float64List(bins);

  for (var f = 0; f < frames; f++) {
    final off = f * _hop;
    var energy = 0.0;
    for (var i = 0; i < _fftSize; i++) {
      final v = samples[off + i] / 32768.0;
      energy += v * v;
      re[i] = v * window[i];
      im[i] = 0;
    }
    rmsDb[f] = 10 * math.log(energy / _fftSize + 1e-12) / math.ln10;
    _fft(re, im);
    var flux = 0.0;
    var lowFlux = 0.0;
    var pLow = 0.0, pMid = 0.0, pHigh = 0.0;
    for (var b = 1; b < bins; b++) {
      final power = re[b] * re[b] + im[b] * im[b];
      if (b < lowBin) {
        pLow += power;
      } else if (b < midBin) {
        pMid += power;
      } else {
        pHigh += power;
      }
      if (b >= topBin) continue;
      // Logarithm: a kick hit and a hi-hat hit must count for how much
      // they grow, not for how loud they are in absolute terms.
      final mag = math.log(1 + 100 * math.sqrt(power));
      cur[b] = mag;
      final d = mag - prev[b];
      if (d > 0) {
        flux += d;
        if (b < lowBin) lowFlux += d;
      }
    }
    onset[f] = flux;
    lowOnset[f] = lowFlux;
    bandLow[f] = pLow;
    bandMid[f] = pMid;
    bandHigh[f] = pHigh;
    final t = prev;
    prev = cur;
    cur = t;
  }

  // Where there's music: above -50 dBFS and within 35 dB of the loudest
  // point, so even a quiet master has its start and its end.
  var peak = -120.0;
  for (final v in rmsDb) {
    if (v > peak) peak = v;
  }
  final threshold = math.max(-50.0, peak - 35);
  var first = 0;
  while (first < frames - 1 && rmsDb[first] < threshold) {
    first++;
  }
  var last = frames - 1;
  while (last > first && rmsDb[last] < threshold) {
    last--;
  }
  final musicStart = first / fps;
  final musicEnd = (last * _hop + _fftSize) / analysisRate;

  // The novelty signal, cleaned of its local mean: only what sticks out
  // remains, that is the onsets.
  final novelty = _detrend(onset, (fps * 0.5).round());

  // Tempo: the autocorrelation between 60 and 200 BPM, weighted toward 120
  // as all detectors do, otherwise half and double are equivalent.
  final minLag = (60 * fps / 200).floor();
  final maxLag = (60 * fps / 60).ceil();
  final ac = Float64List(maxLag + 2);
  for (var lag = minLag; lag <= maxLag + 1; lag++) {
    var s = 0.0;
    for (var i = first; i + lag <= last; i++) {
      s += novelty[i] * novelty[i + lag];
    }
    ac[lag] = s / (last - first - lag + 1).clamp(1, 1 << 30);
  }
  var bestLag = minLag;
  var bestScore = -double.infinity;
  for (var lag = minLag + 1; lag <= maxLag; lag++) {
    // Only real peaks.
    if (ac[lag] < ac[lag - 1] || ac[lag] < ac[lag + 1]) continue;
    final bpm = 60 * fps / lag;
    final prior = math.exp(
      -0.5 * math.pow(math.log(bpm / 120) / math.ln2 / 0.8, 2),
    );
    final score = ac[lag] * prior;
    if (score > bestScore) {
      bestScore = score;
      bestLag = lag;
    }
  }
  // Fraction of a frame: parabolic interpolation on the peak.
  final a = ac[bestLag - 1], b = ac[bestLag], c = ac[bestLag + 1];
  final denom = a - 2 * b + c;
  var period = bestLag + (denom == 0 ? 0 : 0.5 * (a - c) / denom);
  // Half tempo: rap and trap are often read at 70 instead of 140, because
  // the snare falls on every other beat. Below 90, if the double repeats
  // almost as strongly, the real tempo is the double: "Illegal" by
  // PinkPantheress came out at 70.7 instead of 141.
  if (60 * fps / period < 90 && _at(ac, period / 2) >= 0.5 * b) {
    period /= 2;
  }

  // How far the peak stands out from the other correlations: the
  // confidence.
  final values = [for (var l = minLag; l <= maxLag; l++) ac[l]]..sort();
  final median = values[values.length ~/ 2];
  final top = values.last;
  final confidence = top <= 0
      ? 0.0
      : ((b - median) / (top.abs() + 1e-9)).clamp(0.0, 1.0);

  // Phase: the comb with that period that collects the most onsets.
  var bestPhase = 0.0;
  var bestSum = -double.infinity;
  for (var ph = 0.0; ph < period; ph += 0.25) {
    var s = 0.0;
    for (var t = first + ph; t < last; t += period) {
      s += _at(novelty, t);
    }
    if (s > bestSum) {
      bestSum = s;
      bestPhase = first + ph;
    }
  }
  // Refinement: the real peak near each beat of the grid, then a line
  // through all of them. The period from the autocorrelation has a small
  // error that accumulates beat after beat: over three minutes it's tens
  // of milliseconds, and a beat-matched mix hears all of them. The line
  // instead spreads them out: no beat is off by more than the others.
  var fitPeriod = period;
  var fitPhase = bestPhase;
  for (var pass = 0; pass < 2; pass++) {
    final ks = <double>[];
    final ts = <double>[];
    final kFirst = ((first - fitPhase) / fitPeriod).ceil();
    for (var k = kFirst; fitPhase + k * fitPeriod < last; k++) {
      final c = fitPhase + k * fitPeriod;
      final lo = (c - fitPeriod / 4).floor().clamp(1, frames - 2);
      final hi = (c + fitPeriod / 4).ceil().clamp(1, frames - 2);
      var m = lo;
      for (var i = lo; i <= hi; i++) {
        if (novelty[i] > novelty[m]) m = i;
      }
      if (novelty[m] <= 0) continue;
      // The peak between two frames, from the parabola on the three
      // neighbors.
      final y0 = novelty[m - 1], y1 = novelty[m], y2 = novelty[m + 1];
      final d = y0 - 2 * y1 + y2;
      ks.add(k.toDouble());
      ts.add(m + (d == 0 ? 0 : 0.5 * (y0 - y2) / d));
    }
    if (ks.length < 8) break;
    final n = ks.length;
    final mk = ks.reduce((a, b) => a + b) / n;
    final mt = ts.reduce((a, b) => a + b) / n;
    var num = 0.0, den = 0.0;
    for (var i = 0; i < n; i++) {
      num += (ks[i] - mk) * (ts[i] - mt);
      den += (ks[i] - mk) * (ks[i] - mk);
    }
    fitPeriod = num / den;
    fitPhase = mt - fitPeriod * mk;
  }
  final finalBpm = 60 * fps / fitPeriod;

  // The first beat of the grid, brought back to the start of the track.
  var firstBeatFrame = fitPhase;
  while (firstBeatFrame - fitPeriod >= 0) {
    firstBeatFrame -= fitPeriod;
  }
  while (firstBeatFrame < 0) {
    firstBeatFrame += fitPeriod;
  }
  // The frame is measured from the start of its window; the onset sits
  // about in the middle.
  final firstBeat = (firstBeatFrame * _hop + _fftSize / 2) / analysisRate;

  // The downbeat: among the four beats, the one with the strongest kick.
  final low = _detrend(lowOnset, (fps * 0.5).round());
  final sums = List<double>.filled(4, 0);
  var k = 0;
  for (var t = firstBeatFrame; t < last; t += fitPeriod, k++) {
    if (t < first) continue;
    sums[k % 4] += _at(low, t);
  }
  var downbeat = 0;
  for (var i = 1; i < 4; i++) {
    if (sums[i] > sums[downbeat]) downbeat = i;
  }

  // The loudness second by second, from the same measure as the end of the
  // music.
  final seconds = (frames / fps).floor();
  final energy = <double>[
    for (var sec = 0; sec < seconds; sec++)
      () {
        final a = (sec * fps).floor(), b = ((sec + 1) * fps).floor();
        var p = 0.0;
        for (var i = a; i < b && i < frames; i++) {
          p += math.pow(10, rmsDb[i] / 10);
        }
        return 10 * math.log(p / (b - a) + 1e-12) / math.ln10;
      }(),
  ];

  // The features for phrases, at half a second: the power average of each
  // band, and that of the onsets. Power is divided by that of a full
  // window, so the dB are those of a full-scale signal.
  final step = fps / BeatGrid.featureRate;
  final count = (frames / step).floor();
  const norm = 1 / (_fftSize * _fftSize / 4.0);
  double db(double p) => 10 * math.log(p + 1e-10) / math.ln10;
  final features = <double>[];
  for (var k = 0; k < count; k++) {
    final a = (k * step).floor(),
        b = math.min(frames, ((k + 1) * step).floor());
    var l = 0.0, m = 0.0, h = 0.0, o = 0.0;
    for (var i = a; i < b; i++) {
      l += bandLow[i];
      m += bandMid[i];
      h += bandHigh[i];
      o += onset[i];
    }
    final n = math.max(1, b - a);
    features
      ..add(db(l / n * norm))
      ..add(db(m / n * norm))
      ..add(db(h / n * norm))
      ..add(10 * math.log(o / n + 1e-3) / math.ln10);
  }

  // The envelope for the blobs: for the lows the peak and not the average,
  // because a kick lasts less than a frame and would be lost in the
  // average; for the onsets above the lows the average, which says how
  // dense the stretch is.
  final envStep = fps / BeatGrid.envelopeRate;
  final envCount = (frames / envStep).floor();
  final envelope = <double>[];
  for (var k = 0; k < envCount; k++) {
    final a = (k * envStep).floor(),
        b = math.min(frames, math.max(a + 1, ((k + 1) * envStep).floor()));
    var l = 0.0, o = 0.0;
    for (var i = a; i < b; i++) {
      if (bandLow[i] > l) l = bandLow[i];
      o += math.max(0.0, onset[i] - lowOnset[i]);
    }
    envelope
      ..add(db(l * norm))
      ..add(10 * math.log(o / (b - a) + 1e-3) / math.ln10);
  }

  return BeatGrid(
    bpm: finalBpm,
    energy: energy,
    firstBeat: firstBeat,
    downbeat: downbeat,
    musicStart: musicStart,
    musicEnd: musicEnd,
    confidence: confidence,
    features: features,
    envelope: envelope,
  );
}

/// The value of [x] at a fractional position, interpolated.
double _at(Float64List x, double t) {
  final i = t.floor();
  if (i < 0 || i + 1 >= x.length) return 0;
  final f = t - i;
  return x[i] * (1 - f) + x[i + 1] * f;
}

/// [x] minus its moving average, and never below zero.
Float64List _detrend(Float64List x, int radius) {
  final out = Float64List(x.length);
  var sum = 0.0;
  var count = 0;
  var lo = 0, hi = -1;
  for (var i = 0; i < x.length; i++) {
    while (hi < i + radius && hi + 1 < x.length) {
      hi++;
      sum += x[hi];
      count++;
    }
    while (lo < i - radius) {
      sum -= x[lo];
      lo++;
      count--;
    }
    final v = x[i] - sum / count;
    out[i] = v > 0 ? v : 0;
  }
  return out;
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
    for (var i = 0; i < n; i += len) {
      var cr = 1.0, ci = 0.0;
      for (var k = 0; k < len ~/ 2; k++) {
        final ur = re[i + k], ui = im[i + k];
        final xr = re[i + k + len ~/ 2], xi = im[i + k + len ~/ 2];
        final vr = xr * cr - xi * ci;
        final vi = xr * ci + xi * cr;
        re[i + k] = ur + vr;
        im[i + k] = ui + vi;
        re[i + k + len ~/ 2] = ur - vr;
        im[i + k + len ~/ 2] = ui - vi;
        final ncr = cr * wr - ci * wi;
        ci = cr * wi + ci * wr;
        cr = ncr;
      }
    }
  }
}
