import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:media_kit/media_kit.dart';

import 'design/app_theme.dart';
import 'design/chrome.dart';
import 'providers.dart';
import 'services/app_log.dart';
import 'services/library_tidy.dart';
import 'screens/app_shell.dart';
import 'shortcuts.dart';
import 'services/siri_service.dart';
import 'services/storage_service.dart';
import 'services/sync_service.dart';
import 'services/connect.dart';
import 'widgets/toast.dart';
import 'design/motion.dart';
import 'navigation.dart';
import 'services/voice_assistant.dart';
import 'widgets/voice_sheet.dart';
import 'design/spot.dart';
import 'design/text_pulse.dart';
import 'design/accent.dart';
import 'dev/readme_demo.dart';
import 'dev/readme_shots.dart';
import 'widgets/update_prompt.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize media_kit (libmpv) — required before creating any Player.
  MediaKit.ensureInitialized();

  // On Windows and Linux the app's messages also go to a file.
  await AppLog.start();

  // Preload the Liquid Glass shaders (non-blocking async I/O).
  await LiquidGlassWidgets.initialize();

  final storage = StorageService();
  if (readmeShotsEnabled) {
    // The README photos on a fake library: the real one doesn't open.
    await openReadmeDemoStorage(storage);
  } else {
    await storage.init();
  }
  await SyncService.load(storage);
  // Before the service reads the matches: the rule that recognizes
  // song versions has changed (v2: radio edits too), and the videos
  // the old one discarded must be retried.
  await storage.retireUnmatchedBefore(2);

  runApp(
    LiquidGlassWidgets.wrap(
      child: ProviderScope(
        overrides: [storageServiceProvider.overrideWithValue(storage)],
        child: const CrocutaApp(),
      ),
      brightnessResolver: Theme.maybeBrightnessOf,
      theme: buildGlassTheme(),
    ),
  );
}

class CrocutaApp extends StatelessWidget {
  const CrocutaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Crocuta',
      navigatorKey: rootNavigatorKey,
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      // No scrollbars, across the whole app: on desktop they appeared
      // on the edge of every list and broke the immersion — covers and
      // scrims that reach the edge, and a gray strip over them. You
      // still scroll, with trackpad, wheel or dragging.
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        scrollbars: false,
      ),
      // builder sits above the Navigator, so the shortcuts apply on every
      // route, including the full-screen player and the lyrics.
      // The live blobs' clock, one for the whole app (see
      // SpotMotionHost): here, under the MaterialApp, because it must know whether
      // reduced motion is on, and above every page and sheet.
      builder: (context, child) => _ReadmeShotsBoundary(
        child: TapOriginTracker(
          child: Consumer(
            builder: (context, ref, child) => SpotMotionHost(
              // The blobs move with the track playing, as much as
              // Settings say.
              beat: ref.read(playerProvider.notifier).beatPulse,
              intensity: ref.watch(spotsMusicProvider),
              child: TextPulse(
                enabled: ref.watch(textPulseProvider),
                child: child!,
              ),
            ),
            // The color of the playing track for everything that opens over
            // the pages — menus, sheets, alerts, the player — which lives on the
            // root navigator, outside the shell and its AccentScope. Without it,
            // the player's menus had the icons in the fallback purple.
            child: Consumer(
              builder: (context, ref, child) => AccentScope(
                artworkUrl: ref.watch(
                  playerProvider.select((s) => s.current?.thumbnailUrl ?? ''),
                ),
                child: child!,
              ),
              child: AppShortcuts(
                child: ToastHost(
                  child: _SnackBarHost(child: child ?? const SizedBox.shrink()),
                ),
              ),
            ),
          ),
        ),
      ),
      home: const _SessionGate(child: SheetUnderlay(child: AppShell())),
    );
  }
}

/// The root Scaffold, transparent, which only serves to show SnackBars.
///
/// ScaffoldMessenger draws them only in the outermost Scaffold, and
/// the app had none: the pages use GlassScaffold, which is not a
/// Scaffold. So "Playing next", "Sync failed" or the "Undo" after removing a
/// track stayed queued without appearing — and all popped up
/// together on opening the player, the only screen with a real Scaffold.
///
/// It sits above the Navigator, so it applies to every page, and lifts the
/// SnackBar above the tab bar and mini player, which would otherwise cover it.
class _SnackBarHost extends ConsumerWidget {
  final Widget child;

