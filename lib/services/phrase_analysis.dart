import 'dart:math' as math;

import 'beat_analysis.dart';

/// What part of a track a stretch between two phrase boundaries is. Coarse,
/// from loudness and lows alone: a mix doesn't need to know whether it's a
/// verse or a chorus, it needs to know whether it's made for entering (the
/// intro), for leaving (the outro), whether it's an empty moment (the
/// break) or the full track.
enum SectionKind { intro, body, breakdown, outro }

/// By how many dB a full section must rise, compared to the one before, to
/// be a "drop": the moment the track explodes, where a DJ drops the bass
/// swap.
const double dropRiseDb = 4;

/// A stretch of the track between two phrase boundaries.
class Section {
  /// Where it starts and ends, in seconds of the grid it comes from.
  final double start;
  final double end;

  /// The same, in bars from the first downbeat of the music.
  final int fromBar;
  final int toBar;

  final SectionKind kind;

  /// The average loudness, in dB, and how much it rises compared to the
  /// previous section.
  final double level;
  final double rise;

  const Section({
    required this.start,
    required this.end,
    required this.fromBar,
    required this.toBar,
    required this.kind,
    required this.level,
    required this.rise,
  });

  int get bars => toBar - fromBar;

  bool get isDrop => kind == SectionKind.body && rise >= dropRiseDb;
}

/// The phrases and sections of a track, on its beat grid.
///
/// A DJ doesn't start a mix at random: they start it on the "1" of a
/// phrase, the first downbeat of a group of 8, 16 or 32 bars, because
/// that's where the music itself changes: the drums come in, the chorus
/// starts, the outro begins. The two phrases, the one ending and the one
/// starting, coincide, and the mix sounds as if it were written.
///
/// Boundaries are found with Foote's novelty: for each bar a feature
/// vector (lows, mids, highs, onsets, loudness), the matrix of how much
/// each bar resembles every other, and a "checkerboard kernel" that slides
/// along the diagonal and lights up where the bars before resemble each
/// other, the bars after do too, but the two groups don't resemble each
/// other. Then each peak is snapped to the nearest 8-bar phrase, counted
/// from the first downbeat of the music (or with the offset most
/// boundaries agree on: a track with two bars of pick-up has its phrases
/// shifted by two).
class PhraseMap {
  /// The first downbeat of the music, from which bars are counted.
  final double origin;

  /// How long a bar lasts.
  final double bar;

  /// How many whole bars there are between [origin] and the end of the
  /// music.
  final int bars;

  /// The offset of the 8-bar phrases, in bars from [origin] (0-7).
  final int offset;

  /// The boundaries found, in bars from [origin], in order. The first is
  /// always 0, the start of the music.
  final List<int> boundaryBars;

  final List<Section> sections;

  /// Whether the phrases really come from the audio. False for grids
  /// without features: then the mix uses the usual four-bar phrases.
  final bool phrased;

  const PhraseMap({
    required this.origin,
    required this.bar,
    required this.bars,
    required this.offset,
    required this.boundaryBars,
    required this.sections,
    required this.phrased,
  });

  /// No phrases: the grid has no features.
  factory PhraseMap.none(BeatGrid g) => PhraseMap(
    origin: g.barAtOrAfter(g.musicStart - 0.05),
    bar: g.barLength,
    bars: 0,
    offset: 0,
    boundaryBars: const [0],
    sections: const [],
    phrased: false,
  );

  double timeOf(int k) => origin + k * bar;

  /// The boundaries found, in seconds.
  List<double> get boundaries => [for (final b in boundaryBars) timeOf(b)];

  /// The (fractional) bar of [t].
  double barOf(double t) => (t - origin) / bar;

  bool _onGrid(double t, int every) {
    final k = barOf(t);
    final r = k.roundToDouble();
    if ((k - r).abs() > 1e-3) return false;
    return (r.toInt() - offset) % every == 0;
  }

  bool _detected(double t) {
    final k = barOf(t);
    return boundaryBars.any((b) => (b - k).abs() < 1e-3);
  }

