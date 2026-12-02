import 'dart:math' as math;

import 'key_analysis.dart';

/// What a song looks like to whoever mixes it: tempo and key.
class MixTraits {
  final double bpm;
  final MusicalKey? key;

  const MixTraits(this.bpm, [this.key]);
}

/// How much it costs to go from [a] to [b], 0-1: half tempo, half
/// key.
///
/// Tempo is also compared at double and half: a song at 87 and one at 174
/// beat together. Eight percent difference is already the maximum: beyond
/// that, AutoMix can no longer keep them in time. Key counts on the Camelot
/// wheel, and little when the estimate is uncertain: a wrong key
/// must not push a song to the end of the playlist.
double transitionCost(MixTraits a, MixTraits b) {
  var d = double.infinity;
  for (final f in const [1.0, 2.0, 0.5]) {
    d = math.min(d, (math.log(b.bpm * f / a.bpm)).abs());
  }
  final tempo = (d / math.log(1.08)).clamp(0.0, 1.0);
  final ka = a.key, kb = b.key;
  double key;
  if (ka == null || kb == null) {
    key = 0.5;
  } else {
    final trust = math.min(ka.confidence, kb.confidence);
    // Below a confidence of 0.05 the key is worth almost nothing; from 0.15
    // up it counts in full.
    final w = ((trust - 0.05) / 0.1).clamp(0.0, 1.0);
    key = 0.5 + (ka.distanceTo(kb) - 0.5) * w;
  }
  return 0.55 * tempo + 0.45 * key;
}

/// The order in which to play [traits] so the transitions flow: indices
/// into the starting list.
///
/// The first stays first: it's the song you chose to open with. Then each
/// step goes to the nearest song among those left, and the path
/// is improved by reversing segments while there's a gain (2-opt): the same
/// method as the traveling salesman problem, which is the same question
/// here. Songs without analysis ([traits] null) stay at the end, in the
/// order they were in.
List<int> smartOrder(List<MixTraits?> traits) {
  final known = [
    for (var i = 0; i < traits.length; i++)
      if (traits[i] != null) i,
  ];
  final unknown = [
    for (var i = 0; i < traits.length; i++)
      if (traits[i] == null) i,
  ];
  if (known.length < 3) return [...known, ...unknown];

  double cost(int a, int b) => transitionCost(traits[a]!, traits[b]!);

  // The nearest, at each step.
  final path = [known.first];
  final left = known.sublist(1).toSet();
  while (left.isNotEmpty) {
    final from = path.last;
    var best = left.first;
    for (final c in left) {
      if (cost(from, c) < cost(from, best)) best = c;
    }
    path.add(best);
    left.remove(best);
  }

  // 2-opt on an open path, first song fixed: segment [i, j] is reversed
  // if the two new transitions cost less than the two old ones.
  var improved = true;
  var rounds = 0;
  while (improved && rounds++ < 50) {
    improved = false;
    for (var i = 1; i < path.length - 1; i++) {
      for (var j = i + 1; j < path.length; j++) {
        final before =
            cost(path[i - 1], path[i]) +
            (j + 1 < path.length ? cost(path[j], path[j + 1]) : 0);
        final after =
            cost(path[i - 1], path[j]) +
            (j + 1 < path.length ? cost(path[i], path[j + 1]) : 0);
        if (after + 1e-9 < before) {
          final rev = path.sublist(i, j + 1).reversed.toList();
          path.setRange(i, j + 1, rev);
          improved = true;
        }
      }
    }
  }
  return [...path, ...unknown];
}

/// The total cost of the transitions in an order: for tests and to say
/// how much it improved.
double pathCost(List<MixTraits?> traits, List<int> order) {
  var sum = 0.0;
  for (var i = 1; i < order.length; i++) {
    final a = traits[order[i - 1]], b = traits[order[i]];
    if (a != null && b != null) sum += transitionCost(a, b);
  }
  return sum;
}