  const _SnackBarHost({required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        snackBarTheme: theme.snackBarTheme.copyWith(
          insetPadding: EdgeInsets.fromLTRB(
            AppSpacing.md,
            0,
            AppSpacing.md,
            bottomChromeInset(context, ref) + AppSpacing.xs,
          ),
        ),
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        // The keyboard is handled by the pages: resizing here would move
        // the whole app, tab bar included.
        resizeToAvoidBottomInset: false,
        body: child,
      ),
    );
  }
}

/// Restores the last playback session on launch and saves it on the way out.
///
/// Deliberately here, wrapping [MaterialApp.home], rather than inside the
/// shell: the shell is the part of the app most likely to be restructured,
/// and this hook must not disappear with it.
class _SessionGate extends ConsumerStatefulWidget {
  final Widget child;

  const _SessionGate({required this.child});

  @override
  ConsumerState<_SessionGate> createState() => _SessionGateState();
}

class _SessionGateState extends ConsumerState<_SessionGate> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();

    voiceRequests.addListener(_openVoice);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(playerProvider.notifier).restoreSession();
      // Siri: publishes the library index and picks up any
      // command left by an App Intent while the app was off.
      ref.read(siriServiceProvider).start();
      // Crocuta Connect: this device announces itself on the home network and
      // looks for the others.
      unawaited(ref.read(connectServiceProvider).start());
      // Bounded cache housekeeping, off the critical path.
      unawaited(ref.read(songPreloaderProvider).prune());
      // The videos saved in the library re-dressed as songs, in the background.
      ref.read(libraryTidyProvider);
      // One pass at startup, so what you added on the other
      // device is already there when you open the library. Silent: if it
      // is not configured or the network is missing, nothing happens.
      unawaited(runSync(ref));
      // A new version on GitHub: a few seconds after startup, with
      // music already resumed.
      if (!readmeShotsEnabled &&
          !Platform.environment.containsKey('FLUTTER_TEST')) {
        Future<void>.delayed(const Duration(seconds: 8), () {
          if (mounted) unawaited(checkForUpdates(ref));
        });
      }
    });

    _lifecycle = AppLifecycleListener(
      // "Play X on Crocuta" with the app already open brings us here:
      // the command was deposited a moment ago and must be picked up now.
      onResume: () =>
          unawaited(ref.read(siriServiceProvider).takePendingCommand()),
      onInactive: _save,
      onHide: _save,
      onPause: _save,
      // The reliable hook for ⌘Q and closing the window on macOS.
      onExitRequested: () async {
        _save();
        return ui.AppExitResponse.exit;
      },
    );
  }

  void _save() {
    ref.read(playerProvider.notifier).persistNow();
    // And one when the app stops: it is the moment when what you
    // did here must head out to the other devices.
    unawaited(runSync(ref));
  }

  void _openVoice() {
    final context = rootNavigatorKey.currentContext;
    if (context != null) unawaited(showVoiceSheet(context));
  }

  @override
  void dispose() {
    voiceRequests.removeListener(_openVoice);
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// In debug, with `--dart-define=README_SHOTS=...`, wraps the app in the
/// boundary that lib/dev/readme_shots.dart photographs and launches the tour of the
/// screens. Otherwise it does nothing.
class _ReadmeShotsBoundary extends ConsumerStatefulWidget {
  final Widget child;

  const _ReadmeShotsBoundary({required this.child});

  @override
  ConsumerState<_ReadmeShotsBoundary> createState() =>
      _ReadmeShotsBoundaryState();
}

class _ReadmeShotsBoundaryState extends ConsumerState<_ReadmeShotsBoundary> {
  @override
  void initState() {
    super.initState();
    if (readmeShotsEnabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) => runReadmeShots(ref));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!readmeShotsEnabled) return widget.child;
    return RepaintBoundary(key: readmeShotsBoundary, child: widget.child);
  }
}
