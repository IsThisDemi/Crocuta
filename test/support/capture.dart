import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/design/app_theme.dart';
import 'package:crocuta/widgets/app_background.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/services/storage_service.dart';
import 'package:crocuta/widgets/toast.dart';

/// Renders a screen off-screen and writes what it actually looks like to a
/// PNG, so a layout can be inspected instead of guessed at.
///
/// Widget tests normally assert on the widget tree, which says nothing about
/// whether text is readable against its background. This paints real pixels.
Future<void> capture(
  WidgetTester tester,
  Widget screen, {
  required String name,
  List<Override> overrides = const [],
  Size size = const Size(430, 932), // iPhone 17 logical size
  Duration settle = const Duration(milliseconds: 600),

  /// Run after the first settle, to capture a state that takes a gesture to
  /// reach — typically a modal surface.
  Future<void> Function(WidgetTester tester)? interact,

  /// The safe area at the top, in pixels. Normally zero, like a desktop
  /// window; passing it simulates the iPhone notch. It's needed: a capture
  /// without a safe area can't show content that ends up behind the bar
  /// only on the phone, and that has happened.
  double safeAreaTop = 0,
}) async {
  // storageServiceProvider blows up on purpose if it isn't overridden
  // ("Overridden in main()"). Without this every capture came out as
  // Flutter's red error screen, making the app look broken when it was the
  // test that was missing something.
  // testWidgets runs the body in a fake-time zone: real I/O never
  // completes and the await hangs forever. Hive opens real files, so it
  // has to be done inside runAsync.
  late final StorageService storage;
  late final Directory hiveDir;
  await tester.runAsync(() async {
    hiveDir = await Directory.systemTemp.createTemp('crocuta_capture');
    storage = StorageService();
    await storage.init(path: hiveDir.path);
  });
  addTearDown(() {
    if (hiveDir.existsSync()) hiveDir.deleteSync(recursive: true);
  });

  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  if (safeAreaTop > 0) {
    tester.view.padding = FakeViewPadding(top: safeAreaTop);
    tester.view.viewPadding = FakeViewPadding(top: safeAreaTop);
  }
  addTearDown(tester.view.reset);

  final key = GlobalKey();

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        storageServiceProvider.overrideWithValue(storage),
        ...overrides,
      ],
      // The boundary sits OUTSIDE the MaterialApp, not around the screen
      // alone: dialogs, sheets and menus live in the Navigator's Overlay, so
      // a boundary on `home` would leave them out of the image.
      child: RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(),
          // Tab screens don't carry a Scaffold: in the app they live inside
          // the shell's Material, because GlassScaffold doesn't insert one.
          // Without it, a ListTile here asserts "No Material widget found"
          // for a reason the app doesn't have.
          // AppBackground because in the app the shell provides the canvas:
          // without it, a tab screen was captured on a white background and
          // nothing about the contrast could be judged.
          // A transparent root Scaffold around the Navigator, like the
          // app's, and the snackbars above it: without it, "Undo" wouldn't
          // appear and couldn't be tapped.
          builder: (context, child) => ToastHost(
            child: Scaffold(
              backgroundColor: Colors.transparent,
              resizeToAvoidBottomInset: false,
              body: child,
            ),
          ),
          home: Material(
            type: MaterialType.transparency,
            child: AppBackground(child: screen),
          ),
        ),
      ),
    ),
  );

  // Images and async providers need a beat; pumpAndSettle would hang on the
  // screens that animate forever (the equalizer bars), so pump by hand.
  for (var i = 0; i < 12; i++) {
    await tester.pump(settle ~/ 12);
  }

  if (interact != null) {
    await interact(tester);
    for (var i = 0; i < 12; i++) {
      await tester.pump(settle ~/ 12);
    }
  }

  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;

  // PNG encoding and writing to disk are real I/O too.
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2.0);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();

    final outDir = Directory('build/screens')..createSync(recursive: true);
    File(
      '${outDir.path}/$name.png',
    ).writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}
