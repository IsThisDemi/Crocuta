import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/widgets/artwork_hero.dart';

Widget art({bool enabled = true}) => ArtworkHero(
  url: '',
  radius: 8,
  enabled: enabled,
  child: const SizedBox.square(dimension: 40),
);

/// A page with some mini players, and a button that opens the "player".
Widget app(List<Widget> minis) => MaterialApp(
  home: Scaffold(
    body: Builder(
      builder: (context) => Column(
        children: [
          ...minis,
          ElevatedButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  body: Center(
                    child: ArtworkHero(
                      url: '',
                      radius: 28,
                      child: const SizedBox.square(dimension: 300),
                    ),
                  ),
                ),
              ),
            ),
            child: const Text('apri'),
          ),
        ],
      ),
    ),
  ),
);

void main() {
  testWidgets('when off, it does not carry the tag', (tester) async {
    await tester.pumpWidget(MaterialApp(home: art(enabled: false)));
    expect(find.byType(Hero), findsNothing);
  });

  testWidgets('the cover flies from the mini player to the player', (
    tester,
  ) async {
    await tester.pumpWidget(app([art()]));
    await tester.tap(find.text('apri'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    // Halfway through the flight the cover is between the two sizes: it is
    // in transit, neither the thumbnail nor the big cover.
    final flying = tester.getSize(
      find
          .descendant(of: find.byType(Overlay), matching: find.byType(ClipPath))
          .last,
    );
    expect(flying.width, greaterThan(40));
    expect(flying.width, lessThan(300));

    await tester.pumpAndSettle();
  });

  testWidgets('two mini players, only one with the tag: the flight starts', (
    tester,
  ) async {
    // With the bar collapsed there are two mini players. This is the right
    // case: only one of them carries the tag.
    await tester.pumpWidget(app([art(), art(enabled: false)]));
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('two mini players with the tag: the reason only one is needed', (
    tester,
  ) async {
    await tester.pumpWidget(app([art(), art()]));
    await tester.tap(find.text('apri'));
    await tester.pump();
    // Flutter rejects two Heroes with the same tag in the same route.
    expect(tester.takeException(), isNotNull);
  });
}
