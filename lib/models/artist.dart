import 'track.dart';

/// A collection of albums (or singles) shown in a carousel on an artist page.
class AlbumCard {
  final String browseId;
  final String title;
  final String subtitle;
  final String thumbnailUrl;

  const AlbumCard({
    required this.browseId,
    required this.title,
    required this.subtitle,
    required this.thumbnailUrl,
  });
}

/// The "show all" of a section of the artist page.
///
/// The artist page is a preview: five tracks out of eighty-one, ten
/// singles out of twenty-eight. The rest sits behind a second request, and
/// this is the ticket to make it — YouTube Music does not serve it with
/// the browseId alone, it also wants its `params`.
class SectionLink {
  final String title;
  final String browseId;
  final String? params;

  /// Whether behind it there is a list of tracks instead of a grid of covers.
  final bool songs;

  const SectionLink({
    required this.title,
    required this.browseId,
    this.params,
    this.songs = false,
  });

  /// Equality by value: this is the key of a provider family, and
  /// with identity alone a reloaded artist page would build a new one,
  /// repeating a request we had already made.
  @override
  bool operator ==(Object other) =>
      other is SectionLink &&
      other.browseId == browseId &&
      other.params == params &&
      other.songs == songs;

  @override
  int get hashCode => Object.hash(browseId, params, songs);
}

/// An artist page: top songs plus carousels of albums, singles and playlists.
class ArtistPage {
  final String browseId;
  final String name;
  final String? thumbnailUrl;
  final List<Track> topSongs;
  final List<AlbumCard> albums;
  final List<AlbumCard> singles;
  final List<AlbumCard> playlists;

  /// The artists YouTube Music suggests to whoever listens to this one.
  final List<AlbumCard> similar;

  /// "49,7 Mln ascoltatori mensili", as YouTube Music writes it.
  final String? monthlyListeners;

  /// Where the arrow next to a section title leads, when there is one.
  /// Nothing when that section is already complete: albums sometimes are.
  final SectionLink? topSongsMore;
  final SectionLink? albumsMore;
  final SectionLink? singlesMore;

  const ArtistPage({
    required this.browseId,
    required this.name,
    this.thumbnailUrl,
    this.topSongs = const [],
    this.albums = const [],
    this.singles = const [],
    this.playlists = const [],
    this.similar = const [],
    this.monthlyListeners,
    this.topSongsMore,
    this.albumsMore,
    this.singlesMore,
  });
}
