import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/explore.dart';
import 'package:crocuta/screens/browse_screens.dart';

double contrastOnWhite(Color c) => 1.05 / (c.computeLuminance() + 0.05);

void main() {
  // YouTube Music's real colors: Energize, Chill, Commute, a red, a
  // purple, a gray.
  const energize = 0xFFFFE082;
  const chill = 0xFFA8C7FA;
  const commute = 0xFFFFCA28;
  const red = 0xFFE53935;
  const purple = 0xFF7E57C2;
  const grey = 0xFF616161;

  test('white is readable on every tile, even on pastel yellow', () {
    for (final c in [energize, chill, commute, red, purple, grey]) {
      final (top, bottom) = CategoryTile.tones(c);
      // Measured where the name sits: on the color with the veil over it.
      for (final tone in [top, bottom]) {
        expect(
          contrastOnWhite(CategoryTile.underTitle(tone)),
          greaterThanOrEqualTo(CategoryTile.minContrast),
          reason: c.toRadixString(16),
        );
      }
    }
  });

  test('colors stay vivid: no mustard, no gray', () {
    for (final c in [chill, red, purple]) {
      final top = HSLColor.fromColor(CategoryTile.tones(c).$1);
      // The hue stays its own...
      final src = HSLColor.fromColor(Color(c)).hue;
      expect((top.hue - src).abs(), lessThan(4), reason: c.toRadixString(16));
      // ...and saturated, not dulled toward gray.
      expect(top.saturation, greaterThanOrEqualTo(0.6));
    }

    // Yellows become oranges, bright and not olive: the hue sits in the
    // orange range and the lightness doesn't drop down to brown.
    for (final c in [energize, commute]) {
      final (t, b) = CategoryTile.tones(c);
      final top = HSLColor.fromColor(t);
      expect(top.hue, inInclusiveRange(24, 40), reason: c.toRadixString(16));
      expect(top.saturation, greaterThanOrEqualTo(0.6));
      expect(top.lightness, greaterThanOrEqualTo(0.42));
      // The bottom of the gradient is the same hue, deeper.
      final bottom = HSLColor.fromColor(b);
      expect(bottom.lightness, lessThan(top.lightness));
      expect(bottom.saturation, greaterThanOrEqualTo(top.saturation));
    }

    // A gray stays gray: no color is invented.
    final g = HSLColor.fromColor(CategoryTile.tones(grey).$1);
    expect(g.saturation, lessThan(0.12));
  });

  group('the search grid shows only full rows', () {
    final items = [
      for (var i = 0; i < 14; i++)
        BrowseCategory(title: 'Cat $i', color: 0xFF7E57C2, params: 'p$i'),
    ];

    for (final (width, columns) in [(430.0, 2), (1000.0, 4), (1100.0, 5)]) {
      testWidgets('wide $width: $columns columns, two rows', (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: CategoryGrid(items: items, rows: 2),
                ),
              ),
            ),
          ),
        );
        expect(find.byType(CategoryTile), findsNWidgets(columns * 2));
      });
    }

    testWidgets('with few categories, the full rows that fill up', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: CategoryGrid(items: items.take(8).toList(), rows: 2),
              ),
            ),
          ),
        ),
      );
      // Five columns and eight categories: one full row, not 5 + 3.
      expect(find.byType(CategoryTile), findsNWidgets(5));
    });
  });
}