  /// What kind of point [t] is, for the log: a boundary found, the "1" of
  /// an 8- or 4-bar phrase, or any bar.
  String levelOf(double t) {
    if (!phrased) return 'no phrase analysis';
    if (_detected(t)) return 'section boundary';
    if (_onGrid(t, 8)) return '8-bar phrase';
    if (_onGrid(t, 4)) return '4-bar phrase';
    return 'bar';
  }

  /// The phrase point nearest to [t] that [ok] accepts: first a boundary
  /// found within two bars, then the "1" of an 8-bar phrase within two,
  /// then that of a 4-bar phrase within one. At equal distance, the
  /// earlier one. Null if none fits: then [t] stays.
  double? nearest(double t, {required bool Function(double) ok}) {
    if (!phrased) return null;
    final k = barOf(t);
    double? pick(Iterable<int> candidates, double reach) {
      final near =
          [
            for (final c in candidates)
              if ((c - k).abs() <= reach + 1e-6 && ok(timeOf(c))) c,
          ]..sort((a, b) {
            final d = (a - k).abs().compareTo((b - k).abs());
            return d != 0 ? d : a.compareTo(b);
          });
      return near.isEmpty ? null : timeOf(near.first);
    }

    Iterable<int> grid(int every) sync* {
      final from = (k - 3).floor(), to = (k + 3).ceil();
      for (var c = from; c <= to; c++) {
        if (c >= 0 && c <= bars && (c - offset) % every == 0) yield c;
      }
    }

    return pick(boundaryBars, 2) ?? pick(grid(8), 2) ?? pick(grid(4), 1);
  }

  /// The first phrase point from [t] onward: a boundary found or the "1"
  /// of an 8-bar phrase. Null past the last bar.
  double? atOrAfter(double t) {
    if (!phrased) return null;
    final k = barOf(t) - 1e-6;
    int? best;
    for (final b in boundaryBars) {
      if (b >= k && (best == null || b < best)) best = b;
    }
    var g = k.ceil();
    while ((g - offset) % 8 != 0) {
      g++;
    }
    if (g <= bars && (best == null || g < best)) best = g;
    return best == null ? null : timeOf(best);
  }

  /// The last phrase point from [t] backward, within [reach] bars: a
  /// boundary found or the "1" of an 8-bar phrase, and if there's none,
  /// that of a 4-bar phrase, which always exists within four bars. Null
  /// before the start of the music.
  double? atOrBefore(double t, {int reach = 4}) {
    if (!phrased) return null;
    final k = barOf(t) + 1e-6;
    int? best;
    for (final b in boundaryBars) {
      if (b <= k && b >= k - reach && (best == null || b > best)) best = b;
    }
    int? onGrid(int every) {
      var g = k.floor();
      while (g >= 0 && (g - offset) % every != 0) {
        g--;
      }
      return g >= 0 && g >= k - reach ? g : null;
    }

    final g8 = onGrid(8);
    if (g8 != null && (best == null || g8 > best)) best = g8;
    best ??= onGrid(4);
    return best == null ? null : timeOf(best);
  }

  /// The section that contains [t].
  Section? sectionAt(double t) {
    for (final s in sections) {
      if (t >= s.start - 1e-6 && t < s.end - 1e-6) return s;
    }
    return null;
  }

  /// Where the outro starts: the first of the quiet sections at the end of
  /// the track. Null if the track ends full.
  double? get outroStart {
    double? from;
    for (final s in sections.reversed) {
      if (s.kind != SectionKind.outro) break;
      from = s.start;
    }
    return from;
  }

  /// Where the intro ends, that is where the track kicks in: the end of the
  /// quiet sections at the start, or, if the track already starts full, the
  /// first drop within the first 64 bars. Null if there's neither.
  double? get introEnd {
    if (sections.isEmpty) return null;
    if (sections.first.kind == SectionKind.intro) {
      for (final s in sections) {
        if (s.kind != SectionKind.intro) return s.start;
      }
      return null;
    }
    for (final s in sections.skip(1)) {
      if (s.fromBar > 64) break;
      if (s.isDrop) return s.start;
    }
    return null;
  }

  /// How much the track rises where the intro ends, in dB.
  double? get introRise {
    final e = introEnd;
    if (e == null) return null;
    return sectionAt(e)?.rise;
  }

