import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/design/app_theme.dart';
import 'package:crocuta/design/motion.dart';

/// Pages open inside a blob that starts from the touched point.
void main() {
  testWidgets('halfway open the page is clipped to a blob', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        theme: buildAppTheme(),
        builder: (context, child) => TapOriginTracker(child: child!),
        home: const Scaffold(body: Center(child: Text('home'))),
      ),
    );
    await tester.tapAt(const Offset(100, 100));
    nav.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('page')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final clip = find.ancestor(
      of: find.text('page'),
      matching: find.byType(ClipPath),
    );
    expect(clip, findsWidgets);
    expect(lastTapPosition, const Offset(100, 100));

    await tester.pumpAndSettle();
    // At the end of the run the clip disappears: the page is whole.
    expect(
      find.ancestor(of: find.text('page'), matching: find.byType(ClipPath)),
      findsNothing,
    );
  });
}
