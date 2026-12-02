import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/content_width.dart';
import '../design/app_theme.dart';
import '../design/chrome.dart';
import '../models/artist.dart';
import '../navigation.dart';
import '../models/track.dart';
import '../providers.dart';
import '../shortcuts.dart';
import '../widgets/large_title.dart';
import '../widgets/empty_state.dart';
import '../widgets/media_card.dart';
import '../widgets/section_header.dart';
import '../widgets/track_context_menu.dart';
import '../widgets/track_tile.dart';
import '../widgets/video_card.dart';
import 'album_screen.dart';
import 'browse_screens.dart';
import 'artist_screen.dart';
import 'playlist_screen.dart';
import '../widgets/voice_sheet.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _controller = TextEditingController();
  String _query = '';
  List<String> _suggestions = [];
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _submit(String query) {
    final q = query.trim();
    if (q.isEmpty) return;
    _query = q;
    FocusScope.of(context).unfocus();
    ref.read(searchProvider.notifier).search(q);
  }

  void _onChanged(String v) {
    setState(() => _query = v);
    _debounce?.cancel();
    if (v.trim().isEmpty) {
      setState(() => _suggestions = []);
      return;
    }
    // Debounce: fetch suggestions only after a short pause in typing.
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final s = await ref.read(youtubeServiceProvider).getSuggestions(v.trim());
      if (mounted && _controller.text.trim() == v.trim()) {
        setState(() => _suggestions = s);
      }
    });
  }

  void _pickSuggestion(String s) {
    _controller.text = s;
    _controller.selection = TextSelection.collapsed(offset: s.length);
    setState(() => _suggestions = []);
    _submit(s);
  }

  @override
  Widget build(BuildContext context) {
    final search = ref.watch(searchProvider);

    // The big title and the field scroll with the page, as in the other
    // tabs: "Search" shrinks into the small title at the top. A single
    // list of slivers and not a fixed field above a list: with a still
    // field the title would have nothing to scroll with.
    //
    // The field sits in a single sliver, which stays built even when
    // it has scrolled off screen — a lazy list would throw it away —
    // so ⌘F always finds its node, and the field that receives focus
    // scrolls itself back into view.
    //
    // The frame sits outside the SafeArea: it must see the real safe area
    // to put the small title under the clock.
    return CollapsingTitleFrame(
      title: 'Search',
      child: SafeArea(
        bottom: false,
        // Centered column: results used to stretch across the whole window.
        child: ContentWidth(
          maxWidth: ContentWidth.wide,
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.only(top: topWindowInset(context)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Padding(
                        padding: EdgeInsets.fromLTRB(
                          AppSpacing.gutter,
                          AppSpacing.md,
                          AppSpacing.gutter,
                          AppSpacing.sm,
                        ),
                        child: LargeTitle('Search'),
                      ),
                      // The same margin as the content below: the field
                      // was at 16 and titles and tiles at 20, and the left
                      // edge was off by four pixels.
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.gutter,
                          0,
                          AppSpacing.gutter,
                          AppSpacing.xs,
                        ),
                        child: _field(),
                      ),
                    ],
                  ),
                ),
              ),
              ..._buildBody(search),
              SliverPadding(
                padding: EdgeInsets.only(
                  bottom: listBottomPadding(context, ref),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field() {
    // The field is a large row in the titles typeface: in Blob
    // searching is writing on black, not filling a capsule. The line
    // below lights up in the track color when you are in it.
    final big = context.texts.headlineMedium?.copyWith(fontSize: 34);
    return SearchFieldShortcuts(
      child: SizedBox(
        child: TextField(
          controller: _controller,
          focusNode: ref.watch(searchFocusProvider),
          textInputAction: TextInputAction.search,
          onSubmitted: _submit,
          onChanged: _onChanged,
          textAlignVertical: TextAlignVertical.center,
          // No spell-check squiggles under the typed text.
          enableSuggestions: false,
          autocorrect: false,
          spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
          style: big,
          cursorColor: context.colors.accent,
          decoration: InputDecoration(
            // What can be searched, not where it comes from: "on YouTube"
            // talked about the engine, not about the music.
            hintText: 'Artists, songs, lyrics…',
            hintStyle: big?.copyWith(color: context.colors.textFaint),
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 30,
              color: context.colors.accentMuted,
            ),
            prefixIconConstraints: const BoxConstraints(minWidth: 46),
            suffixIcon: _query.isEmpty
                ? voiceSupported
                      ? IconButton(
                          tooltip: 'Ask with your voice',
                          color: context.colors.accent,
                          icon: const Icon(Icons.mic_rounded, size: 26),
                          onPressed: () => showVoiceSheet(context),
                        )
                      : null
                : IconButton(
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      _debounce?.cancel();
                      _controller.clear();
                      setState(() {
                        _query = '';
                        _suggestions = [];
                      });
                      ref.read(searchProvider.notifier).clear();
                    },
                  ),
            border: UnderlineInputBorder(
              borderSide: BorderSide(
                color: Colors.white.withValues(alpha: 0.16),
              ),
            ),
            enabledBorder: UnderlineInputBorder(
              borderSide: BorderSide(
                color: Colors.white.withValues(alpha: 0.16),
              ),
            ),
            focusedBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: context.colors.accent, width: 2),
            ),
            filled: false,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 12),
          ),
        ),
      ),
    );
  }

  /// The body below the field, as a sliver of the same list.
  List<Widget> _buildBody(SearchResult search) {
    // A message in the middle of the remaining space, not at the top.
    List<Widget> centered(Widget child) => [
      SliverFillRemaining(hasScrollBody: false, child: Center(child: child)),
    ];

    // Suggestions take over while the typed query hasn't been submitted yet.
    if (_suggestions.isNotEmpty && search.query != _query.trim()) {
      return [
        SliverList.builder(
          itemCount: _suggestions.length,
          itemBuilder: (context, i) {
            final s = _suggestions[i];
            return ListTile(
              leading: const Icon(Icons.search, color: Colors.white54),
              title: Text(s),
              onTap: () => _pickSuggestion(s),
            );
          },
        ),
      ];
    }
    if (search.isLoading) {
      return centered(const CircularProgressIndicator());
    }
    if (search.error != null) {
      return centered(
        Padding(
          padding: const EdgeInsets.all(24),
          child: Text(search.error!, textAlign: TextAlign.center),
        ),
      );
    }
    // Until something has been typed, the page is not empty: there are
    // the earlier searches and what is playing now. All of it disappears at the first
    // character, because from then on you are searching for something else.
    if (search.query.isEmpty && _query.isEmpty) {
      return [_Landing(onPick: _pickSuggestion)];
    }
    if (search.query.isEmpty) {
      return centered(
        const EmptyState(
          icon: Icons.music_note_rounded,
          title: 'Listen to your music',
          message: 'Search for an artist, an album or a song.',
        ),
      );
    }
    if (search.tracks.isEmpty &&
        search.artists.isEmpty &&
        search.albums.isEmpty &&
        search.playlists.isEmpty &&
        search.videos.isEmpty) {
      return centered(const Text('No results.'));
    }

    return [_ResultsView(search: search)];
  }
}