  /// The sections on one line, for the log: `intro@0.5 body@32.5(+6) ...`.
  String describe() {
    if (!phrased) return 'no phrases';
    final parts = [
      for (final s in sections)
        '${s.kind.name}@${s.start.toStringAsFixed(1)}'
            '${s.rise >= 1 ? '(+${s.rise.toStringAsFixed(0)})' : ''}',
    ];
    return '8-bar phrases offset by $offset, ${parts.join(' ')}';
  }
}

/// The phrases and sections of [g]. Without features, none.
PhraseMap analyzePhrases(BeatGrid g) {
  final none = PhraseMap.none(g);
  if (g.features.isEmpty || g.musicEnd <= g.musicStart) return none;
  final origin = none.origin;
  final bar = g.barLength;
  final n = ((g.musicEnd - origin) / bar).floor();
  // Fewer than sixteen bars: no phrases to look for.
  if (n < 16) return none;
  final feats = barFeatures(g, origin: origin, bars: n);
  final novelty = footeNovelty(feats);
  final peaks = pickBoundaries(novelty);
  final offset = phraseOffset(peaks, novelty);
  final bounds = snapBoundaries(peaks, offset: offset, bars: n);

  final levels = <double>[];
  final lows = <double>[];
  final starts = <double>[];
  final ends = <double>[];
  for (var i = 0; i < bounds.length; i++) {
    final a = bounds[i];
    final b = i + 1 < bounds.length ? bounds[i + 1] : n;
    levels.add(
      g.levelBetween(origin + a * bar, origin + b * bar) ??
          _bandLevel(feats.sublist(a, b)),
    );
    var low = 0.0;
    for (var k = a; k < b; k++) {
      low += feats[k][0];
    }
    lows.add(low / (b - a));
    starts.add(a / n);
    ends.add(b / n);
  }
  final typical = g.medianLevel ?? _median(levels);
  final typicalLow = _median([for (final f in feats) f[0]]);
  final kinds = labelSections(
    levels,
    lows,
    typical: typical,
    typicalLow: typicalLow,
    starts: starts,
    ends: ends,
  );
  return PhraseMap(
    origin: origin,
    bar: bar,
    bars: n,
    offset: offset,
    boundaryBars: bounds,
    phrased: true,
    sections: [
      for (var i = 0; i < bounds.length; i++)
        Section(
          fromBar: bounds[i],
          toBar: i + 1 < bounds.length ? bounds[i + 1] : n,
          start: origin + bounds[i] * bar,
          end: origin + (i + 1 < bounds.length ? bounds[i + 1] : n) * bar,
          kind: kinds[i],
          level: levels[i],
          rise: i == 0 ? 0 : levels[i] - levels[i - 1],
        ),
    ],
  );
}

/// One vector per bar: the track's [BeatGrid.featureDims] features, and
/// the loudness second by second if present, averaged over the bar
/// (weighted by how much of each frame falls inside it).
List<List<double>> barFeatures(
  BeatGrid g, {
  required double origin,
  required int bars,
}) {
  const dims = BeatGrid.featureDims;
  const rate = BeatGrid.featureRate;
  final frames = g.features.length ~/ dims;
  final bar = g.barLength;
  // The mean of a series at step [step] between [from] and [to], per
  // column.
  double mean(double from, double to, int count, double Function(int) at) {
    var sum = 0.0, weight = 0.0;
    final a = math.max(0, from.floor()), b = math.min(count, to.ceil());
    for (var i = a; i < b; i++) {
      final w = math.min(to, i + 1.0) - math.max(from, i.toDouble());
      if (w <= 0) continue;
      sum += at(i) * w;
      weight += w;
    }
    return weight == 0 ? -100 : sum / weight;
  }

  return [
    for (var k = 0; k < bars; k++)
      [
        for (var d = 0; d < dims; d++)
          mean(
            (origin + k * bar) * rate,
            (origin + (k + 1) * bar) * rate,
            frames,
            (i) => g.features[i * dims + d],
          ),
        if (g.energy.isNotEmpty)
          mean(
            origin + k * bar,
            origin + (k + 1) * bar,
            g.energy.length,
            (i) => g.energy[i],
          ),
      ],
  ];
}

