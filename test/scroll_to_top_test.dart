import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/navigation.dart';

void main() {
  testWidgets('scrolls the vertical list to the top, not the horizontal rows', (
    tester,
  ) async {
    final root = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KeyedSubtree(
            key: root,
            // The shape of the Home: a vertical list containing
            // horizontal rows of cards.
            child: ListView(
              children: [
                SizedBox(
                  height: 120,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (var i = 0; i < 20; i++)
                        SizedBox(width: 100, child: Text('scheda $i')),
                    ],
                  ),
                ),
                for (var i = 0; i < 60; i++)
                  SizedBox(height: 56, child: Text('riga $i')),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.drag(find.text('riga 3'), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.text('riga 0'), findsNothing);

    final moved = scrollFirstListToTop(root.currentContext!);
    await tester.pumpAndSettle();

    expect(moved, isTrue);
    expect(find.text('riga 0'), findsOneWidget);
  });

  testWidgets('already at the top does nothing', (tester) async {
    final root = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KeyedSubtree(
            key: root,
            child: ListView(
              children: [
                for (var i = 0; i < 60; i++)
                  SizedBox(height: 56, child: Text('riga $i')),
              ],
            ),
          ),
        ),
      ),
    );
    expect(scrollFirstListToTop(root.currentContext!), isFalse);
  });
}
