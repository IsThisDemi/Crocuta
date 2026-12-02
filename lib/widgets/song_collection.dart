import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../design/spot.dart';
import '../models/track.dart';
import '../shortcuts.dart';
import 'thumbnail.dart';
import 'toast.dart';

/// The pieces common to the pages of a collection of your own tracks:
/// liked and playlists. Search, "Undo" after removing a track and the
/// mosaic cover; sorting and filters live in `library_sort_button.dart`,
/// because albums, artists and downloads use them too.

/// Announces that a track was removed, with "Undo" to put it back.
///
void showRemovedSnack({
  required Track track,
  required String from,
  required VoidCallback undo,
}) {
  showToast(
    'Removed from $from',
    icon: Icons.remove_circle_outline_rounded,
    actionLabel: 'Undo',
    onAction: undo,
  );
}

/// A playlist's cover: the first four covers as a mosaic.
///
/// Like Apple Music for playlists without an image of their own. With
/// fewer than four different albums the mosaic would repeat the same
/// image, so the first cover stays whole; without tracks, a note on a
/// dark background.
class PlaylistMosaic extends StatelessWidget {
  final List<Track> tracks;

  const PlaylistMosaic({super.key, required this.tracks});

  @override
  Widget build(BuildContext context) {
    final seen = <String>{};
    final covers = [
      for (final t in tracks)
        if (t.thumbnailUrl.isNotEmpty && seen.add(t.thumbnailUrl))
          t.thumbnailUrl,
    ];
    // The whole mosaic is a single blob, not four: the seed is the first
    // cover, which is also the playlist's image, so the blob stays the
    // same as the row in the library and the detail.
    return Spot(
      seed: covers.isEmpty ? '' : covers.first,
      rim: Colors.white.withValues(alpha: 0.08),
      child: _tiles(context, covers),
    );
  }

  Widget _tiles(BuildContext context, List<String> covers) {
    if (covers.isEmpty) {
      return ColoredBox(
        color: AppColors.ink600,
        child: LayoutBuilder(
          builder: (context, c) => Icon(
            Icons.music_note_rounded,
            color: context.colors.textMuted,
            size: c.maxWidth * 0.4,
          ),
        ),
      );
    }
    if (covers.length < 4) return Thumbnail(url: covers.first);
    return Column(
      children: [
        for (final row in [covers.sublist(0, 2), covers.sublist(2, 4)])
          Expanded(
            child: Row(
              children: [
                for (final url in row) Expanded(child: Thumbnail(url: url)),
              ],
            ),
          ),
      ],
    );
  }
}

/// "Find in ...": filters the list as you type.
class SongFindField extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  /// The collection's name, for the "Find in" hint followed by the name.
  final String collection;

  const SongFindField({
    super.key,
    required this.controller,
    required this.onChanged,
    required this.collection,
  });

  /// Below this number of tracks the field does not appear: a list that
  /// fits on one screen is scrolled before you would type.
  static const minTracks = 8;

  @override
  Widget build(BuildContext context) {
    // An underlined row as wide as the list, not a centred grey capsule: in
    // Macchia fields are text on black, and the line lights up in the
    // album's colour when you type.
    return SearchFieldShortcuts(
      child: SizedBox(
        height: 44,
        child: TextField(
          controller: controller,
          onChanged: onChanged,
          textAlignVertical: TextAlignVertical.center,
          enableSuggestions: false,
          autocorrect: false,
          spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
          style: context.texts.titleMedium,
          cursorColor: context.colors.accent,
          decoration: InputDecoration(
            hintText: 'Find in $collection',
            hintStyle: context.texts.titleMedium?.copyWith(
              color: context.colors.textFaint,
              fontWeight: FontWeight.w500,
            ),
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 22,
              color: context.colors.accentMuted,
            ),
            prefixIconConstraints: const BoxConstraints(minWidth: 34),
            suffixIcon: ListenableBuilder(
              listenable: controller,
              builder: (context, _) => controller.text.isEmpty
                  ? const SizedBox.shrink()
                  : IconButton(
                      icon: const Icon(Icons.cancel_rounded, size: 18),
                      tooltip: 'Clear',
                      onPressed: () {
                        controller.clear();
                        onChanged('');
                      },
                    ),
            ),
            border: UnderlineInputBorder(
              borderSide: BorderSide(
                color: Colors.white.withValues(alpha: 0.14),
              ),
            ),
            enabledBorder: UnderlineInputBorder(
              borderSide: BorderSide(
                color: Colors.white.withValues(alpha: 0.14),
              ),
            ),
            focusedBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: context.colors.accent, width: 1.6),
            ),
            filled: false,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 10),
          ),
        ),
      ),
    );
  }
}