/// Foote's novelty between a bar and the previous one, for each bar.
///
/// Each feature is measured in "how much it moves in the track": divided by
/// its standard deviation, but never by less than [floor] dB, since a flat
/// track has half-decibel variations that, magnified, would look like
/// sections. Then, for each bar i, the checkerboard kernel [halfWidth] bars
/// wide on each side: the average distance between the bars before and
/// those after, minus the average distance within each of the two blocks,
/// weighted by a Gaussian that counts the bars near the boundary more. The
/// result is zero where the track continues as it was, and grows where it
/// changes.
List<double> footeNovelty(
  List<List<double>> bars, {
  int halfWidth = 8,
  double floor = 1.5,
}) {
  final n = bars.length;
  final out = List<double>.filled(n, 0);
  if (n < 4) return out;
  final d = bars.first.length;
  final z = List.generate(n, (_) => List<double>.filled(d, 0));
  for (var j = 0; j < d; j++) {
    var mean = 0.0;
    for (final b in bars) {
      mean += b[j];
    }
    mean /= n;
    var v = 0.0;
    for (final b in bars) {
      v += (b[j] - mean) * (b[j] - mean);
    }
    final scale = math.max(math.sqrt(v / n), floor);
    for (var i = 0; i < n; i++) {
      z[i][j] = (bars[i][j] - mean) / scale;
    }
  }
  final dist = List.generate(n, (_) => List<double>.filled(n, 0));
  for (var a = 0; a < n; a++) {
    for (var b = a + 1; b < n; b++) {
      var s = 0.0;
      for (var j = 0; j < d; j++) {
        final x = z[a][j] - z[b][j];
        s += x * x;
      }
      dist[a][b] = dist[b][a] = math.sqrt(s);
    }
  }
  for (var i = 2; i <= n - 2; i++) {
    final w = math.min(halfWidth, math.min(i, n - i));
    final sigma = math.max(1.0, w / 2);
    // The weight of a bar [k] bars from the boundary (half a bar more: the
    // boundary sits between two bars).
    double g(int k) => math.exp(-0.5 * math.pow((k + 0.5) / sigma, 2));
    var cross = 0.0, cw = 0.0, within = 0.0, ww = 0.0;
    for (var a = i - w; a < i; a++) {
      final ga = g(i - 1 - a);
      for (var b = i; b < i + w; b++) {
        final wt = ga * g(b - i);
        cross += wt * dist[a][b];
        cw += wt;
      }
      for (var a2 = a + 1; a2 < i; a2++) {
        final wt = ga * g(i - 1 - a2);
        within += wt * dist[a][a2];
        ww += wt;
      }
    }
    for (var b = i; b < i + w; b++) {
      for (var b2 = b + 1; b2 < i + w; b2++) {
        final wt = g(b - i) * g(b2 - i);
        within += wt * dist[b][b2];
        ww += wt;
      }
    }
    out[i] = cross / cw - (ww == 0 ? 0 : within / ww);
  }
  return out;
}

/// The novelty peaks: the bars where the track really changes.
///
/// A peak is the maximum within a radius of [radius] bars (two boundaries
/// less than four bars apart aren't two sections) and exceeds both
/// [minNovelty] (a real change, not the breathing of a flat track) and
/// [relative] of the highest peak (in a very contrasted track, the minor
/// changes aren't sections).
List<int> pickBoundaries(
  List<double> novelty, {
  double minNovelty = 1.0,
  double relative = 0.3,
  int radius = 3,
}) {
  final n = novelty.length;
  if (n == 0) return const [];
  final top = novelty.reduce(math.max);
  final threshold = math.max(minNovelty, relative * top);
  return [
    for (var i = 1; i < n; i++)
      if (novelty[i] >= threshold &&
          [
            for (
              var j = math.max(0, i - radius);
              j <= math.min(n - 1, i + radius);
              j++
            )
              if (j != i) j,
          ].every(
            (j) =>
                novelty[i] > novelty[j] || (novelty[i] == novelty[j] && i < j),
          ))
        i,
  ];
}

