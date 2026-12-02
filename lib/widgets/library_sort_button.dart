import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../services/library_sort.dart';
import '../services/storage_service.dart';
import 'empty_state.dart';
import 'glass_surfaces.dart';
import 'liquid.dart';

/// Where a library page remembers how you left it.
///
/// Track collections ([songs]) keep the sort in `song_sort`,
/// where liked tracks and playlists already saved it: whoever had chosen
/// "Artist" finds it again. Albums, artists and playlists in `library_sort`. The
/// filters, for all, in `library_filters`. Without [page] — a playlist
/// that doesn't have an id yet — the view lasts while the page is open.
class LibraryViewStore {
  final StorageService storage;
  final String? page;
  final List<SortKey> options;
  final List<SongFilter> filters;
  final bool songs;

  const LibraryViewStore(
    this.storage,
    this.page, {
    required this.options,
    this.filters = const [],
    this.songs = false,
  });

  LibraryView load() {
    final key = page;
    if (key == null) return LibraryView.initial(options);
    return LibraryView.decode(
      songs ? storage.songSort(key) : storage.librarySort(key),
      filters.isEmpty ? const {} : storage.libraryFilters(key),
      options: options,
      allowed: filters,
    );
  }

  void save(LibraryView view) {
    final key = page;
    if (key == null) return;
    songs
        ? storage.setSongSort(key, view.encodeSort)
        : storage.setLibrarySort(key, view.encodeSort);
    if (filters.isNotEmpty) storage.setLibraryFilters(key, view.encodeFilters);
  }
}

enum _Clear { filters }

/// "Sort By" and the filters: a single button at the top right, with the app's
/// glass menu.
///
/// In the menu first the sort entries — a checkmark on the active one, with
/// the direction written beside it ("Title · A to Z") — then the filters, with
/// a checkmark if on. Tapping the active entry flips the direction, like the columns
/// of Music on the Mac.
///
/// When the view isn't the default one the button takes the accent
/// color: a filtered list, or one in an unexpected order, mustn't
/// look like a library that's missing tracks.
class LibrarySortButton extends StatelessWidget {
  final LibraryView view;
  final List<SortKey> options;
  final List<SongFilter> filters;
  final ValueChanged<LibraryView> onChanged;

  /// A glass circle, like the other buttons on a collection's pages;
  /// `false` to sit inside [SubPage]'s capsule, which already
  /// has the glass.
  final bool glass;

  const LibrarySortButton({
    super.key,
    required this.view,
    required this.options,
    required this.onChanged,
    this.filters = const [],
    this.glass = false,
  });

  static const double _menuWidth = 250;

  static const _icons = {
    SortKey.added: Icons.schedule_rounded,
    SortKey.updated: Icons.update_rounded,
    SortKey.followed: Icons.person_add_alt_rounded,
    SortKey.playlist: Icons.format_list_numbered_rounded,
    SortKey.title: Icons.sort_by_alpha_rounded,
    SortKey.name: Icons.sort_by_alpha_rounded,
    SortKey.artist: Icons.person_rounded,
    SortKey.album: Icons.album_rounded,
    SortKey.plays: Icons.bar_chart_rounded,
    SortKey.duration: Icons.timer_outlined,
    SortKey.year: Icons.calendar_today_rounded,
  };

  static const _filterIcons = {
    SongFilter.downloaded: Icons.download_done_rounded,
    SongFilter.clean: Icons.explicit_outlined,
  };

  String get _tooltip {
    final sort = 'Sort by ${view.sort.label}, ${view.direction}';
    if (view.filters.isEmpty) return sort;
    return '$sort · ${[for (final f in view.filters) f.label].join(', ')}';
  }

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    // Below the button, with the right edge about at its own: the button sits
    // on the right edge, and the menu keeps itself inside the screen on its own.
    final corner = box.localToGlobal(Offset(box.size.width, box.size.height));
    final picked = await showGlassMenu<Object>(
      context: context,
      globalPosition: Offset(corner.dx - _menuWidth, corner.dy + 6),
      items: [
        for (final s in options)
          GlassMenuItem(
            value: s,
            icon: s == view.sort ? Icons.check_rounded : _icons[s]!,
            label: s == view.sort ? '${s.label} · ${view.direction}' : s.label,
          ),
        for (final f in filters)
          GlassMenuItem(
            value: f,
            icon: view.filters.contains(f)
                ? Icons.check_rounded
                : _filterIcons[f]!,
            label: f.label,
          ),
        if (view.filters.isNotEmpty)
          const GlassMenuItem(
            value: _Clear.filters,
            icon: Icons.filter_alt_off_rounded,
            label: 'Clear Filters',
          ),
      ],
    );
    switch (picked) {
      case SortKey s:
        onChanged(view.pick(s));
      case SongFilter f:
        onChanged(view.toggle(f));
      case _Clear.filters:
        onChanged(view.withoutFilters);
    }
  }

  @override
  Widget build(BuildContext context) {
    // The icon says what's inside: arrows where you only sort,
    // the lined funnel where you can also filter.
    final icon = filters.isEmpty
        ? Icons.swap_vert_rounded
        : Icons.filter_list_rounded;
    final tint = view.isCustom(options) ? context.colors.accent : null;
    if (glass) {
      return Builder(
        builder: (context) => GlassCircleIconButton(
          icon: icon,
          iconColor: tint,
          tooltip: _tooltip,
          onPressed: () => _open(context),
        ),
      );
    }
    return Builder(
      builder: (context) => IconButton(
        icon: Icon(icon, size: 24, color: tint),
        tooltip: _tooltip,
        onPressed: () => _open(context),
      ),
    );
  }
}

/// The empty state of a list emptied by filters: it says which filters are
/// on and turns them off with a tap. Without it, "no tracks" on a library
/// of eight hundred reads as a lost library.
class FilteredEmptyState extends StatelessWidget {
  final LibraryView view;

  /// The collection's name: "Liked Songs", "Downloads".
  final String collection;

  /// The search in progress, if any: filters and search add up.
  final String query;
  final VoidCallback onClear;

  const FilteredEmptyState({
    super.key,
    required this.view,
    required this.collection,
    required this.onClear,
    this.query = '',
  });

  @override
  Widget build(BuildContext context) {
    final names = [for (final f in view.filters) f.label].join(', ');
    final q = query.trim();
    return EmptyState(
      icon: Icons.filter_list_off_rounded,
      title: 'No matching songs',
      message:
          'Filters on: $names.\n'
          'Nothing in $collection${q.isEmpty ? '' : ' matching "$q"'} '
          'gets through.',
      actionLabel: 'Clear Filters',
      onAction: onClear,
    );
  }
}
