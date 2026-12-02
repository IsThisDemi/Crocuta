import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/design/app_theme.dart';
import 'package:crocuta/widgets/glass_surfaces.dart';
import 'package:crocuta/widgets/lifted_menu.dart';

void main() {
  const screen = Size(430, 932);
  const safe = EdgeInsets.only(top: 62, bottom: 34);
  const menu = Size(250, 360);

  test('with room below, the menu sits below and the row does not move', () {
    const row = Rect.fromLTWH(0, 200, 430, 64);
    final l = liftedMenuLayout(
      screen: screen,
      safe: safe,
      anchor: row,
      menu: menu,
    );
    expect(l.preview, row);
    expect(l.below, isTrue);
    expect(l.menu.dy, greaterThan(row.bottom));
  });

  test('at the bottom of the screen, the menu goes above the row', () {
    const row = Rect.fromLTWH(0, 800, 430, 64);
    final l = liftedMenuLayout(
      screen: screen,
      safe: safe,
      anchor: row,
      menu: menu,
    );
    expect(l.preview, row);
    expect(l.below, isFalse);
    expect(l.menu.dy + menu.height, lessThan(row.top));
  });

  test('with no room above or below, the row is the one that moves up', () {
    const small = Size(430, 700);
    const row = Rect.fromLTWH(0, 330, 430, 64);
    final l = liftedMenuLayout(
      screen: small,
      safe: safe,
      anchor: row,
      menu: menu,
    );
    expect(l.preview.top, lessThan(row.top));
    expect(l.preview.height, row.height);
    // The whole menu fits, below the row, inside the safe area.
    expect(l.menu.dy, greaterThan(l.preview.bottom));
    expect(l.menu.dy + menu.height, lessThanOrEqualTo(small.height - 34));
  });

  testWidgets('choosing an item returns it and closes', (tester) async {
    String? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () async {
                picked = await showLiftedMenu<String>(
                  context: context,
                  anchor: const Rect.fromLTWH(0, 100, 400, 60),
                  preview: const Text('Riga'),
                  items: const [
                    GlassMenuItem(
                      value: 'next',
                      icon: Icons.playlist_play_rounded,
                      label: 'Play next',
                    ),
                    GlassMenuItem(
                      value: 'album',
                      icon: Icons.album_rounded,
                      label: 'Go to album',
                      enabled: false,
                    ),
                  ],
                );
              },
              child: const Text('apri'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
    expect(find.text('Riga'), findsOneWidget);

    // A disabled item does nothing.
    await tester.tap(find.text('Go to album'));
    await tester.pumpAndSettle();
    expect(find.text('Play next'), findsOneWidget);

    await tester.tap(find.text('Play next'));
    await tester.pumpAndSettle();
    expect(picked, 'next');
    expect(find.text('Play next'), findsNothing);
  });
}
