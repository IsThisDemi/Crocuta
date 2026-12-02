import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/design/app_theme.dart';
import 'package:crocuta/design/chrome.dart';
import 'package:crocuta/widgets/large_title.dart';

Future<void> pumpPage(WidgetTester tester) async {
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  tester.view.padding = const FakeViewPadding(top: 59);
  tester.view.viewPadding = const FakeViewPadding(top: 59);
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: CollapsingTitleFrame(
          title: 'Library',
          child: SafeArea(
            bottom: false,
            child: Builder(
              // The same top margin as the real pages: on the Mac, where
              // the tests run, the 28 pixels of the traffic lights.
              builder: (context) => ListView(
                padding: EdgeInsets.only(top: topWindowInset(context)),
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 16, 20, 16),
                    child: LargeTitle('Library'),
                  ),
                  for (var i = 0; i < 60; i++)
                    SizedBox(height: 56, child: Text('riga $i')),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The opacity of the row with the small title.
double smallTitleOpacity(WidgetTester tester) => tester
    .widget<Opacity>(
      find.ancestor(
        of: find.text('Library').last,
        matching: find.byType(Opacity),
      ),
    )
    .opacity;

void main() {
  testWidgets('at rest the small title is not visible', (tester) async {
    await pumpPage(tester);
    await tester.pump();
    // Two "Library": the large one in the list and the small one at the top.
    expect(find.text('Library'), findsNWidgets(2));
    expect(smallTitleOpacity(tester), 0);
  });

  testWidgets(
    'when scrolling, the large one leaves and the small one appears',
    (tester) async {
      await pumpPage(tester);
      await tester.drag(find.text('riga 2'), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(smallTitleOpacity(tester), 1);
    },
  );

  testWidgets('halfway, the small one is halfway, not a sudden jump', (
    tester,
  ) async {
    await pumpPage(tester);
    // How far the large one sits below the small one's row depends on its
    // size, which the design changes: scroll in steps of three pixels until
    // the small one starts to show. The fade lasts 18 pixels, so at the
    // first step that turns it on it must still be halfway.
    for (var i = 0; i < 40 && smallTitleOpacity(tester) == 0; i++) {
      await tester.drag(find.text('riga 2'), const Offset(0, -3));
      await tester.pumpAndSettle();
    }
    final o = smallTitleOpacity(tester);
    expect(o, greaterThan(0));
    expect(o, lessThan(1));
  });
}
