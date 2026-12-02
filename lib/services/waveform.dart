import 'dart:math' as math;

import 'beat_analysis.dart';

/// How many values per second the wave from [waveformOf] has.
const double waveformRate = 8;

/// A track's wave for the progress bar: [waveformRate] values per
/// second, 0-1, from start to end.
///
/// The average volume is no use: in today's compressed tracks, between
/// medium and loud there are 2-5 dB, and the wave came out all at the same
/// height. What really changes is the bass, which vanishes in the breaks
/// and in the empty verses: sections are read from it (weighted more than
/// mids and highs, and measured between the quietest and the loudest point
/// of the track). Inside each section, if there is the 30-per-second
/// envelope ([BeatGrid.envelope]), the hits of that instant: the kick
/// beating or not, the snare and hi-hat attacks. It comes from the AutoMix
/// analysis; empty for analyses without features.
List<double> waveformOf(BeatGrid grid, {List<double>? envelope}) {
  final b = bandsOf(grid);
  if (b == null) return const [];
  final n = b.low.length;
  final duration = n / BeatGrid.featureRate;
  // The sections: bass for six tenths, mids and highs for the rest, over
  // the second and a half around.
  final midHigh = _norm(
    [
      for (var i = 0; i < n; i++)
        _sumDb(
          grid.features[i * BeatGrid.featureDims + 1],
          grid.features[i * BeatGrid.featureDims + 2],
        ),
    ],
    0.15,
    0.95,
    1,
  );
  final lowN = _norm(b.lowDb, 0.15, 0.95, 1);
  final count = (duration * waveformRate).floor();
  final env = envelope;
  final hasEnv = env != null && env.length >= BeatGrid.envelopeDims * 30;
  List<double>? hits, air;
  if (hasEnv) {
    const dims = BeatGrid.envelopeDims;
    final m = env.length ~/ dims;
    hits = _norm([for (var i = 0; i < m; i++) env[i * dims]], 0.1, 0.99, 1);
    air = _norm([for (var i = 0; i < m; i++) env[i * dims + 1]], 0.1, 0.99, 1);
  }
  return [
    for (var k = 0; k < count; k++)
      () {
        final c = (k + 0.5) / waveformRate;
        final base = math
            .pow(
              0.6 * _mean(lowN, BeatGrid.featureRate, c - 0.75, c + 0.75) +
                  0.4 *
                      _mean(midHigh, BeatGrid.featureRate, c - 0.75, c + 0.75),
              1.8,
            )
            .toDouble();
        if (hits == null || air == null) return base;
        const rate = BeatGrid.envelopeRate;
        final local = math.max(1e-6, _max(hits, rate, c - 0.75, c + 0.75));
        final tex = _at(hits, rate, c) / local;
        return (base * (0.45 + 0.4 * tex + 0.15 * _at(air, rate, c))).clamp(
          0.0,
          1.0,
        );
      }(),
  ];
}

/// Bass, mids and highs of the track over time, 0-1, at
/// [BeatGrid.featureRate] values per second: for the bar during the mix,
/// where each one rises and falls as AutoMix lets it through.
({List<double> low, List<double> mid, List<double> high, List<double> lowDb})?
bandsOf(BeatGrid grid) {
  const dims = BeatGrid.featureDims;
  final f = grid.features;
  final n = f.length ~/ dims;
  if (n < 4) return null;
  List<double> band(int k) => [for (var i = 0; i < n; i++) f[i * dims + k]];
  final low = band(0);
  return (
    low: _norm(low, 0.15, 0.95, 1.7),
    mid: _norm(band(1), 0.15, 0.95, 1.7),
    high: _norm(band(2), 0.15, 0.95, 1.7),
    lowDb: low,
  );
}

double _sumDb(double a, double b) =>
    10 *
    math.log(math.pow(10, a / 10) + math.pow(10, b / 10) + 1e-12) /
    math.ln10;

double _pct(List<double> v, double q) {
  final s = [...v]..sort();
  return s[((s.length - 1) * q).round()];
}

/// [v] (in dB) between its [lo]-th and its [hi]-th percentile, at
/// 0-1, with the [gamma] curve that widens the differences at the top. At
/// least 6 dB of spread: in an almost still band half a dB of noise would
/// become a full-height wave.
List<double> _norm(List<double> v, double lo, double hi, double gamma) {
  if (v.isEmpty) return const [];
  final b = _pct(v, hi);
  // Anchored at the top: in an all-the-same track the loud parts stay
  // high, they do not drop to the middle.
  final a = math.min(_pct(v, lo), b - 6.0);
  final span = b - a;
  return [
    for (final x in v)
      math.pow(((x - a) / span).clamp(0.0, 1.0), gamma).toDouble(),
  ];
}

double _at(List<double> v, double rate, double sec) {
  final x = (sec * rate).clamp(0.0, v.length - 1.0);
  final i = x.floor();
  final j = math.min(i + 1, v.length - 1);
  return v[i] + (v[j] - v[i]) * (x - i);
}

(int, int) _span(int n, double rate, double a, double b) {
  final i0 = (a * rate).floor().clamp(0, n - 1);
  final i1 = math.max(i0 + 1, (b * rate).ceil()).clamp(1, n);
  return (i0, i1);
}

double _mean(List<double> v, double rate, double a, double b) {
  final (i0, i1) = _span(v.length, rate, a, b);
  var s = 0.0;
  for (var i = i0; i < i1; i++) {
    s += v[i];
  }
  return s / (i1 - i0);
}

double _max(List<double> v, double rate, double a, double b) {
  final (i0, i1) = _span(v.length, rate, a, b);
  var m = 0.0;
  for (var i = i0; i < i1; i++) {
    if (v[i] > m) m = v[i];
  }
  return m;
}
