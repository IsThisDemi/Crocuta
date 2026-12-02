import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/services/automix.dart';
import 'package:crocuta/services/beat_analysis.dart';
import 'package:crocuta/services/mix_choice.dart';
import 'package:crocuta/services/player_state.dart';
import 'package:crocuta/services/waveform.dart';
import 'package:crocuta/widgets/glass_surfaces.dart';
import 'package:crocuta/widgets/mix_editor.dart';

import 'support/capture.dart';
import 'support/fake_player.dart';

const _out = Track(
  id: 'out',
  title: 'Night Drive',
  author: 'Low Tide',
  thumbnailUrl: '',
);
const _in = Track(
  id: 'in',
  title: 'Open Water',
  author: 'Harbor Lights',
  thumbnailUrl: '',
);

/// A made-up wave: full verses and choruses, a quiet break, an outro that
/// thins out; or, for the incoming song, an intro that builds up.
List<double> _wave(double seconds, {required bool intro}) {
  final n = (seconds * waveformRate).round();
  return [
    for (var i = 0; i < n; i++)
      () {
        final t = i / waveformRate;
        final beat = 0.75 + 0.25 * math.cos(t * 2 * math.pi * 2);
        final section = intro
            ? (t < 30 ? 0.3 + t / 30 * 0.6 : 0.9)
            : (t > seconds - 30
                  ? 0.9 * (seconds - t) / 30
                  : (t > 90 && t < 106 ? 0.35 : 0.9));
        return (section * beat).clamp(0.05, 1.0);
      }(),
  ];
}

BeatGrid _grid(double bpm, double end) => BeatGrid(
  bpm: bpm,
  firstBeat: 0.5,
  downbeat: 0,
  musicStart: 0.4,
  musicEnd: end,
  confidence: 0.9,
);

final _pair = MixPair(
  out: _out,
  incoming: _in,
  outGrid: _grid(122, 208),
  inGrid: _grid(124, 230),
  outWave: _wave(210, intro: false),
  inWave: _wave(232, intro: true),
  outVocalsEnd: 176,
  inVocalsStart: 31,
);

class _Host extends StatelessWidget {
  const _Host();

  @override
  Widget build(BuildContext context) => Center(
    child: Builder(
      builder: (ctx) => FilledButton(
        key: const ValueKey('open'),
        onPressed: () => showGlassSheet<void>(
          context: ctx,
          builder: (_) => MixEditor(out: _out, incoming: _in, pair: _pair),
        ),
        child: const Text('Open'),
      ),
    ),
  );
}

void main() {
  for (final (name, size, choice) in [
    ('mix_editor_auto', const Size(430, 932), MixChoice.auto),
    (
      'mix_editor_rise',
      const Size(1100, 800),
      const MixChoice(kind: MixKind.filterBuild, bars: 8),
    ),
  ]) {
    testWidgets('capture: $name', (tester) async {
      await capture(
        tester,
        const _Host(),
        name: name,
        size: size,
        overrides: [
          playerProvider.overrideWith(
            () => FakePlayer(const PlayerState(automix: true)),
          ),
        ],
        interact: (tester) async {
          if (!choice.isAuto) {
            final container = ProviderScope.containerOf(
              tester.element(find.byType(_Host)),
            );
            await tester.runAsync(
              () => container
                  .read(mixChoicesProvider.notifier)
                  .set(_out.id, _in.id, choice),
            );
          }
          await tester.tap(find.byKey(const ValueKey('open')));
        },
      );
      expect(find.text('Transition'), findsOneWidget);
      expect(find.text('Preview'), findsOneWidget);
    });
  }
}
