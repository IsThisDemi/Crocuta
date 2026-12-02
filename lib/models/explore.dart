import 'artist.dart';
import 'track.dart';

/// What to put in front of whoever opens search without having typed yet.
///
/// They're the three things every music app puts in place of an empty
/// page: what's hot now, the charts and the new releases. They come from two
/// different requests to YouTube Music, but to the viewer they're one thing.
class ExplorePage {
  /// The songs of the moment, playable right away.
  final List<Track> trending;

  /// The charts of one's own country, as playlists to open.
  final List<AlbumCard> charts;

  /// The worldwide charts.
  final List<AlbumCard> globalCharts;

  /// Albums and singles just released.
  final List<AlbumCard> newReleases;

  const ExplorePage({
    this.trending = const [],
    this.charts = const [],
    this.globalCharts = const [],
    this.newReleases = const [],
  });

  bool get isEmpty =>
      trending.isEmpty &&
      charts.isEmpty &&
      globalCharts.isEmpty &&
      newReleases.isEmpty;
}

/// A category to browse: "Chill", "Hip-Hop", "Workout".
///
/// The color is the one YouTube Music gives it: it's what makes the
/// categories a grid you recognize at a glance, like Apple's
/// "Browse Categories" in search.
class BrowseCategory {
  final String title;
  final int color;

  /// What to pass to the request to open it.
  final String params;

  const BrowseCategory({
    required this.title,
    required this.color,
    required this.params,
  });
}

/// A group of categories: "Moods & moments", "Genres".
class CategoryGroup {
  final String title;
  final List<BrowseCategory> items;

  const CategoryGroup({required this.title, required this.items});
}
