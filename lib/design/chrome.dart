import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';
import 'tokens.dart';
import '../widgets/word_tab_bar.dart';

/// Height taken at the bottom by the navigation and the mini player.
///
/// Pushed screens (artist, album, playlist) know nothing about the shell's
/// chrome above them: without this margin the last rows of a list stay
/// covered. With the rail on the left (wide window) there is nothing to
/// avoid at the bottom.
double bottomChromeInset(BuildContext context, WidgetRef ref) {
  // On the root navigator the chrome is not drawn at all: the margin would
  // just be dead space at the bottom of the list.
  if (ChromeAbsent.of(context)) return 0;
  if (ChromeLayout.isRail(context)) return 0;
  final hasTrack = ref.watch(playerProvider.select((s) => s.current != null));
  // The row of cover and satellites and, with a track, title and thread;
  // the safe area below is part of the bar.
  return WordTabBar.heightFor(hasTrack: hasTrack) +
      MediaQuery.paddingOf(context).bottom;
}

/// The shape the shell has taken: rail on the left or bar at the bottom.
class ChromeLayout extends InheritedWidget {
  final bool rail;

  const ChromeLayout({super.key, required this.rail, required super.child});

  static bool isRail(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChromeLayout>()?.rail ?? false;

  @override
  bool updateShouldNotify(ChromeLayout oldWidget) => oldWidget.rail != rail;
}

/// Handy for lists' `padding`.
double listBottomPadding(BuildContext context, WidgetRef ref) =>
    bottomChromeInset(context, ref) + AppSpacing.md;

/// Signals that there is no chrome below to avoid.
///
/// The mirror of [WindowInsetApplied]: screens pushed on the root
/// navigator (player, queue opened from there, lyrics) cover the tab bar
/// and mini player, so lists must not leave room for them.
class ChromeAbsent extends InheritedWidget {
  const ChromeAbsent({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChromeAbsent>() != null;

  @override
  bool updateShouldNotify(ChromeAbsent oldWidget) => false;
}

/// Signals that the margin for the traffic lights has already been applied
/// higher up in the tree.
///
/// Needed because pushed screens are reached by two different routes:
/// album and artist live inside a tab (so already inside the shell's
/// margin), while player, lyrics and equalizer live on the root navigator
/// and must add the margin themselves. Without this signal the former would
/// end up with double the space.
class WindowInsetApplied extends InheritedWidget {
  const WindowInsetApplied({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WindowInsetApplied>() != null;

  @override
  bool updateShouldNotify(WindowInsetApplied oldWidget) => false;
}

/// To pass to `GlassScaffold.topEdgeFadeExtent` on pages with the glass
/// bar at the top.
///
/// The package's fade, outside a `GlassPage`, is a solid-colour gradient
/// painted *over* the content, and normally covers the status bar plus the
/// bar (`appBarHeight`, 44 by default, plus 20). The system glass then
/// refracted a dark veil instead of what scrolls, and looked opaque.
/// Removing the bar's height leaves only the status bar: the time can
/// still be read over a light cover, and the real content passes under the
/// glass.
const double statusBarOnlyFade = -44;

/// Whether the fade at the top is needed: only where there is a status bar.
///
/// On the Mac there is no clock to make readable, and the fade stayed
/// there as a black strip on the window's edge, right where the blurred
/// background should reach all the way to the top.
bool get hasStatusBarFade => Platform.isIOS || Platform.isAndroid;

/// Height of the glass top bar.
///
/// It lives here and not in the widget because the bar floats over the
/// content: the pages that scroll under it must know how much space to
/// leave, otherwise the first thing they draw ends up behind the glass.
const double topBarHeight = 52;

/// How far the content of a page with the bar must be inset from the top.
///
/// It includes the safe area: the bar itself sits inside a `SafeArea`, so
/// on iPhone it goes below the notch, and an inset that did not count it
/// would leave the content higher than the bar, tucked behind it. On macOS
/// that value is zero and [topWindowInset] takes care of avoiding the
/// traffic lights, which is why the calculation worked out there anyway
/// and the defect only showed on the phone.
double topBarInset(BuildContext context) =>
    MediaQuery.paddingOf(context).top +
    AppSpacing.xs +
    topWindowInset(context) +
    topBarHeight +
    AppSpacing.sm;

/// How far to inset from the top when the page starts on its own.
///
/// It is the phone's safe area plus the space of the window's traffic
/// lights: the margin needed by a screen that has no bar above it.
///
/// Zero when someone else has already put that margin. It is needed by a
/// screen that lives in two places: the queue is the root of a tab (and
/// there it puts the margin itself) but it also opens from the playing
/// track inside a `SubPage`, which already has its own bar and inset.
/// Adding them up, the queue opened with two hundred pixels of emptiness
/// above the title.
double topContentInset(BuildContext context) {
  if (TopInsetApplied.of(context)) return 0;
  return MediaQuery.paddingOf(context).top + topWindowInset(context);
}

/// Signals that the top inset has already been applied higher up.
class TopInsetApplied extends InheritedWidget {
  const TopInsetApplied({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TopInsetApplied>() != null;

  @override
  bool updateShouldNotify(TopInsetApplied oldWidget) => false;
}

/// Space to leave at the top on macOS.
///
/// The window uses `fullSizeContentView`: the content reaches the top edge
/// and the traffic lights float over it, so without this margin the first
/// title ends up under the window's buttons.
///
/// Returns 0 when an ancestor has already applied it.
double topWindowInset(BuildContext context) {
  if (!Platform.isMacOS) return 0;
  if (WindowInsetApplied.of(context)) return 0;
  return 28;
}
