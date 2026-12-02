import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../design/accent.dart';
import '../design/chrome.dart';
import '../navigation.dart';
import '../providers.dart';
import '../widgets/app_background.dart';
import '../widgets/den_rail.dart';
import '../widgets/word_tab_bar.dart';
import 'home_content.dart';
import 'library_screen.dart';
import 'queue_screen.dart';
import 'search_screen.dart';

/// The shell: four sections, each with its own navigator, and the track
/// being listened to always within reach.
///
/// Two shapes, depending on the width:
///
/// * Wide (the Mac, the iPad in landscape): the "den" on the left, with
///   the sections as big words and at the bottom the track being listened
///   to with its controls. The content takes the rest.
/// * Narrow (the phone): the same words at the bottom, with the mini
///   player above, on a black that fades upwards.
///
/// No glass: in Macchia the chrome is solid black and the colour is
/// brought by the track: the blob next to the active word, the play
/// button, the cover. Each section keeps its own stack of pages, and
/// tapping the active section again returns to its initial page, as on iOS.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  /// From this width up the navigation sits in the den on the left.
  static const double railBreakpoint = 860;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  static const _tabCount = 4;

  static const _destinations = [
    DenDestination('Home', Icons.home_rounded),
    DenDestination('Search', Icons.search_rounded),
    DenDestination('Library', Icons.library_music_rounded),
    DenDestination('Queue', Icons.queue_music_rounded),
  ];

  /// The keys live in navigation.dart: they are also needed by whoever
  /// opens a page from outside the shell, for example the player.
  List<GlobalKey<NavigatorState>> get _navKeys => tabNavigatorKeys;

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
    );
  }

  void _onTabSelected(int i) {
    if (i == ref.read(navTabProvider)) {
      // Tapping again on the section you are on takes it back to its
      // initial page, as on iOS; if you are already there, it scrolls to the top.
      final nav = _navKeys[i].currentState;
      if (nav != null && nav.canPop()) {
        nav.popUntil((r) => r.isFirst);
      } else if (_navKeys[i].currentContext case final ctx?) {
        scrollFirstListToTop(ctx);
      }
      return;
    }
    ref.read(navTabProvider.notifier).select(i);
  }

  Widget _tabRoot(int i) => switch (i) {
    0 => const HomeContent(),
    1 => const SearchScreen(),
    2 => const LibraryScreen(),
    _ => const QueueScreen(),
  };

  @override
  Widget build(BuildContext context) {
    final index = ref.watch(navTabProvider);
    // Whoever opens a page from outside must know which tab to put it in.
    activeTab = index;
    final artwork = ref.watch(
      playerProvider.select((s) => s.current?.thumbnailUrl ?? ''),
    );

    final pages = _SectionFade(
      index: index,
      child: IndexedStack(
        index: index,
        children: [
          for (var i = 0; i < _tabCount; i++)
            Navigator(
              key: _navKeys[i],
              onGenerateRoute: (settings) => MaterialPageRoute(
                settings: settings,
                builder: (_) => _tabRoot(i),
              ),
            ),
        ],
      ),
    );

    // The chrome follows the track BEING LISTENED TO, not the page you are
    // looking at. Album and artist have their own AccentScope further down
    // the tree, so their colour wins for their own content.
    return AccentScope(
      artworkUrl: artwork,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          final nav = _navKeys[ref.read(navTabProvider)].currentState;
          if (nav != null && nav.canPop()) {
            nav.pop();
          } else if (ref.read(navTabProvider) != NavTabController.home) {
            ref.read(navTabProvider.notifier).select(NavTabController.home);
          }
        },
        // A Material under everything: without it, every Text takes
        // Flutter's error style and the InkWells have nowhere to draw.
        child: Material(
          color: AppColors.ink900,
          child: LayoutBuilder(
            builder: (context, box) {
              final rail = box.maxWidth >= AppShell.railBreakpoint;
              if (rail) return _wide(context, box, index, pages);
              return _narrow(context, index, pages);
            },
          ),
        ),
      ),
    );
  }

  Widget _wide(
    BuildContext context,
    BoxConstraints box,
    int index,
    Widget pages,
  ) {
    final mq = MediaQuery.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DenRail(
          destinations: _destinations,
          selected: index,
          onSelected: _onTabSelected,
        ),
        Expanded(
          // The pages measure the window to choose the columns: they must
          // see the space they really have, not the one with the den
          // included.
          child: MediaQuery(
            data: mq.copyWith(
              size: Size(box.maxWidth - DenRail.width, mq.size.height),
            ),
            child: ChromeLayout(
              rail: true,
              child: Stack(
                fit: StackFit.expand,
                children: [const AppBackground(), pages],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _narrow(BuildContext context, int index, Widget pages) {
    return ChromeLayout(
      rail: false,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const AppBackground(),
          pages,
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: WordTabBar(
              destinations: _destinations,
              selected: index,
              onSelected: _onTabSelected,
            ),
          ),
        ],
      ),
    );
  }
}

/// The section change: a quick fade. The pages inside open as a blob;
/// going from one section to another is a different gesture, lighter, and
/// here it is enough for the new section to appear without a jolt.
class _SectionFade extends StatefulWidget {
  final int index;
  final Widget child;

  const _SectionFade({required this.index, required this.child});

  @override
  State<_SectionFade> createState() => _SectionFadeState();
}

class _SectionFadeState extends State<_SectionFade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    value: 1,
  );

  @override
  void didUpdateWidget(_SectionFade old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: CurvedAnimation(
      parent: _c,
      curve: Curves.easeOut,
    ).drive(Tween(begin: 0.0, end: 1.0)),
    child: widget.child,
  );
}
