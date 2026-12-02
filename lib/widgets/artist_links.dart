import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../models/artist_names.dart';
import '../models/track.dart';
import '../navigation.dart';
import '../providers.dart';
import 'toast.dart';

/// A track's "artist" field, with each name clickable on its own.
///
/// A track with a feat carries several artists in a single string, but the
/// model has only one `artistId` — the main performer's. Here the string
/// is split and, for names without an id, the artist is resolved by
/// searching for it: better a search than a dead name you click in vain.
class ArtistLinks extends ConsumerWidget {
  /// The names to make clickable, in the order they are read.
  final List<String> names;

  /// The id of the first name, when known: without it, opening it means a
  /// search.
  final String? primaryId;

  final TextStyle? style;
  final TextAlign align;

  /// From a track's artists: artist field plus the guests in the title.
  ArtistLinks({
    super.key,
    required Track track,
    this.style,
    this.align = TextAlign.center,
  }) : names = allArtists(track).isEmpty ? [track.author] : allArtists(track),
       primaryId = track.artistId;

  /// From a ready-made list: used by the album page, which has the name
  /// of the record's artist but not a track to derive it from.
  const ArtistLinks.names({
    super.key,
    required this.names,
    this.primaryId,
    this.style,
    this.align = TextAlign.center,
  });

  /// They delegate to the pure file: reading the names is also needed by the
  /// service, which cannot import a widget. They stay exposed here because they
  /// are the natural entry point for whoever works on the UI.
  static List<String> splitArtists(String author) =>
      ArtistNames.splitArtists(author);

  static List<String> featuredFromTitle(String title) =>
      ArtistNames.featuredFromTitle(title);

  /// All the track's artists, without repetitions.
  ///
  /// The same name can appear both in the artist field and in the title, and
  /// the title itself can repeat the same group twice.
  static List<String> allArtists(Track track) {
    final seen = <String>{};
    final out = <String>[];
    for (final n in [
      ...splitArtists(track.author),
      ...featuredFromTitle(track.title),
    ]) {
      if (seen.add(n.toLowerCase())) out.add(n);
    }
    return out;
  }

  Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    String name,
    bool isPrimary,
  ) async {
    // The main performer already has their id: no search to do.
    if (isPrimary && primaryId != null) {
      openArtist(context, primaryId!, name);
      return;
    }

    final nav = Navigator.of(context);
    try {
      final results = await ref.read(youtubeServiceProvider).search(name);
      if (results.artists.isEmpty) {
        showToast('No Page for $name', icon: Icons.person_off_rounded);
        return;
      }
      final artist = results.artists.first;
      openArtist(nav.context, artist.browseId, artist.title);
    } catch (e) {
      showToast("Couldn't Open $name", icon: Icons.error_outline_rounded);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final base = style ?? context.texts.bodyLarge;

    if (names.length <= 1) {
      final name = names.isEmpty ? '' : names.first;
      if (name.isEmpty) return const SizedBox.shrink();
      return _LinkText(
        text: name,
        style: base,
        onTap: () => _open(context, ref, name, true),
      );
    }

    return Wrap(
      alignment: align == TextAlign.center
          ? WrapAlignment.center
          : WrapAlignment.start,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var i = 0; i < names.length; i++) ...[
          if (i > 0)
            Text(', ', style: base?.copyWith(color: context.colors.textMuted)),
          _LinkText(
            text: names[i],
            style: base,
            onTap: () => _open(context, ref, names[i], i == 0),
          ),
        ],
      ],
    );
  }
}

class _LinkText extends StatefulWidget {
  final String text;
  final TextStyle? style;
  final VoidCallback onTap;

  const _LinkText({
    required this.text,
    required this.style,
    required this.onTap,
  });

  @override
  State<_LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<_LinkText> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Text(
          widget.text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: widget.style?.copyWith(
            // Underline only on hover: always-underlined text
            // among the player controls would be noise.
            decoration: _hover ? TextDecoration.underline : null,
            decorationColor: widget.style?.color,
          ),
        ),
      ),
    );
  }
}
