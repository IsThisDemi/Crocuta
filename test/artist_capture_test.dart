import 'dart:io';
import 'dart:typed_data' show ByteData;
import 'dart:ui' show instantiateImageCodec;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/artist.dart';
import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/screens/artist_screen.dart';
import 'package:crocuta/services/player_state.dart';
import 'package:crocuta/widgets/spot_controls.dart';

import 'support/capture.dart';
import 'support/fake_player.dart';

/// Puts a real image in the cache, under the key `Image.network`
/// will use.
///
/// We don't go through a fake HttpClient: `Image.network` completes with
/// real I/O, and `capture` advances in fake time, so the request
/// stays hanging and the gray placeholder ends up on screen. The
/// decoding instead can be done beforehand, in real time, and slipped in already
/// ready — at which point the widget finds it without asking anyone
/// for anything.
Future<void> seedImage(WidgetTester tester, String url, File file) async {
  await tester.runAsync(() async {
    final codec = await instantiateImageCodec(file.readAsBytesSync());
    final frame = await codec.getNextFrame();
    PaintingBinding.instance.imageCache.putIfAbsent(
      NetworkImage(url),
      () => OneFrameImageStreamCompleter(
        SynchronousFuture(ImageInfo(image: frame.image)),
      ),
    );
  });
}

Track song(String title, String plays) => Track(
  id: title,
  title: title,
  author: 'PinkPantheress',
  duration: const Duration(minutes: 2, seconds: 26),
  thumbnailUrl: 'https://example.invalid/t.png',
  plays: plays,
);

final page = ArtistPage(
  browseId: 'UC1',
  name: 'PinkPantheress',
  thumbnailUrl: 'https://example.invalid/artist.png',
  monthlyListeners: '83,3 Mln ascoltatori mensili',
  topSongs: [
    song('Stateside + Zara Larsson', '227 Mln'),
    song("Boy's a liar Pt. 2", '510 Mln'),
    song('Girl Like Me', '48 Mln'),
    song('Illegal', '77 Mln'),
  ],
  albums: const [
    AlbumCard(
      browseId: 'a1',
      title: 'Heaven knows',
      subtitle: 'Album · 2023',
      thumbnailUrl: 'https://example.invalid/a.png',
    ),
  ],
);

/// The big name at the top, not the four rows of tracks that carry the
/// same name as author: it's the only one written at title size.
final heading = find.byWidgetPredicate(
  (w) =>
      w is Text && w.data == 'PinkPantheress' && (w.style?.fontSize ?? 0) >= 40,
);

/// The artist's photo: a blob, like the covers.
final photoSpot = find.byType(SpotCover);

/// Reads the red channel of a capture, in logical coordinates.
///
/// Decoding is real I/O and the test advances in fake time: outside
/// runAsync the wait never ends.
Future<int Function(int x, int y)> pixelsOf(
  WidgetTester tester,
  String name,
) async {
  late final int width;
  late final ByteData data;
  await tester.runAsync(() async {
    final decoded = await decodeImageFromList(
      File('build/screens/$name.png').readAsBytesSync(),
    );
    width = decoded.width;
    data = (await decoded.toByteData())!;
    decoded.dispose();
  });
  // The capture is at pixelRatio 2: we reason in logical coordinates.
  return (x, y) => data.getUint8((((y * 2) * width) + (x * 2)) * 4);
}

