import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/design/spot.dart';

/// The live spots: they sway over time, but without jumping when they start
/// and without leaving their box.
void main() {
  const rect = Rect.fromLTWH(0, 0, 200, 200);
  const seed = 'https://example.com/cover.jpg';

  List<Offset> samples(Path p) => [
    for (final m in p.computeMetrics())
      for (var d = 0.0; d < m.length; d += m.length / 24)
        m.getTangentForOffset(d)!.position,
  ];

  test('at time zero the spot is the still one: no jump', () {
    final still = samples(spotPath(rect, seed));
    final zero = samples(spotPath(rect, seed, time: 0));
    for (var i = 0; i < still.length; i++) {
      expect((still[i] - zero[i]).distance, lessThan(0.01));
    }
  });

  test('over time it changes shape, staying inside the box', () {
    final a = spotPath(rect, seed, time: 0);
    final b = spotPath(rect, seed, time: 2.5);
    final moved = [
      for (final (i, p) in samples(a).indexed) (p - samples(b)[i]).distance,
    ].reduce((x, y) => x > y ? x : y);
    expect(moved, greaterThan(2));
    final bounds = b.getBounds();
    expect(bounds.left, closeTo(0, 0.5));
    expect(bounds.right, closeTo(200, 0.5));
    expect(bounds.top, closeTo(0, 0.5));
    expect(bounds.bottom, closeTo(200, 0.5));
  });

  testWidgets('the spots clock advances, and with reduced motion it does not', (
    tester,
  ) async {
    ValueListenable<double>? clock;
    Widget app({required bool reduce}) => MediaQuery(
      data: MediaQueryData(disableAnimations: reduce),
      child: SpotMotionHost(
        child: Builder(
          builder: (context) {
            clock = SpotMotion.of(context);
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpWidget(app(reduce: false));
    await tester.pump(const Duration(milliseconds: 500));
    final t1 = clock!.value;
    expect(t1, greaterThan(0.3));

    // With reduced motion the clock stops where it is.
    await tester.pumpWidget(app(reduce: true));
    await tester.pump(const Duration(seconds: 1));
    expect(clock!.value, closeTo(t1, 0.05));
  });
}
