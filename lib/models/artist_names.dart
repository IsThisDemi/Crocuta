/// Reads artist names from the YouTube Music fields.
///
/// It lives here, and not inside the widget that makes them clickable,
/// because the service that builds tracks needs it too: a service must not
/// import a widget to normalize a string.
class ArtistNames {
  const ArtistNames._();

  /// Separators YouTube Music uses between several performers. The forms
  /// with spaces around them avoid splitting names that contain "x" or
  /// "and".
  static final _splitter = RegExp(
    // The word boundary goes RIGHT after the letters: with `\bfeat\.?\b`
    // the dot stayed outside the separator and ended up glued to the next
    // name (". Caio"). "e" and "x" separate only between spaces, otherwise
    // they would split any name that contains them.
    r'\s*(?:,|&|;|/|·|\bfeat\b\.?|\bft\b\.?|\bfeaturing\b|\bcon\b|\sx\s|\se\s|\band\b)\s*',
    caseSensitive: false,
  );

  /// Bracketed groups that list the guests: "(con X, Y)", "(feat. Z)",
  /// "(with W)".
  static final _featGroup = RegExp(
    r'[\(\[]\s*(?:con|feat\.?|ft\.?|featuring|with)\s+([^\)\]]+)[\)\]]',
    caseSensitive: false,
  );

  static List<String> splitArtists(String author) => author
      .split(_splitter)
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  /// Guests are often not in the artist field but in the title: YouTube
  /// Music leaves them where whoever uploaded the video put them. Without
  /// looking here too, only the main performer of a track with a feat would
  /// stay clickable.
  static List<String> featuredFromTitle(String title) {
    final out = <String>[];
    for (final m in _featGroup.allMatches(title)) {
      out.addAll(splitArtists(m.group(1) ?? ''));
    }
    return out;
  }

  /// The title without the repeated feat groups.
  ///
  /// YouTube Music returns some titles with the same group written twice,
  /// inside a single text run: "CLUB TEST (con IvanBi, Diss Gacha) (con
  /// IvanBi e Diss Gacha)". We don't compose it ourselves (verified on the
  /// raw data), but showing it twice is our choice, and that doubled title
  /// wraps every row where it appears.
  ///
  /// A group is removed only when all its guests are already named by an
  /// earlier one: "(con A, B) (con C)" stays intact, because C is not named
  /// elsewhere. So no name can disappear from the title.
  static String dedupeFeatGroups(String title) {
    final groups = _featGroup.allMatches(title).toList();
    if (groups.length < 2) return title;

    final kept = <Set<String>>[];
    final drop = <RegExpMatch>[];
    for (final g in groups) {
      final names = splitArtists(
        g.group(1) ?? '',
      ).map((n) => n.toLowerCase()).toSet();
      if (names.isEmpty) continue;
      if (kept.any((k) => names.difference(k).isEmpty)) {
        drop.add(g);
      } else {
        kept.add(names);
      }
    }
    if (drop.isEmpty) return title;

    final buffer = StringBuffer();
    var cursor = 0;
    for (final g in drop) {
      buffer.write(title.substring(cursor, g.start));
      cursor = g.end;
    }
    buffer.write(title.substring(cursor));
    // Removing a group in the middle leaves two adjacent spaces.
    return buffer.toString().replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }
}