/// The offset of the 8-bar phrases that the boundaries agree on.
///
/// Each boundary votes for its remainder modulo 8, weighted by its novelty
/// (and half a vote to the two neighboring remainders: a boundary found one
/// bar off is common). Zero (phrases counted from the first downbeat of the
/// music, as almost all tracks are written) starts with the vote of the
/// strongest peak: a single boundary doesn't move it, moving it takes at
/// least two agreeing boundaries. On a tie, the smaller remainder: no
/// special case.
int phraseOffset(List<int> peaks, List<double> novelty) {
  if (peaks.isEmpty) return 0;
  final top = peaks.map((p) => novelty[p]).reduce(math.max);
  var best = 0;
  var bestScore = -double.infinity;
  for (var o = 0; o < 8; o++) {
    var score = o == 0 ? top : 0.0;
    for (final p in peaks) {
      final r = (p - o) % 8;
      score +=
          novelty[p] *
          (r == 0
              ? 1
              : (r == 1 || r == 7)
              ? 0.4
              : 0);
    }
    if (score > bestScore + 1e-9) {
      bestScore = score;
      best = o;
    }
  }
  return best;
}

/// The boundaries snapped to phrases: onto the "1" of an 8-bar phrase if
/// there's one within two bars, of a 4-bar one within one, otherwise where
/// they are. Zero is always there; of two boundaries less than four bars
/// apart, the first is kept.
List<int> snapBoundaries(
  List<int> peaks, {
  required int offset,
  required int bars,
}) {
  int? nearestOn(int p, int every, int reach) {
    final down = p - (p - offset) % every;
    final up = down + every;
    final q = (p - down) <= (up - p) ? down : up;
    return (q - p).abs() <= reach ? q : null;
  }

  final set = <int>{0};
  for (final p in peaks) {
    final q = nearestOn(p, 8, 2) ?? nearestOn(p, 4, 1) ?? p;
    if (q > 0 && q < bars) set.add(q);
  }
  final sorted = set.toList()..sort();
  final out = <int>[];
  for (final b in sorted) {
    if (out.isEmpty || b - out.last >= 4) out.add(b);
  }
  return out;
}

/// The kind of each section, from its loudness and its lows.
///
/// Quiet means a section at least 3 dB below the track's typical loudness,
/// or with the lows 8 dB below the usual (a kick that disappears is heard
/// even at full volume). The quiet sections at the start, up to the middle
/// of the track, are the intro; those at the end, from the middle on, the
/// outro; the other quiet ones are breaks; the rest is the full track.
/// [starts] and [ends] say where each section falls, as a fraction of the
/// track.
List<SectionKind> labelSections(
  List<double> levels,
  List<double> lows, {
  required double typical,
  required double typicalLow,
  required List<double> starts,
  required List<double> ends,
}) {
  final n = levels.length;
  final kinds = List<SectionKind>.filled(n, SectionKind.body);
  bool quiet(int i) => levels[i] <= typical - 3 || lows[i] <= typicalLow - 8;
  var intro = 0;
  while (intro < n - 1 && quiet(intro) && starts[intro] < 0.5) {
    kinds[intro] = SectionKind.intro;
    intro++;
  }
  var outro = n;
  while (outro - 1 > intro && quiet(outro - 1) && ends[outro - 1] > 0.5) {
    outro--;
    kinds[outro] = SectionKind.outro;
  }
  for (var i = intro; i < outro; i++) {
    if (quiet(i)) kinds[i] = SectionKind.breakdown;
  }
  return kinds;
}

double _median(List<double> v) {
  if (v.isEmpty) return 0;
  final s = [...v]..sort();
  return s[s.length ~/ 2];
}

/// The loudness of a stretch from the three bands alone, when the
/// second-by-second one is missing.
double _bandLevel(List<List<double>> bars) {
  var p = 0.0;
  for (final b in bars) {
    for (var j = 0; j < 3; j++) {
      p += math.pow(10, b[j] / 10);
    }
  }
  return 10 * math.log(p / math.max(1, bars.length) + 1e-12) / math.ln10;
}
