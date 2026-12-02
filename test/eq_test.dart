import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/design/app_theme.dart';
import 'package:crocuta/screens/eq_screen.dart';
import 'package:crocuta/services/eq_controller.dart';

EqState _with(List<double> gains, {double preamp = 0, bool on = true}) =>
    EqState(
      [
        for (var i = 0; i < eqFrequencies.length; i++)
          EqBand(frequency: eqFrequencies[i], gain: gains[i]),
      ],
      preamp: preamp,
      enabled: on,
    );

void main() {
  final flat = List<double>.filled(10, 0);

  test('the chain: only moved bands, in octaves, no volume filter', () {
    final s = _with([6, 0, 0, 0, 0, 0, 0, 0, 0, -3], preamp: -4);
    // The preamp doesn't go in the chain: "volume" doesn't exist in this
    // libmpv, and with it in, the whole chain was rejected. The player
    // applies it to its own volume.
    expect(
      s.filterChain,
      '@eq:lavfi=['
      'equalizer=f=32:t=o:w=1:g=6.0,'
      'equalizer=f=16000:t=o:w=1:g=-3.0]',
    );
  });

  test('off or flat, no filter reaches the player', () {
    expect(_with(flat).filterChain, '');
    expect(_with([6, ...flat.skip(1)], on: false).filterChain, '');
    expect(_with(flat, preamp: -2).filterChain, '');
  });

  test('the old five bands become ten with the same shape', () {
    final ten = gainsFromFiveBands([6, 4, 1, 0, -2]);
    expect(ten.length, 10);
    // 32 and 64 near the old 60, 16K near the 12K.
    expect(ten[0], 6);
    expect(ten[1], 6);
    expect(ten[3], 4); // 250
    expect(ten[5], 1); // 1K
    expect(ten[9], -2);
  });

  test('every Apple preset has ten bands, and is recognized', () {
    for (final p in eqPresets) {
      expect(p.gains.length, 10, reason: p.name);
      expect(_with(p.gains).activePreset?.name, p.name);
    }
    expect(_with([1, 2, 3, 4, 5, 6, 7, 8, 9, 10]).activePreset, isNull);
  });

  test('dot and tap use the same scale', () {
    for (final g in [-12.0, -6.5, 0.0, 3.0, 12.0]) {
      expect(EqGraph.gainAt(EqGraph.yOf(g)), g);
    }
    // Past the edge it stops at +-12.
    expect(EqGraph.gainAt(-50), 12);
    expect(EqGraph.gainAt(EqGraph.height + 50), -12);
  });

  testWidgets(
    'dragging raises the band under the finger, double tap resets it',
    (tester) async {
      var gains = List<double>.filled(10, 0);
      var preamp = 0.0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 440,
                child: StatefulBuilder(
                  builder: (context, setState) => EqGraph(
                    preamp: preamp,
                    gains: gains,
                    labels: [for (final f in eqFrequencies) '$f'],
                    onPreamp: (v) => setState(() => preamp = v),
                    onBand: (i, v) =>
                        setState(() => gains = [...gains]..[i] = v),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final graph = tester.getRect(find.byType(CustomPaint).last);
      // 11 columns of 40: the third band (125 Hz) is column 3.
      final x = graph.left + 40 * 3 + 20;
      await tester.dragFrom(
        Offset(x, graph.top + EqGraph.yOf(0)),
        const Offset(0, -60),
      );
      await tester.pump();
      expect(gains[2], greaterThan(0));
      expect(
        [
          for (var i = 0; i < 10; i++)
            if (i != 2) gains[i],
        ].every((g) => g == 0),
        isTrue,
      );
      expect(preamp, 0);

      await tester.tapAt(Offset(x, graph.top + 30));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(Offset(x, graph.top + 30));
      await tester.pumpAndSettle();
      expect(gains[2], 0);
    },
  );
}
