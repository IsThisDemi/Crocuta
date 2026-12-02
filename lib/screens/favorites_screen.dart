import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../models/track.dart';
import '../providers.dart';
import '../services/library_sort.dart';
import '../services/library_views.dart';
import '../widgets/detail_scaffold.dart';
import '../widgets/empty_state.dart';
import '../widgets/library_sort_button.dart';
import '../widgets/song_collection.dart';
import 'media_detail_page.dart';

/// The liked tracks, like an Apple Music playlist.
///
/// They aren't the "favorites among the saved": they're everything that's been
/// hearted, i.e. the library of tracks. That's why the page is
/// that of a collection — cover, Play and Shuffle, summary at the
/// bottom — and not a list with a lit heart on every row, which on a
/// page where everything is liked said nothing.
class FavoritesScreen extends ConsumerStatefulWidget {
  const FavoritesScreen({super.key});

  static const title = 'Liked Songs';

  @override
  ConsumerState<FavoritesScreen> createState() => _FavoritesScreenState();
}

class _FavoritesScreenState extends ConsumerState<FavoritesScreen> {
  final _search = TextEditingController();
  String _query = '';

  late final _store = LibraryViewStore(
    ref.read(storageServiceProvider),
    'liked',
    options: SortKey.liked,
    filters: SongFilter.values,
    songs: true,
  );
  late LibraryView _view = _store.load();

  /// The sorted list, rebuilt only when something that matters changes: the
  /// page also rebuilds on every track change, for the color, and
  /// reordering 842 tracks there would be wasted work.
  final _shown = Memo<List<Track>>();

  @override
  void initState() {
    super.initState();
    // Once at opening, not on every rebuild: inside build it
    // registered again on every frame in which the list changed.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ref.read(favoritesProvider).any((t) => t.duration == null)) {
        ref.read(favoritesProvider.notifier).enrichDurations();
      }
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _setView(LibraryView view) {
    setState(() => _view = view);
    _store.save(view);
  }

  Future<void> _remove(Track track) async {
    final undo = await ref.read(favoritesProvider.notifier).remove(track);
    showRemovedSnack(track: track, from: FavoritesScreen.title, undo: undo);
  }

  @override
  Widget build(BuildContext context) {
    final favorites = ref.watch(favoritesProvider);
    // The page takes the face of the playing track: its blurred
    // cover behind, as in an album, and its color in the heart and the
    // buttons. With nothing playing, that of the first liked one.
    final playing = ref.watch(
      playerProvider.select((s) => s.current?.thumbnailUrl),
    );
    final face = playing ?? favorites.firstOrNull?.thumbnailUrl ?? '';
    // Listens and downloaded ones are watched only when needed: without that,
    // every recorded listen and every download progress update
    // would rebuild the page for nothing.
    final stats = _view.sort == SortKey.plays ? ref.watch(statsProvider) : null;
    final downloads = _view.filters.contains(SongFilter.downloaded)
        ? ref.watch(downloadsProvider.select((d) => d.tracks))
        : null;
    final tracks = _shown(
      (favorites, _view, _query, stats, downloads),
      () => sortTracks(
        favorites,
        _view,
        query: _query,
        addedAt: ref.read(storageServiceProvider).marks('fav'),
        plays: {
          for (final e in (stats ?? const {}).entries) e.key: e.value.playCount,
        },
        downloaded: {for (final t in downloads ?? const <Track>[]) t.id},
      ),
    );
    final filtered = _view.filters.isNotEmpty;

    return DetailScaffold(
      actions: [
        if (favorites.length > 1 || _view.isCustom(SortKey.liked))
          LibrarySortButton(
            view: _view,
            options: SortKey.liked,
            filters: SongFilter.values,
            onChanged: _setView,
            glass: true,
          ),
      ],
      body: favorites.isEmpty
          ? const EmptyState(
              icon: Icons.favorite_border_rounded,
              title: 'No liked songs yet',
              message: 'Tap the heart on a song to add it here.',
            )
          : MediaDetailPage(
              detail: MediaDetail(
                title: FavoritesScreen.title,
                imageUrl: face,
                cover: const LikedSongsCover(),
                tracks: tracks,
                meta: const ['Playlist'],
                // The summary covers the whole collection even while searching:
                // under a search, "3 songs" would look like how many you have.
                // With a filter on it also says how many are visible, and
                // why.
                footnote: [
                  songsSummary(favorites),
                  if (filtered && _query.trim().isEmpty)
                    'Showing ${tracks.length}: '
                        '${[for (final f in _view.filters) f.label].join(', ')}',
                ],
                onSwipeRemove: _remove,
                tools: favorites.length < SongFindField.minTracks
                    ? null
                    : SongFindField(
                        controller: _search,
                        collection: FavoritesScreen.title,
                        onChanged: (q) => setState(() => _query = q),
                      ),
                empty: Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xl),
                  child: filtered
                      ? FilteredEmptyState(
                          view: _view,
                          collection: FavoritesScreen.title,
                          query: _query,
                          onClear: () => _setView(_view.withoutFilters),
                        )
                      : EmptyState(
                          icon: Icons.search_off_rounded,
                          title: 'No results',
                          message: 'Nothing in Liked Songs matches "$_query".',
                        ),
                ),
              ),
            ),
    );
  }
}

/// The cover of liked tracks: the heart on a full-color background.
///
/// Like the "Favorite Songs" cover in Apple Music, which is a star
/// on full pink: a collection that isn't an album needs a
/// face of its own. The color is the page's accent, i.e. that of the track
/// playing: it changes with it, while the heart stays.
class LikedSongsCover extends StatelessWidget {
  const LikedSongsCover({super.key});

  @override
  Widget build(BuildContext context) {
    final coral = context.colors.accent;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(coral, Colors.white, 0.18)!,
            coral,
            Color.lerp(coral, Colors.black, 0.35)!,
          ],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, c) => Icon(
          Icons.favorite_rounded,
          color: Colors.white,
          size: c.maxWidth * 0.42,
        ),
      ),
    );
  }
}