void main() {
  final photo = File('test/fixtures/photo.png');

  // The binding doesn't exist until the first testWidgets starts, so
  // the cache is cleared inside the tearDown, not by naming it out here.
  tearDown(() => PaintingBinding.instance.imageCache.clear());

  testWidgets('the artist header has no bar, with photo and name', (
    tester,
  ) async {
    // Flutter's documented hook for network images in tests:
    // HttpOverrides.global alone isn't enough, the test binding installs
    // its own that answers 400 to everything.
    await seedImage(tester, 'https://example.invalid/artist.png', photo);

    await capture(
      tester,
      const ArtistScreen(browseId: 'UC1', name: 'PinkPantheress'),
      name: 'artista',
      safeAreaTop: 59,
      overrides: [
        playerProvider.overrideWith(() => FakePlayer(const PlayerState())),
        artistPageProvider('UC1').overrideWith((ref) => Future.value(page)),
      ],
    );

    // The bar's title is gone: the bar is gone.
    expect(find.text('Artista'), findsNothing);
    expect(heading, findsOneWidget);
    expect(photoSpot, findsOneWidget);

    // Play is the blob without text; shuffle and follow are words.
    expect(find.text('Play'), findsNothing);
    expect(find.byType(SpotPlayButton), findsOneWidget);
    expect(find.text('Shuffle'), findsOneWidget);
    expect(find.text('Follow'), findsOneWidget);
    expect(find.byIcon(Icons.shuffle_rounded), findsOneWidget);
    expect(find.byIcon(Icons.star_border_rounded), findsOneWidget);

    // The back button stays reachable, and doesn't cover the name.
    final back = find.byIcon(Icons.arrow_back_ios_new_rounded);
    expect(back, findsOneWidget);
    expect(tester.getRect(back).overlaps(tester.getRect(heading)), isFalse);
  });

  testWidgets('on the phone the photo sits above and the name below', (
    tester,
  ) async {
    await seedImage(tester, 'https://example.invalid/artist.png', photo);

    await capture(
      tester,
      const ArtistScreen(browseId: 'UC1', name: 'PinkPantheress'),
      name: 'artista_misure',
      safeAreaTop: 59,
      overrides: [
        playerProvider.overrideWith(() => FakePlayer(const PlayerState())),
        artistPageProvider('UC1').overrideWith((ref) => Future.value(page)),
      ],
    );

    final spot = tester.getRect(photoSpot);
    final name = tester.getRect(heading);

    // The blob below the safe area, not behind the notch.
    expect(spot.top, greaterThanOrEqualTo(59));
    // The name below the photo, not overlaid like a caption.
    expect(name.top, greaterThanOrEqualTo(spot.bottom));
    // Both aligned to the page margin, not centered.
    expect(spot.left, closeTo(20, 1));
    expect(name.left, closeTo(20, 1));
    // And the name is on screen.
    expect(name.right, lessThanOrEqualTo(430 - 20 + 1));
  });

  testWidgets('the photo is really painted inside the blob', (tester) async {
    await seedImage(tester, 'https://example.invalid/artist.png', photo);

    await capture(
      tester,
      const ArtistScreen(browseId: 'UC1', name: 'PinkPantheress'),
      name: 'artista_macchia',
      safeAreaTop: 59,
      overrides: [
        playerProvider.overrideWith(() => FakePlayer(const PlayerState())),
        artistPageProvider('UC1').overrideWith((ref) => Future.value(page)),
      ],
    );

    // On the pixels and not on the tree: a clip that doesn't paint, or the
    // gray placeholder in place of the photo, aren't visible in the tree.
    final read = await pixelsOf(tester, 'artista_macchia');
    final spot = tester.getRect(photoSpot);

    // The fixture is light (red above 200): at the center of the blob it's there.
    expect(
      read(spot.center.dx.round(), spot.center.dy.round()),
      greaterThan(150),
      reason: 'at the center of the blob the photo is there',
    );
    // To the left of the blob, in the margin, the background stays dark.
    expect(
      read(6, spot.center.dy.round()),
      lessThan(80),
      reason: 'outside the blob the photo does not spill out',
    );
  });

  testWidgets('on a wide window the name sits beside the photo', (
    tester,
  ) async {
    await seedImage(tester, 'https://example.invalid/artist.png', photo);

    // Wider than the column (1100): the header stays in the column.
    await capture(
      tester,
      const ArtistScreen(browseId: 'UC1', name: 'PinkPantheress'),
      name: 'artista_largo',
      size: const Size(1440, 900),
      overrides: [
        playerProvider.overrideWith(() => FakePlayer(const PlayerState())),
        artistPageProvider('UC1').overrideWith((ref) => Future.value(page)),
      ],
    );

    final spot = tester.getRect(photoSpot);
    final name = tester.getRect(heading);

    // The name on the left, the photo to its right, on the same band.
    expect(name.right, lessThanOrEqualTo(spot.left));
    expect(name.top, lessThan(spot.bottom));
    expect(name.bottom, greaterThan(spot.top));

    // The name aligned to the column's left edge (170 + 20), and the
    // photo (satellites included) inside the right edge (1440 - 170 - 20).
    expect(name.left, closeTo(190, 1));
    expect(spot.right, lessThanOrEqualTo(1250 + 1));

    // The name really large: it's the page title.
    final text = tester.widget<Text>(heading);
    expect(text.style!.fontSize, greaterThanOrEqualTo(56));
  });
}
