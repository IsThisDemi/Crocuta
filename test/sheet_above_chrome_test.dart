import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/design/app_theme.dart';
import 'package:crocuta/widgets/glass_surfaces.dart';

void main() {
  testWidgets('the sheet opens on the root navigator, not the tab one', (
    tester,
  ) async {
    // The shell has one Navigator per tab, and draws the tab bar and now
    // playing *outside* of those. A sheet opened inside a tab
    // therefore ended up under the chrome, with the last entries covered.
    final inner = GlobalKey<NavigatorState>();
    final root = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: root,
        theme: buildAppTheme(),
        home: Navigator(
          key: inner,
          onGenerateRoute: (_) => MaterialPageRoute(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showGlassSheet<void>(
                    context: context,
                    builder: (_) => const Text('voce'),
                  ),
                  child: const Text('apri'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    expect(root.currentState!.canPop(), isFalse);

    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();

    expect(find.text('voce'), findsOneWidget);
    // The proof: the sheet's route sits on the root. Nothing ended up
    // on the tab's navigator.
    expect(root.currentState!.canPop(), isTrue);
    expect(inner.currentState!.canPop(), isFalse);
  });
}
