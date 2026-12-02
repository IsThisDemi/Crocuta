import 'package:crocuta/models/track.dart';
import 'package:crocuta/services/automix.dart';
import 'package:crocuta/services/beat_analysis.dart';
import 'package:crocuta/services/mix_choice.dart';
import 'package:crocuta/widgets/mix_editor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  BeatGrid grid(double bpm, {double end = 200, double conf = 0.8}) => BeatGrid(
    bpm: bpm,
    firstBeat: 0.5,
    downbeat: 0,
    musicStart: 0.4,
    musicEnd: end,
    confidence: conf,
  );

  bool onBar(double t, BeatGrid g) {
    final bars = (t - g.firstBar) / g.barLength;
    return (bars - bars.roundToDouble()).abs() < 1e-9;
  }

  test('the choice goes to JSON and back', () {
    const c = MixChoice(
      kind: MixKind.filterBuild,
      bars: 8,
      outStart: 150.25,
      inStart: 12,
    );
    expect(MixChoice.fromJson(c.toJson()), c);
    expect(MixChoice.fromJson(const {}).isAuto, isTrue);
    expect(MixChoice.fromJson(const {'k': 'nessuno'}).kind, isNull);
  });

  test('without a choice, AutoMix\'s plan', () {
    final auto = planBeatMix(out: grid(120), incoming: grid(124))!;
    final same = planBeatMix(
      out: grid(120),
      incoming: grid(124),
      choice: MixChoice.auto,
    )!;
    expect(same.kind, auto.kind);
    expect(same.outStart, auto.outStart);
    expect(same.inStart, auto.inStart);
    expect(same.bars, auto.bars);
  });

  test('style and bars chosen by hand', () {
    final p = planBeatMix(
      out: grid(120),
      incoming: grid(124),
      choice: const MixChoice(kind: MixKind.filterBuild, bars: 4),
    )!;
    expect(p.kind, MixKind.filterBuild);
    expect(p.bars, 4);
    expect(p.length, closeTo(4 * grid(120).barLength, 1e-9));
    expect(p.reason, contains('by hand'));
  });

  test('a short blend becomes quick, a long one stays blend', () {
    final short = planBeatMix(
      out: grid(120),
      incoming: grid(120),
      choice: const MixChoice(kind: MixKind.blend, bars: 8),
    )!;
    expect(short.kind, MixKind.quick);
    final long = planBeatMix(
      out: grid(120),
      incoming: grid(120),
      choice: const MixChoice(kind: MixKind.blend, bars: 16),
    )!;
    expect(long.kind, MixKind.blend);
  });

  test('the echo without chosen bars lasts two bars', () {
    final p = planBeatMix(
      out: grid(120),
      incoming: grid(120),
      choice: const MixChoice(kind: MixKind.echo),
    )!;
    expect(p.kind, MixKind.echo);
    expect(p.bars, 2);
  });

  test('exit and entry chosen by hand fall on the bars', () {
    final out = grid(120), inc = grid(124);
    final p = planBeatMix(
      out: out,
      incoming: inc,
      choice: const MixChoice(outStart: 120.3, inStart: 20.7),
    )!;
    expect(onBar(p.outStart, out), isTrue);
    expect((p.outStart - 120.3).abs(), lessThanOrEqualTo(out.barLength / 2));
    expect(onBar(p.inStart, inc), isTrue);
    expect((p.inStart - 20.7).abs(), lessThanOrEqualTo(inc.barLength / 2));
  });

  test('vocals arriving early do not shorten a hand-picked mix', () {
    // Without a choice, the incoming track singing after 6 s shortens the mix.
    final auto = planBeatMix(
      out: grid(120),
      incoming: grid(120),
      inVocalsStart: 6,
    )!;
    expect(auto.bars, lessThan(16));
    final p = planBeatMix(
      out: grid(120),
      incoming: grid(120),
      inVocalsStart: 6,
      choice: const MixChoice(kind: MixKind.blend, bars: 16),
    )!;
    expect(p.bars, 16);
    expect(p.kind, MixKind.blend);
  });

  test('fade and cut chosen by hand even on tracks that match', () {
    final fade = planBeatMix(
      out: grid(120),
      incoming: grid(120),
      choice: const MixChoice(kind: MixKind.fade, outStart: 180),
    )!;
    expect(fade.kind, MixKind.fade);
    expect(fade.matched, isFalse);
    expect(fade.outStart, closeTo(180, 1e-9));
    final cut = planBeatMix(
      out: grid(120),
      incoming: grid(120),
      choice: const MixChoice(kind: MixKind.cut),
    )!;
    expect(cut.kind, MixKind.cut);
  });

  test('a beat-matched style on tracks that do not match becomes the cut', () {
    final p = planBeatMix(
      out: grid(120),
      incoming: grid(90),
      choice: const MixChoice(kind: MixKind.blend, bars: 16),
    )!;
    expect(p.kind, anyOf(MixKind.cut, MixKind.fade));
    expect(p.matched, isFalse);
  });

  Track song(String id, {String? album}) =>
      Track(id: id, title: id, author: 'a', thumbnailUrl: '', albumId: album);

  test('the editor plans like the player does', () {
    final pair = MixPair(
      out: song('a'),
      incoming: song('b'),
      outGrid: grid(120),
      inGrid: grid(124),
      outVocalsEnd: 150,
    );
    const choice = MixChoice(kind: MixKind.echo);
    final fromPair = pair.plan(choice)!;
    final direct = planBeatMix(
      out: grid(120),
      incoming: grid(124),
      vocalsEnd: 150,
      stems: true,
      choice: choice,
    )!;
    expect(fromPair.kind, direct.kind);
    expect(fromPair.outStart, direct.outStart);
    expect(fromPair.inStart, direct.inStart);
    expect(fromPair.bars, direct.bars);
  });

  test('same album: no mix unless set by hand', () {
    final a = song('a', album: 'x');
    final b = song('b', album: 'x');
    final pair = MixPair(
      out: a,
      incoming: b,
      outGrid: grid(120),
      inGrid: grid(120),
    );
    expect(pair.sameAlbum, isTrue);
    expect(
      MixTransitionChip.choiceLabel(MixChoice.auto, sameAlbum: true),
      'No mix · same album',
    );
    expect(MixTransitionChip.choiceLabel(MixChoice.auto), 'Auto');
  });

  test('the chip says what was set by hand', () {
    expect(
      MixTransitionChip.choiceLabel(
        const MixChoice(kind: MixKind.filterBuild, bars: 8),
      ),
      'Rise · 8 bars',
    );
    expect(
      MixTransitionChip.choiceLabel(const MixChoice(inStart: 30)),
      'Auto style · custom timing',
    );
  });
}