/// Results grouped in sections like the major music apps: Artists, Songs,
/// Albums, Playlists.
class _ResultsView extends ConsumerWidget {
  final SearchResult search;

  const _ResultsView({required this.search});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The videos: a separate category, before the tracks when the main
    // result is a video (a remix released only on YouTube), after
    // otherwise. Tapping one plays it, with the other videos queued.
    final videos = search.videos.isEmpty
        ? const <Widget>[]
        : <Widget>[
            const SectionHeader(title: 'Videos'),
            VideoRail(
              videos: search.videos,
              onPlay: (v) => ref
                  .read(playerProvider.notifier)
                  .playTrack(v, queue: search.videos),
            ),
          ];
    final children = <Widget>[
      if (search.topIsVideo) ...videos,
      if (search.artists.isNotEmpty) ...[
        const SectionHeader(title: 'Artists'),
        MediaCardRail(
          height: 150,
          itemCount: search.artists.length,
          itemBuilder: (_, i) => MediaCard(
            width: 96,
            circle: true,
            imageUrl: search.artists[i].thumbnailUrl,
            title: search.artists[i].title,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => ArtistScreen(
                  browseId: search.artists[i].browseId,
                  name: search.artists[i].title,
                ),
              ),
            ),
          ),
        ),
      ],
      if (search.tracks.isNotEmpty) ...[
        const SectionHeader(title: 'Songs'),
        for (final track in search.tracks) _SongRow(track: track),
      ],
      if (!search.topIsVideo) ...videos,
      if (search.albums.isNotEmpty) ...[
        const SectionHeader(title: 'Albums'),
        MediaCardRail(
          itemCount: search.albums.length,
          itemBuilder: (_, i) => MediaCard(
            imageUrl: search.albums[i].thumbnailUrl,
            title: search.albums[i].title,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => AlbumScreen(
                  browseId: search.albums[i].browseId,
                  title: search.albums[i].title,
                ),
              ),
            ),
          ),
        ),
      ],
      if (search.playlists.isNotEmpty) ...[
        const SectionHeader(title: 'Playlists'),
        MediaCardRail(
          itemCount: search.playlists.length,
          itemBuilder: (_, i) => MediaCard(
            imageUrl: search.playlists[i].thumbnailUrl,
            title: search.playlists[i].title,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => PlaylistScreen(
                  browseId: search.playlists[i].browseId,
                  title: search.playlists[i].title,
                ),
              ),
            ),
          ),
        ),
      ],
      const SizedBox(height: 32),
    ];

    // The bottom margin — tab bar and mini player float above — is
    // added by the page's list, after this sliver.
    return SliverList.list(children: children);
  }
}

