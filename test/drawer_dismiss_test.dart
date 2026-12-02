import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/widgets/drawer_dismiss.dart';

/// Opens a route with the drawer inside, a handle at the top and a long
/// list below — the shape of the now-playing screen.
Future<void> openDrawer(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => DrawerDismiss(
                    enabled: true,
                    child: Scaffold(
                      body: Column(
                        children: [
                          const DrawerHandle(
                            child: SizedBox(
                              height: 60,
                              child: Center(child: Text('handle')),
                            ),
                          ),
                          Expanded(
                            child: Builder(
                              builder: (context) => ListView(
                                physics: DrawerDismiss.physicsOf(context),
                                children: [
                                  for (var i = 0; i < 60; i++)
                                    SizedBox(height: 56, child: Text('row $i')),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  expect(find.text('row 0'), findsOneWidget);
}

bool isOpen() => find.text('handle').evaluate().isNotEmpty;

void main() {
  testWidgets('pulled down far enough from the top, it closes', (tester) async {
    await openDrawer(tester);

    // Slow: the distance threshold is checked, not the velocity one.
    await tester.timedDrag(
      find.text('row 2'),
      const Offset(0, 260),
      const Duration(milliseconds: 700),
    );
    await tester.pumpAndSettle();

    expect(isOpen(), isFalse);
  });

  testWidgets('pulled down a little, it goes back up', (tester) async {
    await openDrawer(tester);

    await tester.timedDrag(
      find.text('row 2'),
      const Offset(0, 70),
      const Duration(milliseconds: 700),
    );
    await tester.pumpAndSettle();

    expect(isOpen(), isTrue);
    // And it's back exactly in its place.
    expect(tester.getTopLeft(find.text('handle')).dy, lessThan(40));
  });

  testWidgets(
    'with the list scrolled, pulling down scrolls instead of closing',
    (tester) async {
      await openDrawer(tester);

      // First we go down the list...
      await tester.timedDrag(
        find.text('row 3'),
        const Offset(0, -400),
        const Duration(milliseconds: 700),
      );
      await tester.pumpAndSettle();
      expect(find.text('row 0'), findsNothing);

      // ...then we pull down less than we went down: the list goes back up, the
      // drawer doesn't move. As in Apple Music, it only detaches at the top.
      // From the center of the list and not from a specific row: after the first
      // scroll the inertia decides which rows stay on screen.
      await tester.timedDragFrom(
        tester.getCenter(find.byType(ListView)),
        const Offset(0, 200),
        const Duration(milliseconds: 700),
      );
      await tester.pumpAndSettle();

      expect(isOpen(), isTrue);
      expect(tester.getTopLeft(find.text('handle')).dy, lessThan(40));
    },
  );

  testWidgets('from the handle it closes even with the list scrolled', (
    tester,
  ) async {
    await openDrawer(tester);

    await tester.timedDrag(
      find.text('row 3'),
      const Offset(0, -400),
      const Duration(milliseconds: 700),
    );
    await tester.pumpAndSettle();

    await tester.timedDrag(
      find.text('handle'),
      const Offset(0, 260),
      const Duration(milliseconds: 700),
    );
    await tester.pumpAndSettle();

    expect(isOpen(), isFalse);
  });

  testWidgets('the app below shows only while it is being dragged', (
    tester,
  ) async {
    await openDrawer(tester);
    final route = ModalRoute.of(tester.element(find.text('row 0')))!;

    // At rest it's opaque: the shell below is off stage, and with it its
    // system glass.
    expect(route.overlayEntries.first.opaque, isTrue);

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('row 2')),
    );
    await gesture.moveBy(const Offset(0, 30));
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump();

    // While dragging it becomes transparent, so going down you see
    // what's underneath.
    expect(route.overlayEntries.first.opaque, isFalse);

    await gesture.up();
    await tester.pumpAndSettle();

    // Back up, it's opaque again.
    expect(isOpen(), isTrue);
    expect(route.overlayEntries.first.opaque, isTrue);
  });

  testWidgets('closing by dragging, the cover does not fly', (tester) async {
    await openDrawer(tester);
    HeroMode mode() => tester.widget<HeroMode>(find.byType(HeroMode));

    // At rest the flight is on: opening and closing with the button, the
    // cover must go back to the mini player.
    expect(mode().enabled, isTrue);

    await tester.timedDrag(
      find.text('row 2'),
      const Offset(0, 260),
      const Duration(milliseconds: 700),
    );
    await tester.pump();

    // While descending to close, no: the cover is already off
    // screen, and we'd see it rise from the bottom.
    expect(mode().enabled, isFalse);
    await tester.pumpAndSettle();
  });
}
