import 'package:flutter/material.dart';

import 'models/artist.dart';
import 'screens/album_screen.dart';
import 'screens/playlist_screen.dart';
import 'screens/section_screen.dart';
import 'screens/artist_screen.dart';

/// Pushes for the two destinations reachable from a track.
///
/// They live here rather than in the context menu so that menu code does not
/// have to import the screens, which import the track row, which builds the
/// menu. It is also the natural seam if a router ever arrives.

/// The root navigator, MaterialApp's: to open something above everything
/// even from where there is no context, like the voice assistant requested
/// from a link.
final rootNavigatorKey = GlobalKey<NavigatorState>();

/// How many tabs the shell has.
const int tabCount = 4;

/// The tabs' navigators.
///
/// They live here and not inside the shell because they're also needed from
/// outside: a page opened from the player must end up *inside* a tab, not
/// on top of it, otherwise it's born without the tab bar and without the
/// song playing.
final List<GlobalKey<NavigatorState>> tabNavigatorKeys = List.generate(
  tabCount,
  (_) => GlobalKey<NavigatorState>(),
);

/// The tab visible right now. The shell updates it.
///
/// It saves having to pass a `WidgetRef` to every open function: whoever
/// opens a page has no reason to know how the tabs are built.
int activeTab = 0;

/// Opens [page] inside the current tab, closing the player if it's open.
///
/// The player lives on the root navigator and covers the chrome, so
/// everything it opened was born without the tab bar and without the song
/// playing. Opening in the tab, the page inherits both.
///
/// Closing the player is also what avoids the closed loop: without it,
/// player -> album -> player -> album would stack a pair of screens for
/// every round, and the back button would go through them one by one.
/// This way instead the player gives way to the page, and to return to it
/// there's the now-playing bar — which is also how Apple Music behaves.
void openInTab(BuildContext context, Widget page) {
  final root = Navigator.of(context, rootNavigator: true);
  final tab = tabNavigatorKeys[activeTab].currentState;
  if (tab == null) {
    // No tab mounted (tests, or window closing): better to open where
    // possible than not to open.
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    return;
  }
  if (root.canPop()) root.pop();
  tab.push(MaterialPageRoute(builder: (_) => page));
}

void openArtist(BuildContext context, String browseId, String name) {
  openInTab(context, ArtistScreen(browseId: browseId, name: name));
}

void openAlbum(BuildContext context, String browseId, {String title = ''}) {
  openInTab(context, AlbumScreen(browseId: browseId, title: title));
}

/// A YouTube Music playlist: the charts are playlists.
void openPlaylist(BuildContext context, String browseId, String title) {
  openInTab(context, PlaylistScreen(browseId: browseId, title: title));
}

/// The full version of an artist page section.
void openSection(BuildContext context, SectionLink link) {
  openInTab(context, SectionScreen(link: link));
}

/// Scrolls the first vertical list under [context] to the top.
///
/// It serves the tab re-tap when you're already at its initial page: on iOS
/// it's the gesture to go back to the top. The list is looked for in the
/// tree instead of passing it a controller because the four tabs live in
/// an IndexedStack and all stay mounted: a shared controller would be
/// attached to four lists at once, and moving it would move them all.
///
/// The first *vertical* one: Home is full of horizontal rows of cards, and
/// those don't count. In depth the first one encountered is the page's
/// list, which contains the others.
///
/// Returns whether it found something to move.
bool scrollFirstListToTop(BuildContext context) {
  ScrollableState? found;
  void visit(Element e) {
    if (found != null) return;
    if (e is StatefulElement && e.state is ScrollableState) {
      final state = e.state as ScrollableState;
      if (axisDirectionToAxis(state.axisDirection) == Axis.vertical) {
        found = state;
        return;
      }
    }
    e.visitChildren(visit);
  }

  (context as Element).visitChildren(visit);
  final position = found?.position;
  if (position == null || position.pixels <= position.minScrollExtent) {
    return false;
  }
  position.animateTo(
    position.minScrollExtent,
    duration: const Duration(milliseconds: 380),
    curve: Curves.easeOutCubic,
  );
  return true;
}
