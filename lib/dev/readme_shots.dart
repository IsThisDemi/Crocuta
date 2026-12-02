import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/motion.dart';
import '../models/track.dart';
import '../navigation.dart';
import '../providers.dart';
import '../services/mix_info.dart';
import '../screens/artist_screen.dart';
import '../screens/browse_screens.dart';
import '../screens/eq_screen.dart';
import '../screens/now_playing_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/stats_screen.dart';
import '../screens/video_screen.dart';
import '../widgets/spot_slider.dart';
import '../widgets/update_prompt.dart';
import '../widgets/word_tab_bar.dart';

/// The README photos, taken by the app itself.
///
/// Debug only, and only when started with `--dart-define=README_SHOTS=1`:
/// the app walks by itself to the screens that tool/make_readme_art.py needs
/// and photographs itself from its widget tree, without capturing the screen.
/// That way the window can stay hidden behind the others while it works.
///
/// `README_SHOTS_SET=phone` photographs the phone screens (the window must
/// be narrow, 430 points), `wide` only the wide window.
const String readmeShotsDir = String.fromEnvironment('README_SHOTS');
const String readmeShotsSet = String.fromEnvironment(
  'README_SHOTS_SET',
  defaultValue: 'phone',
);

/// The track of the photos (the beginning of the title), looked up among the
/// played ones and the favorites.
const String readmeShotsTrack = 'Yeah Glo! (Extended)';
const String readmeShotsArtist = 'GloRilla';

bool get readmeShotsEnabled => kDebugMode && readmeShotsDir.isNotEmpty;

/// The boundary that gets photographed: the whole app, below the MaterialApp.
final readmeShotsBoundary = GlobalKey();

