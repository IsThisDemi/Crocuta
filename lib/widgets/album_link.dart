import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../models/track.dart';
import '../navigation.dart';

/// The track's album name, clickable like the artists are.
///
/// It sits between the title and the performers because it's a fact about the track, not about
/// whoever plays it: reading from the top you get title, where it is, and whose it is.
///
/// It doesn't hide when the album isn't known yet: it stays absent until
/// it arrives, and appears without moving anything, because the block below
/// occupies the line anyway.
class AlbumLink extends StatelessWidget {
  final Track track;
  final TextStyle? style;

  const AlbumLink({super.key, required this.track, this.style});

  @override
  Widget build(BuildContext context) {
    final name = track.albumName;
    if (name == null || name.trim().isEmpty) return const SizedBox.shrink();

    final id = track.albumId;
    final base =
        style ??
        context.texts.bodyMedium?.copyWith(color: context.colors.textMuted);

    // Without browseId the name stays written but muted: a line that disappears
    // as soon as the information arrives would move the whole block.
    if (id == null) {
      return Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: base?.copyWith(color: context.colors.textFaint),
      );
    }

    // The same white as the performers' names: they're two lines of the same
    // card and coloring only one made it look like from another genre.
    return GestureDetector(
      onTap: () => openAlbum(context, id, title: name),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: base,
        ),
      ),
    );
  }
}
