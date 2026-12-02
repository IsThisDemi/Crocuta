import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';

import 'package:crocuta/main.dart' as app;
import 'package:crocuta/providers.dart';
import 'package:crocuta/screens/home_content.dart';
import 'package:crocuta/screens/library_screen.dart';
import 'package:crocuta/screens/queue_screen.dart';
import 'package:crocuta/screens/search_screen.dart';
import 'package:crocuta/services/storage_service.dart';

/// UI smoke test: walks through every tab and every library sub-screen and
/// fails if any of them throws an exception during build.
///
/// It saves us from checking screens by eye with screenshots. It would have
/// caught two real regressions of this work on its own: the `getAllPlayStats`
/// cast that crashed Stats in release, and the missing `Material` ancestor
/// under `GlassScaffold`, which rendered every text in Flutter's error style.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  /// Fails saying *where* it broke, instead of a generic red test.
  void expectNoError(WidgetTester tester, String where) {
    final e = tester.takeException();
    expect(e, isNull, reason: 'Exception in "$where": $e');
  }

  Future<void> pumpApp(WidgetTester tester) async {
    final storage = StorageService();
    await storage.init();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [storageServiceProvider.overrideWithValue(storage)],
        child: const app.CrocutaApp(),
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 2));
  }

  testWidgets('every tab draws without exceptions', (tester) async {
    await pumpApp(tester);
    expectNoError(tester, 'avvio');

    // We tap the icon, not the label. `warnIfMissed: false` because the tab
    // bar lays out the tabs in a FittedBox: the widget bounds don't match
    // where the tap lands, and tap() emits a false positive. The assert
    // below proves the tap really arrived, since it requires the screen to
    // change.
    const tabs = <(IconData, String, Type)>[
      (Icons.home_rounded, 'Home', HomeContent),
      (Icons.search_rounded, 'Cerca', SearchScreen),
      (Icons.library_music_rounded, 'Libreria', LibraryScreen),
      (Icons.queue_music_rounded, 'Coda', QueueScreen),
    ];

    for (final (icon, label, screen) in tabs) {
      final tab = find.byIcon(icon);
      expect(tab, findsWidgets, reason: 'tab "$label" not found');
      await tester.tap(tab.first, warnIfMissed: false);
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expectNoError(tester, 'tab $label');

      // The other tabs stay mounted in the IndexedStack but offstage, and
      // the default finders skip offstage widgets: so this passes only if
      // the selected tab really changed.
      expect(
        find.byType(screen),
        findsOneWidget,
        reason: 'tapping "$label" did not change screen',
      );
    }
  });

  testWidgets('text has a Material ancestor', (tester) async {
    await pumpApp(tester);

    // Without a Material above, Flutter draws every Text in red with the
    // double yellow underline instead of using the theme. It throws no
    // exceptions, so it has to be checked explicitly.
    expect(
      find.ancestor(of: find.text('Home'), matching: find.byType(Material)),
      findsWidgets,
      reason:
          'no Material above the tab bar: texts will use Flutter\'s '
          'error style',
    );
  });

  testWidgets('the library sub-screens open', (tester) async {
    await pumpApp(tester);

    await tester.tap(find.byIcon(Icons.library_music_rounded).first);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expectNoError(tester, 'Libreria');

    for (final row in [
      'Preferiti',
      'Playlist',
      'Ascoltati di recente',
      'Statistiche',
    ]) {
      final entry = find.text(row);
      if (entry.evaluate().isEmpty) continue;

      await tester.tap(entry.first);
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expectNoError(tester, 'apertura $row');

      final back = find.byTooltip('Indietro');
      expect(back, findsWidgets, reason: 'no back button in "$row"');
      await tester.tap(back.first);
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expectNoError(tester, 'ritorno da $row');
    }
  });
}