Future<void> runReadmeShots(WidgetRef ref) async {
  if (!readmeShotsEnabled) return;
  // The app is sandboxed and doesn't write outside its container: the photos
  // go in its temp folder, and from there whoever launched it picks them up
  // (~/Library/Containers/<bundle>/Data/tmp/readme_shots).
  final out = Directory('${Directory.systemTemp.path}/readme_shots')
    ..createSync(recursive: true);
  debugPrint('readme: folder ${out.path}');

  // Not for the README: the Android update with the latest published
  // release. It downloads the APK, checks its fingerprint and hands it to
  // the installer (or to the permission page). No photos: you watch the
  // phone from adb.
  if (readmeShotsSet == 'apk') {
    final service = ref.read(appUpdateServiceProvider);
    final release = await service.latest();
    debugPrint(
      'readme: apk release ${release?.version} ${release?.androidApk}',
    );
    if (release != null) {
      var shown = -1;
      try {
        final outcome = await service.installAndroid(
          release,
          onProgress: (p) {
            final step = (p * 10).floor();
            if (step != shown) {
              shown = step;
              debugPrint('readme: apk ${step * 10}%');
            }
          },
        );
        debugPrint('readme: apk outcome $outcome');
      } catch (e) {
        debugPrint('readme: apk error $e');
      }
    }
    debugPrint('readme: done');
    return;
  }

  Future<void> settle([int ms = 2500]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  Future<void> shot(String name) async {
    await WidgetsBinding.instance.endOfFrame;
    final box =
        readmeShotsBoundary.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (box == null) return;
    final image = await box.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    File('${out.path}/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    debugPrint('readme: $name');
  }

  NavigatorState root() => rootNavigatorKey.currentState!;
  NavigatorState tab(int i) => tabNavigatorKeys[i].currentState!;
  void select(int i) => ref.read(navTabProvider.notifier).select(i);

  // The covers and the restored session need a few seconds to arrive.
  await settle(6000);

  // Always the same track, whatever is being played: the README photos must
  // go well together, and the accent comes from it. At one minute: a few
  // seconds from the start the lyrics show the credits, and the progress
  // bar is empty.
  const at = Duration(seconds: 62);
  final player = ref.read(playerProvider.notifier);
  // First of all: nothing that happens here ends up in the saved session,
  // not even if the track isn't found or a photo moves the position.
  player.debugStopPersisting();
  final storage = ref.read(storageServiceProvider);
  bool isStar(Track t) =>
      t.title.startsWith(readmeShotsTrack) && t.author == readmeShotsArtist;
  var star = [
    ...storage.recentlyPlayed,
    ...storage.favorites,
  ].where(isStar).firstOrNull;
  // Gone from the history: we search for it, as anyone would.
  if (star == null) {
    try {
      final found = await ref
          .read(youtubeServiceProvider)
          .search('$readmeShotsTrack $readmeShotsArtist');
      star = found.songs.where(isStar).firstOrNull;
    } catch (e) {
      debugPrint('readme: search failed: $e');
    }
  }
  if (star != null) {
    player.debugStageForShots(star, at);
  } else {
    debugPrint('readme: "$readmeShotsTrack" not found');
    await player.seek(at);
  }
  await settle(3000);

  // Not for the README: the page of all categories, to look at the Browse
  // tiles when they are touched up.
  if (readmeShotsSet == 'browse') {
    select(NavTabController.search);
    tab(
      NavTabController.search,
    ).push(MaterialPageRoute<void>(builder: (_) => const CategoriesScreen()));
    await settle(8000);
    await shot('browse');
    debugPrint('readme: done');
    return;
  }

  // Not for the README: the tab bar halfway through and the progress hairline
  // grabbed and dragged, with fake pointer events (the real mouse stays
  // where it is).
  if (readmeShotsSet == 'tabs') {
    select(NavTabController.home);
    await settle(1500);
    await shot('tabs_idle');
    select(NavTabController.library);
    for (var i = 1; i <= 8; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 95));
      await shot('tabs_mid$i');
    }
    await settle(1200);
    await shot('tabs_end');

    // The finger: down on Home, swipe to Search and then to Library, up;
    // then held down on the cover and dragged to the right.
    final bar = _find<WordTabBar>();
    if (bar != null) {
      final box = bar.renderObject! as RenderBox;
      final c = box.localToGlobal(
        Offset(
          box.size.width / 2,
          box.size.height - WordTabBar.orbitHeight / 2,
        ),
      );
      final g = GestureBinding.instance;
      var id = 900;
      Future<void> stroke(
        List<Offset> path, {
        int holdMs = 0,
        String? shotAt,
      }) async {
        id++;
        g.handlePointerEvent(
          PointerAddedEvent(
            pointer: id,
            position: path.first,
            kind: PointerDeviceKind.touch,
          ),
        );
        g.handlePointerEvent(
          PointerDownEvent(
            pointer: id,
            position: path.first,
            kind: PointerDeviceKind.touch,
          ),
        );
        if (holdMs > 0) {
          await Future<void>.delayed(Duration(milliseconds: holdMs));
        }
        var last = path.first;
        for (final p in path.skip(1)) {
          for (var i = 1; i <= 8; i++) {
            final q = Offset.lerp(last, p, i / 8)!;
            await Future<void>.delayed(const Duration(milliseconds: 25));
            g.handlePointerEvent(
              PointerMoveEvent(
                pointer: id,
                position: q,
                kind: PointerDeviceKind.touch,
              ),
            );
          }
          last = p;
        }
        await settle(450);
        if (shotAt != null) await shot(shotAt);
        g.handlePointerEvent(
          PointerUpEvent(
            pointer: id,
            position: last,
            kind: PointerDeviceKind.touch,
          ),
        );
      }

      await stroke([
        c + const Offset(-150, 12),
        c + const Offset(-86, -14),
        c + const Offset(86, -14),
        c + const Offset(150, 12),
      ], shotAt: 'tabs_slide');
      await settle(1200);
      await shot('tabs_slid');
      // A mouse passing over the row: the lens.
      const mouse = 990;
      final hoverAt = c + const Offset(70, -10);
      g.handlePointerEvent(
        PointerAddedEvent(
          pointer: mouse,
          position: hoverAt,
          kind: PointerDeviceKind.mouse,
        ),
      );
      g.handlePointerEvent(
        PointerHoverEvent(
          pointer: mouse,
          position: hoverAt,
          kind: PointerDeviceKind.mouse,
        ),
      );
      await settle(500);
      await shot('tabs_hover');
      g.handlePointerEvent(
        PointerRemovedEvent(
          pointer: mouse,
          position: hoverAt,
          kind: PointerDeviceKind.mouse,
        ),
      );
      await settle(400);
      await stroke(
        [c, c + const Offset(90, 0)],
        holdMs: 700,
        shotAt: 'tabs_drag',
      );
      await settle(800);
      await shot('tabs_after');
    } else {
      debugPrint('readme: bar not found');
    }
    debugPrint('readme: done');
    return;
  }

  // Not for the README: the videos in search and the music-video hall. The
  // window size is decided by whoever launches the app (see
  // CROCUTA_WINDOW_SIZE in MainFlutterWindow.swift): wide is the hall,
  // phone-sized is the column.
  if (readmeShotsSet == 'video') {
    final search = ref.read(searchProvider.notifier);
    select(NavTabController.search);
    await search.search('ninja gaiden deko itsoktocry');
    await settle(7000);
    await shot('v_search_top');
    final videos = ref.read(searchProvider).videos;
    await search.search('$readmeShotsArtist $readmeShotsTrack');
    await settle(7000);
    await shot('v_search_after');
    if (videos.isEmpty) {
      debugPrint('readme: no video found');
      debugPrint('readme: done');
      return;
    }
    // The first one that really opens: without YouTube sign-in the ones with
    // an age limit (the official music video, here) don't open.
    final service = ref.read(youtubeServiceProvider);
    var pick = videos.first;
    for (final v in videos.take(5)) {
      if (await service.resolveAudio(v.id) != null) {
        pick = v;
        break;
      }
    }
    debugPrint('readme: video ${pick.id} ${pick.title}');
    // One that doesn't open: the page must be the player, cover and
    // controls, with no captions.
    if (pick.id != videos.first.id) {
      unawaited(
        VideoScreen.open(rootNavigatorKey.currentContext!, videos.first),
      );
      await settle(9000);
      await shot('v_missing');
      root().pop();
      await settle(1000);
    }
    // The video as the track playing, followed by the previous queue: that
    // way the hall has an "after" to offer.
    player.debugStageForShots(pick, Duration.zero);
    await settle(1000);
    unawaited(VideoScreen.open(rootNavigatorKey.currentContext!, pick));
    await settle(1200);
    await shot('v_loading');
    await settle(12000);
    await shot('v_full');
    // A mouse passing: the controls come back.
    final g = GestureBinding.instance;
    final size = rootNavigatorKey.currentContext!.size!;
    final at = Offset(size.width / 2, size.height / 2);
    g.handlePointerEvent(
      PointerAddedEvent(
        pointer: 970,
        position: at,
        kind: PointerDeviceKind.mouse,
      ),
    );
    g.handlePointerEvent(
      PointerHoverEvent(
        pointer: 970,
        position: at + const Offset(4, 4),
        kind: PointerDeviceKind.mouse,
      ),
    );
    await settle(1200);
    await shot('v_chrome');
    g.handlePointerEvent(
      PointerRemovedEvent(
        pointer: 970,
        position: at,
        kind: PointerDeviceKind.mouse,
      ),
    );
    // At the end: the next one, with the countdown.
    final seek = VideoScreen.debugSeek;
    if (seek != null) {
      final total = pick.duration ?? const Duration(minutes: 2);
      await seek(total - const Duration(seconds: 2));
      await settle(5000);
      await shot('v_end');
    }
    root().pop();
    await settle(800);
    debugPrint('readme: done');
    return;
  }

  // Not for the README: the raised covers, in the player and on an artist
  // page (the subject is computed at first sight, then it is cached).
  if (readmeShotsSet == 'depth') {
    // A track chosen by whoever launches the photos (README_SHOTS_QUERY), if any.
    const query = String.fromEnvironment('README_SHOTS_QUERY');
    if (query.isNotEmpty) {
      final found = await ref.read(youtubeServiceProvider).search(query);
      final t = found.songs.firstOrNull;
      debugPrint('readme: track ${t?.title}');
      if (t != null) player.debugStageForShots(t, const Duration(seconds: 30));
      await settle(3000);
      await shot('d_home');
    }
    root().push(PlayerRoute<void>(builder: (_) => const NowPlayingScreen()));
    await settle(9000);
    await shot('d_player');
    root().pop();
    await settle(900);
    final artistId = ref.read(playerProvider).current?.artistId;
    debugPrint('readme: artist $artistId');
    if (artistId != null) {
      select(NavTabController.home);
      tab(NavTabController.home).push(
        MaterialPageRoute<void>(
          builder: (_) => ArtistScreen(browseId: artistId),
        ),
      );
      await settle(12000);
      await shot('d_artist');
    }
    for (final a in const [
      ('UCiMhD4jzUqG-IgPzUmmytRQ', 'Queen'),
      ('UC0C-w0YjGpqDXGB8IHb662A', 'Ed Sheeran'),
    ]) {
      tab(NavTabController.home).push(
        MaterialPageRoute<void>(
          builder: (_) => ArtistScreen(browseId: a.$1, name: a.$2),
        ),
      );
      await settle(12000);
      await shot('d_artist_${a.$2.split(' ').first.toLowerCase()}');
    }
    debugPrint('readme: done');
    return;
  }

  // Not for the README: the updates. The check from settings (this is the
  // latest version: it says so), then the notice as it would appear for
  // the latest release, photographed and dismissed.
  if (readmeShotsSet == 'update') {
    await checkForUpdates(ref, manual: true);
    await settle(1500);
    await shot('u_toast');
    final release = await ref.read(appUpdateServiceProvider).latest();
    debugPrint('readme: update latest ${release?.version} ${release?.pageUrl}');
    if (release != null) {
      unawaited(offerUpdate(ref, release));
      await settle(1500);
      await shot('u_prompt');
      root().pop(null);
      await settle(800);
    }
    debugPrint('readme: done');
    return;
  }

  // Not for the README: the progress bar grabbed with the mouse while the
  // track plays (muted), several times, to see whether it sometimes doesn't respond.
  if (readmeShotsSet == 'seek') {
    final g = GestureBinding.instance;
    await player.setVolume(0);
    await player.debugMuteAll();
    await player.resumeSession();
    await settle(8000);
    root().push(PlayerRoute<void>(builder: (_) => const NowPlayingScreen()));
    await settle(3000);
    Rect? seekRect() {
      Rect? hit;
      for (final e in _findAll<SpotSlider>()) {
        if ((e.widget as SpotSlider).seed != 'seek') continue;
        final box = e.renderObject;
        if (box is! RenderBox || !box.attached) continue;
        hit = box.localToGlobal(Offset.zero) & box.size;
      }
      return hit;
    }

    var id = 1500;
    const mouse = PointerDeviceKind.mouse;
    Future<void> attempts(String round, int count) async {
      for (var k = 0; k < count; k++) {
        final r = seekRect();
        if (r == null) {
          debugPrint('readme: seek no bar');
          break;
        }
        final before = ref.read(playerProvider).position;
        final to = k.isEven ? 0.25 + 0.05 * k : 0.7 - 0.05 * k;
        final a = Offset(r.left + r.width * (to - 0.1), r.center.dy);
        final b = Offset(r.left + r.width * to, r.center.dy);
        id++;
        g.handlePointerEvent(
          PointerAddedEvent(pointer: id, position: a, kind: mouse),
        );
        g.handlePointerEvent(
          PointerHoverEvent(pointer: id, position: a, kind: mouse),
        );
        g.handlePointerEvent(
          PointerDownEvent(
            pointer: id,
            position: a,
            kind: mouse,
            buttons: kPrimaryMouseButton,
          ),
        );
        if (k % 3 != 2) {
          var last = a;
          for (var i = 1; i <= 8; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            final q = Offset.lerp(a, b, i / 8)!;
            g.handlePointerEvent(
              PointerMoveEvent(
                pointer: id,
                position: q,
                delta: q - last,
                kind: mouse,
                buttons: kPrimaryMouseButton,
              ),
            );
            last = q;
          }
        }
        final at = k % 3 != 2 ? b : a;
        g.handlePointerEvent(
          PointerUpEvent(pointer: id, position: at, kind: mouse),
        );
        await settle(1500);
        final after = ref.read(playerProvider).position;
        final dur = ref.read(playerProvider).duration;
        final target = dur * ((at.dx - r.left) / r.width);
        final moved = (after - target).abs() < const Duration(seconds: 4);
        debugPrint(
          'readme: seek $round/$k ${k % 3 != 2 ? 'drag' : 'click'} at '
          '${(at.dx - r.left) / r.width} -> before $before after $after of $dur '
          'mixing ${ref.read(playerProvider).mixing} '
          '${moved ? 'OK' : 'DOES NOT MOVE'}',
        );
        g.handlePointerEvent(
          PointerRemovedEvent(pointer: id, position: at, kind: mouse),
        );
        await settle(2500);
      }
    }

    await attempts('avvio', 4);
    // The reported case: the track entered with an AutoMix mix. The track is
    // brought to under a minute from the end, we wait for the mix to start
    // and end, and the bar is tried again.
    final hadAutomix = ref.read(playerProvider).automix;
    if (!hadAutomix) player.toggleAutomix();
    for (var m = 0; m < 3; m++) {
      final s0 = ref.read(playerProvider);
      if (s0.duration <= Duration.zero) break;
      await player.seek(s0.duration - const Duration(seconds: 50));
      final until = DateTime.now().add(const Duration(seconds: 90));
      while (!ref.read(playerProvider).mixing &&
          DateTime.now().isBefore(until)) {
        await settle(250);
      }
      debugPrint('readme: mix $m started ${ref.read(playerProvider).mixing}');
      while (ref.read(playerProvider).mixing &&
          DateTime.now().isBefore(until)) {
        await settle(250);
      }
      debugPrint(
        'readme: mix $m finished, now ${ref.read(playerProvider).current?.title}',
      );
      await settle(1500);
      await attempts('dopo mix $m', 5);
    }
    if (!hadAutomix) player.toggleAutomix();
    await player.toggle();
    root().pop();
    debugPrint('readme: done');
    return;
  }

  // Not for the README: the bars (progress and volume) at rest, with the
  // mouse over and held with the finger, with fake pointer events.
  if (readmeShotsSet == 'sliders') {
    final g = GestureBinding.instance;
    Rect? rectOf(String seed) {
      // The last one: the page's at the top (the lair below has its own).
      Rect? hit;
      for (final e in _findAll<SpotSlider>()) {
        if ((e.widget as SpotSlider).seed != seed) continue;
        final box = e.renderObject;
        if (box is! RenderBox || !box.attached) continue;
        hit = box.localToGlobal(Offset.zero) & box.size;
      }
      debugPrint('readme: bar $seed $hit');
      return hit;
    }

    var id = 1200;
    Future<void> hold(Rect r, double from, double to, String name) async {
      id++;
      final a = Offset(r.left + r.width * from, r.center.dy);
      final b = Offset(r.left + r.width * to, r.center.dy);
      const touch = PointerDeviceKind.touch;
      g.handlePointerEvent(
        PointerAddedEvent(pointer: id, position: a, kind: touch),
      );
      g.handlePointerEvent(
        PointerDownEvent(pointer: id, position: a, kind: touch),
      );
      // With the delta: that is what the drag recognizer sums.
      var last = a;
      for (var i = 1; i <= 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        final q = Offset.lerp(a, b, i / 10)!;
        g.handlePointerEvent(
          PointerMoveEvent(
            pointer: id,
            position: q,
            delta: q - last,
            kind: touch,
          ),
        );
        last = q;
      }
      await settle(600);
      await shot(name);
      g.handlePointerEvent(
        PointerUpEvent(pointer: id, position: b, kind: touch),
      );
      await settle(600);
    }

    Future<void> hover(Rect r, String name) async {
      id++;
      final at = Offset(r.left + r.width * 0.3, r.center.dy);
      const mouse = PointerDeviceKind.mouse;
      g.handlePointerEvent(
        PointerAddedEvent(pointer: id, position: at, kind: mouse),
      );
      g.handlePointerEvent(
        PointerHoverEvent(pointer: id, position: at, kind: mouse),
      );
      await settle(700);
      await shot(name);
      g.handlePointerEvent(
        PointerRemovedEvent(pointer: id, position: at, kind: mouse),
      );
      await settle(400);
    }

    final volume = ref.read(playerProvider).volume;
    root().push(PlayerRoute<void>(builder: (_) => const NowPlayingScreen()));
    await settle(3500);
    await shot('s_flat');
    player.debugMixForShots();
    ref.read(mixPlanProvider.notifier).state = null;
    await settle(1500);
    await shot('s_rest');
    final seek = rectOf('seek');
    final vol = rectOf('volume');
    if (seek != null) {
      await hover(seek, 's_hover_seek');
      final f =
          ref.read(playerProvider).position.inMilliseconds /
          math.max(1, ref.read(playerProvider).duration.inMilliseconds);
      await hold(seek, f, f + 0.15, 's_drag_seek');
      await hold(seek, 0.9, 0.99, 's_drag_end');
    }
    if (vol != null) {
      await hover(vol, 's_hover_volume');
      await hold(
        vol,
        math.min(0.97, volume / 100),
        math.min(0.97, volume / 100) - 0.25,
        's_drag_volume',
      );
      // The volume is saved: the previous one is put back.
      ref.read(playerProvider.notifier).setVolume(volume);
    }
    // The mix: first the sign of where it will start, then in progress. The
    // track goes back to where it was: the previous grabs moved it.
    if (star != null) player.debugStageForShots(star, at);
    player.debugMixForShots();
    await settle(1500);
    await shot('s_mix_upcoming');
    for (final p in [0.2, 0.5, 0.8]) {
      player.debugMixForShots(progress: p);
      await settle(1200);
      await shot('s_mix_${(p * 100).round()}');
    }
    player.debugMixForShots(progress: null);
    ref.read(mixPlanProvider.notifier).state = null;
    root().pop();
    await settle(900);

    select(NavTabController.library);
    await settle(800);
    tab(
      NavTabController.library,
    ).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
    await settle(2500);
    final el = _findAll<SpotSlider>().firstOrNull;
    if (el != null) {
      await Scrollable.ensureVisible(el, alignment: 0.5);
      await settle(900);
      await shot('s_settings');
    }
    tab(NavTabController.library).pop();
    select(NavTabController.home);
    await settle(1500);
    await shot('s_home');
    debugPrint('readme: done');
    return;
  }

  if (readmeShotsSet == 'wide') {
    select(NavTabController.home);
    await settle();
    await shot('wide');
    debugPrint('readme: done');
    return;
  }

  select(NavTabController.home);
  await settle();
  await shot('home');

  select(NavTabController.search);
  await settle();
  await shot('search');

  select(NavTabController.library);
  await settle(800);
  tab(
    NavTabController.library,
  ).push(MaterialPageRoute<void>(builder: (_) => const StatsScreen()));
  await settle();
  await shot('stats');
  tab(NavTabController.library).pop();
  await settle(800);
  tab(
    NavTabController.library,
  ).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
  await settle();
  await shot('settings');
  tab(NavTabController.library).pop();
  select(NavTabController.home);
  await settle(800);

  for (final pane in [null, 'lyrics', 'queue']) {
    root().push(
      PlayerRoute<void>(builder: (_) => NowPlayingScreen(initialPane: pane)),
    );
    await settle(3500);
    await shot(pane ?? 'player');
    if (pane == null) {
      showEqSheet(rootNavigatorKey.currentContext!);
      await settle();
      await shot('eq');
      root().pop();
      await settle(800);
    }
    root().pop();
    await settle(900);
  }
  debugPrint('readme: done');
}

/// All the elements of the tree with a widget of type [T].
List<Element> _findAll<T extends Widget>() {
  final hits = <Element>[];
  void visit(Element e) {
    if (e.widget is T) hits.add(e);
    e.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  return hits;
}

/// The first element of the tree with a widget of type [T].
Element? _find<T extends Widget>() {
  Element? hit;
  void visit(Element e) {
    if (hit != null) return;
    if (e.widget is T) {
      hit = e;
      return;
    }
    e.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  return hit;
}
