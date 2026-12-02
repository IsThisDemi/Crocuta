import 'artist.dart';
import 'track.dart';

/// A music album (or single/EP) with its track list.
class Album {
  final String browseId;
  final String title;
  final String artist;

  /// The artist page's id, when YouTube Music links it in the byline.
  final String? artistId;

  final String? year;

  /// What kind of record it is: "Album", "Single", "EP". YouTube Music writes it before
  /// the year, and on the page it takes the place that genre has in Apple's.
  final String? kind;

  /// "14 brani • 1 ora e 1 minuto", as YouTube Music writes it: count
  /// and total duration already formatted and translated.
  final String? summary;
  final String thumbnailUrl;
  final List<Track> tracks;

  /// The shelves YouTube Music puts at the bottom of the page: "Other
  /// versions", "Releases for you". With the title they give them — they are
  /// recommendations from other artists, not "more from this one", and calling them that
  /// would have been false.
  final List<(String, List<AlbumCard>)> shelves;

  const Album({
    required this.browseId,
    required this.title,
    required this.artist,
    this.artistId,
    this.year,
    this.kind,
    this.summary,
    required this.thumbnailUrl,
    this.tracks = const [],
    this.shelves = const [],
  });
}