class _SongRow extends ConsumerWidget {
  final Track track;

  /// The queue to start by tapping the row. Normally the search
  /// results; on the landing page they are instead the tracks of the moment, which
  /// are not in `searchProvider`.
  final List<Track>? queue;

  const _SongRow({required this.track, this.queue});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final search = ref.watch(searchProvider);
    final player = ref.watch(playerProvider);
    final isCurrent = player.current?.id == track.id;

    return TrackTile(
      track: track,
      isCurrent: isCurrent,
      isPlaying: isCurrent && player.isPlaying,
      onTap: () {
        final p = ref.read(playerProvider.notifier);
        p.playTrack(track, queue: queue ?? search.tracks);
      },
      onArtistTap: track.artistId != null
          ? () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) =>
                    ArtistScreen(browseId: track.artistId!, name: track.author),
              ),
            )
          : null,
      // A single "…", as in Apple, in place of three icons per row: heart,
      // queue and playlist repeated for every result were a column of
      // buttons that read before the titles. The same actions — and the
      // others — are in the track menu, which also opens with right
      // click or long press.
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (track.playsShort case final plays?)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.xs),
              child: Text(
                plays,
                style: context.texts.bodySmall?.copyWith(
                  color: context.colors.textFaint,
                  fontFeatures: AppTypography.tabular,
                ),
              ),
            ),
          Builder(
            builder: (buttonContext) => IconButton(
              icon: Icon(
                Icons.more_horiz_rounded,
                color: context.colors.textMuted,
              ),
              tooltip: 'More',
              onPressed: () {
                final box = buttonContext.findRenderObject() as RenderBox;
                showTrackMenu(
                  context,
                  ref,
                  track,
                  globalPosition: box.localToGlobal(
                    box.size.bottomCenter(Offset.zero),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// The search page before anything is typed.
///
/// Recent searches used to be in Home, where they were the only thing that
/// had nothing to do with listening: a list of words you typed belongs
/// where you would retype them. Below, what every music app
/// puts in place of an empty page — what is playing now, the charts,
/// the new releases — which here comes from YouTube Music.
class _Landing extends ConsumerWidget {
  /// A recent search tapped: it is also written into the field, not just
  /// run, otherwise the field stays empty above the results.
  final ValueChanged<String> onPick;

  const _Landing({required this.onPick});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(searchHistoryProvider);
    final explore = ref.watch(exploreProvider);

    return SliverList.list(
      children: [
        if (history.isNotEmpty) ...[
          // The earlier searches, from the most recent: "Clear" removes them all.
          SectionHeader(
            title: 'Recently searched',
            trailing: TextButton(
              onPressed: () => ref.read(searchHistoryProvider.notifier).clear(),
              child: Text(
                'Clear',
                style: TextStyle(color: context.colors.accent),
              ),
            ),
          ),
          // The searched words, scattered as words and not in a list:
          // they are recognized at a glance, and the most recent is the
          // biggest. The cross appears on mouse hover.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
            child: Wrap(
              spacing: AppSpacing.lg,
              runSpacing: AppSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                for (final (i, q) in history.take(8).indexed)
                  _RecentWord(
                    text: q,
                    size: (34 - i * 3).clamp(20, 34).toDouble(),
                    onTap: () => onPick(q),
                    onRemove: () =>
                        ref.read(searchHistoryProvider.notifier).remove(q),
                  ),
              ],
            ),
          ),
        ],

        // The categories to browse, as in Apple's search: the thing
        // to do when you don't yet know what to search for.
        if (ref.watch(categoriesProvider).valueOrNull case final groups?
            when groups.isNotEmpty) ...[
          SectionHeader(
            title: 'Browse',
            onTitleTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const CategoriesScreen())),
          ),
          CategoryGrid(
            // Two full rows, with as many columns as fit: how many tiles
            // are needed only the grid knows, which knows the width.
            rows: 2,
            // A few moods and a few genres, not just the first ones: the
            // first are all moods. Alternated, so the mix holds
            // whatever the number of tiles that fit.
            items: [
              for (var i = 0; i < groups.first.items.length; i++) ...[
                groups.first.items[i],
                if (groups.length > 1 && i < groups[1].items.length)
                  groups[1].items[i],
              ],
              if (groups.length > 1)
                ...groups[1].items.skip(groups.first.items.length),
            ],
          ),
        ],

        explore.when(
          loading: () => const Padding(
            padding: EdgeInsets.only(top: AppSpacing.huge),
            child: Center(child: CircularProgressIndicator()),
          ),
          // A page that fails to load goes back to the previous one,
          // instead of showing an error for something nobody
          // asked for: here we came to search.
          error: (e, _) => const Padding(
            padding: EdgeInsets.only(top: AppSpacing.huge),
            child: EmptyState(
              icon: Icons.music_note_rounded,
              title: 'Listen to your music',
              message: 'Search for an artist, an album or a song.',
            ),
          ),
          data: (page) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (page.trending.isNotEmpty) ...[
                const SectionHeader(title: 'Trending now'),
                // Five and not twenty: below are the charts and the
                // new releases, and a long list would push them off screen —
                // that is, it would hide the very sections this
                // page exists for.
                for (final track in page.trending.take(5))
                  _SongRow(track: track, queue: page.trending),
              ],
              _ChartRail(title: 'Charts', cards: page.charts),
              _ChartRail(title: 'Global charts', cards: page.globalCharts),
              if (page.newReleases.isNotEmpty) ...[
                const SectionHeader(title: 'New releases'),
                MediaCardRail(
                  itemCount: page.newReleases.length.clamp(0, 20),
                  itemBuilder: (_, i) => MediaCard(
                    imageUrl: page.newReleases[i].thumbnailUrl,
                    title: page.newReleases[i].title,
                    subtitle: page.newReleases[i].subtitle,
                    onTap: () => openAlbum(
                      context,
                      page.newReleases[i].browseId,
                      title: page.newReleases[i].title,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ChartRail extends StatelessWidget {
  final String title;
  final List<AlbumCard> cards;

  const _ChartRail({required this.title, required this.cards});

  @override
  Widget build(BuildContext context) {
    if (cards.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(title: title),
        MediaCardRail(
          itemCount: cards.length,
          itemBuilder: (_, i) => MediaCard(
            imageUrl: cards[i].thumbnailUrl,
            title: cards[i].title,
            subtitle: cards[i].subtitle,
            onTap: () =>
                openPlaylist(context, cards[i].browseId, cards[i].title),
          ),
        ),
      ],
    );
  }
}

/// A recent search, as a word.
class _RecentWord extends StatefulWidget {
  final String text;
  final double size;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  const _RecentWord({
    required this.text,
    required this.size,
    required this.onTap,
    required this.onRemove,
  });

  @override
  State<_RecentWord> createState() => _RecentWordState();
}

class _RecentWordState extends State<_RecentWord> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onLongPress: widget.onRemove,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              widget.text,
              style: context.texts.headlineMedium?.copyWith(
                fontSize: widget.size,
                color: _hover ? colors.accent : colors.accentMuted,
              ),
            ),
            // The cross only on mouse hover, and without taking up space
            // when absent: on the phone the words sit close together, and they are
            // removed by long press.
            if (_hover)
              IconButton(
                tooltip: 'Remove',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: colors.textFaint,
                ),
                onPressed: widget.onRemove,
              ),
          ],
        ),
      ),
    );
  }
}
