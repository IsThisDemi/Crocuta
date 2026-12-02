import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/services/beat_analysis.dart';
import 'package:crocuta/services/phrase_analysis.dart';

import 'sectioned_grid.dart';

/// Fake single-feature bars: [levels] for each group of [every] bars, in
/// a row.
List<List<double>> steps(List<double> levels, {int every = 16}) => [
  for (final l in levels)
    for (var i = 0; i < every; i++) [l],
];

void main() {
  test('boundaries fall where the energy changes, every 16 bars', () {
    final bars = steps([-10, -20, -10, -20]);
    final novelty = footeNovelty(bars);
    expect(pickBoundaries(novelty), [16, 32, 48]);
    // Inside a section the novelty is zero: the track continues as it was.
    expect(novelty[8], closeTo(0, 1e-9));
    expect(novelty[16], greaterThan(1));
  });

  test('a flat track has no sections, even with half a dB of breathing', () {
    final bars = [
      for (var i = 0; i < 64; i++) [-10.0 + (i % 3 == 0 ? 0.5 : 0)],
    ];
    expect(pickBoundaries(footeNovelty(bars)), isEmpty);
  });

  test('boundaries snap to the 1 of the 8-bar phrase', () {
    // Found one or two bars off: they go back onto the phrase.
    expect(snapBoundaries([15, 34, 47], offset: 0, bars: 64), [0, 16, 32, 48]);
    // Too far from the 8-bar phrase (three bars), but one bar from the
    // 4-bar phrase: there.
    expect(snapBoundaries([21], offset: 0, bars: 64), [0, 20]);
    // Two boundaries less than four bars apart: the first stays.
    expect(snapBoundaries([16, 18], offset: 0, bars: 64), [0, 16]);
  });

  test('the phrase offset is decided by the boundaries, zero is favored', () {
    final novelty = List<double>.filled(80, 0);
    for (final p in [18, 34, 50, 66]) {
      novelty[p] = 2;
    }
    // Four boundaries agreeing on two bars of pick-up: shifted phrases.
    expect(phraseOffset([18, 34, 50, 66], novelty), 2);
    // A single one doesn't move the count from the first downbeat.
    expect(phraseOffset([50], novelty), 0);
    expect(phraseOffset([], novelty), 0);
  });

  test('sections: intro, body, break, body, outro', () {
    final kinds = labelSections(
      [-20, -10, -18, -10, -20],
      [-30, -12, -28, -12, -30],
      typical: -10,
      typicalLow: -12,
      starts: [0, 16 / 112, 48 / 112, 64 / 112, 96 / 112],
      ends: [16 / 112, 48 / 112, 64 / 112, 96 / 112, 1],
    );
    expect(kinds, [
      SectionKind.intro,
      SectionKind.body,
      SectionKind.breakdown,
      SectionKind.body,
      SectionKind.outro,
    ]);
    // A track that starts and ends full: no intro and no outro.
    expect(
      labelSections(
        [-10, -18, -10],
        [-12, -12, -12],
        typical: -10,
        typicalLow: -12,
        starts: [0, 0.4, 0.6],
        ends: [0.4, 0.6, 1],
      ),
      [SectionKind.body, SectionKind.breakdown, SectionKind.body],
    );
    // Same loudness, but without a kick: it's a break all the same.
    expect(
      labelSections(
        [-10, -10, -10],
        [-12, -24, -12],
        typical: -10,
        typicalLow: -12,
        starts: [0, 0.4, 0.6],
        ends: [0.4, 0.6, 1],
      )[1],
      SectionKind.breakdown,
    );
  });

  test('a whole track: phrases, sections, end of the intro and outro', () {
    final g = sectionedGrid(sections: clubSong);
    final m = analyzePhrases(g);
    expect(m.phrased, isTrue);
    expect(m.offset, 0);
    expect(m.boundaryBars, [0, 16, 48, 64, 96]);
    expect(m.sections.map((s) => s.kind), [
      SectionKind.intro,
      SectionKind.body,
      SectionKind.breakdown,
      SectionKind.body,
      SectionKind.outro,
    ]);
    // In seconds: two-second bars from the first downbeat, at 0.5.
    expect(m.introEnd, closeTo(32.5, 1e-9));
    expect(m.outroStart, closeTo(192.5, 1e-9));
    expect(m.sections[1].isDrop, isTrue);
    expect(m.introRise, greaterThanOrEqualTo(dropRiseDb));
    expect(m.describe(), contains('outro@192.5'));
  });

  test('phrase points: nearest, forward, backward', () {
    final m = analyzePhrases(sectionedGrid(sections: clubSong));
    bool any(double _) => true;
    // One bar from a boundary found: the boundary.
    expect(m.nearest(34.5, ok: any), closeTo(32.5, 1e-9));
    // Between two boundaries, on an 8-bar phrase (bar 24 = 48.5 s).
    expect(m.nearest(50.5, ok: any), closeTo(48.5, 1e-9));
    expect(m.levelOf(48.5), '8-bar phrase');
    expect(m.levelOf(32.5), 'section boundary');
    // If the nearest one doesn't fit, none within the reach.
    expect(m.nearest(50.5, ok: (p) => p > 60), isNull);
    expect(m.atOrAfter(33), closeTo(48.5, 1e-9));
    // Backward: within four bars there's only the 4-bar phrase (bar 20);
    // within eight, the boundary at bar 16.
    expect(m.atOrBefore(47), closeTo(40.5, 1e-9));
    expect(m.atOrBefore(47, reach: 8), closeTo(32.5, 1e-9));
  });

  test('without features, no phrases: the mix stays as before', () {
    const g = BeatGrid(
      bpm: 120,
      firstBeat: 0.5,
      downbeat: 0,
      musicStart: 0.4,
      musicEnd: 200,
      confidence: 0.9,
      energy: [-10, -10, -10],
    );
    final m = analyzePhrases(g);
    expect(m.phrased, isFalse);
    expect(m.nearest(100, ok: (_) => true), isNull);
    expect(m.introEnd, isNull);
    expect(m.outroStart, isNull);
  });

  test('the features round-trip through json, at half a decibel', () {
    final g = sectionedGrid(sections: clubSong);
    final back = BeatGrid.fromJson(g.toJson());
    expect(back.features.length, g.features.length);
    for (var i = 0; i < g.features.length; i++) {
      expect(back.features[i], closeTo(g.features[i], 0.25));
    }
    expect(back.version, beatGridVersion);
    expect(back.outro.features, same(back.features));
  });
}
