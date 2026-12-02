import 'package:flutter/material.dart';

import '../models/track.dart';

/// The playlists that make themselves, from your listening: like Apple
/// Music's "Made for You", but computed here, without sending anything to
/// anyone.
enum SmartKind {
  onRepeat(
    'On Repeat',
    'Your most played of the last 30 days',
    Icons.repeat_rounded,
    [Color(0xFFFF5E62), Color(0xFFFF9966)],
  ),
  recentlyLiked(
    'Recently Liked',
    'The songs you liked lately',
    Icons.favorite_rounded,
    [Color(0xFFEC4899), Color(0xFF8B5CF6)],
  ),
  lateNight(
    'Late Night',
    'What you play between 10 pm and 4 am',
    Icons.nightlight_round,
    [Color(0xFF1E3A8A), Color(0xFF7C3AED)],
  ),
  forgotten(
    'Forgotten Favorites',
    'Liked songs you haven\'t played in a while',
    Icons.history_rounded,
    [Color(0xFF0EA5A4), Color(0xFF22C55E)],
  ),
  discoverWeekly(
    'Discover Weekly',
    'New to you, picked from what you play most. Every Monday',
    Icons.explore_rounded,
    [Color(0xFF22D3EE), Color(0xFF6366F1)],
  ),
  dailyMix(
    'Daily Mix',
    'Songs you know and new ones, around the same sound',
    Icons.album_rounded,
    [Color(0xFFF59E0B), Color(0xFFEF4444)],
  );

  final String title;
  final String subtitle;
  final IconData icon;
  final List<Color> colors;

  const SmartKind(this.title, this.subtitle, this.icon, this.colors);
}

class SmartPlaylist {
  final SmartKind kind;
  final List<Track> tracks;

  /// For playlists of which there is more than one of the same kind — the
  /// Daily Mixes —: their own name, description and colors.
  final String? _id;
  final String? _title;
  final String? _subtitle;
  final List<Color>? _colors;

  const SmartPlaylist(
    this.kind,
    this.tracks, {
    String? id,
    String? title,
    String? subtitle,
    List<Color>? colors,
  }) : _id = id,
       _title = title,
       _subtitle = subtitle,
       _colors = colors;

  String get id => _id ?? kind.name;
  String get title => _title ?? kind.title;
  String get subtitle => _subtitle ?? kind.subtitle;
  List<Color> get colors => _colors ?? kind.colors;
}

/// A play from the log: which song, when, for how many seconds.
typedef Play = (String id, DateTime at, int seconds);

/// At most how many: a playlist to listen to again, not an archive.
const int smartLimit = 50;

/// Songs counted by plays, most played first; ties go to the one played
/// longest. Only those with at least [minPlays] plays: a single one
/// isn't "on loop".
List<Track> _ranked(
  Iterable<Play> plays,
  Map<String, Track> tracks, {
  int minPlays = 2,
}) {
  final count = <String, int>{};
  final secs = <String, int>{};
  for (final (id, _, s) in plays) {
    count[id] = (count[id] ?? 0) + 1;
    secs[id] = (secs[id] ?? 0) + s;
  }
  final ids =
      [
        for (final e in count.entries)
          if (e.value >= minPlays && tracks.containsKey(e.key)) e.key,
      ]..sort((a, b) {
        final byCount = count[b]!.compareTo(count[a]!);
        return byCount != 0 ? byCount : secs[b]!.compareTo(secs[a]!);
      });
  return [for (final id in ids.take(smartLimit)) tracks[id]!];
}

/// The most played of the last 30 days.
List<Track> onRepeat(
  List<Play> log,
  Map<String, Track> tracks, {
  required DateTime now,
}) {
  final since = now.subtract(const Duration(days: 30));
  return _ranked(log.where((p) => p.$2.isAfter(since)), tracks);
}

/// What you listen to at night, between 22 and 4, on any day.
List<Track> lateNight(List<Play> log, Map<String, Track> tracks) => _ranked(
  log.where((p) {
    final h = p.$2.hour;
    return h >= 22 || h < 4;
  }),
  tracks,
);

/// Favorites added in the last 30 days, most recent first. If there are
/// few, the last added ones anyway: the playlist mustn't stay empty in a
/// month when you didn't add any hearts.
List<Track> recentlyLiked(
  List<Track> favorites,
  Map<String, int> addedAt, {
  required DateTime now,
}) {
  final dated = [
    for (final t in favorites)
      if ((addedAt[t.id] ?? 0) > 0) t,
  ]..sort((a, b) => addedAt[b.id]!.compareTo(addedAt[a.id]!));
  final since = now.subtract(const Duration(days: 30)).millisecondsSinceEpoch;
  final recent = [
    for (final t in dated)
      if (addedAt[t.id]! >= since) t,
  ];
  return (recent.length >= 10 ? recent : dated.take(25))
      .take(smartLimit)
      .toList();
}

/// Favorites you haven't played in over two months, most forgotten first.
///
/// The last play counts; a favorite never played here counts from the
/// date you added it, because the play log is younger than the library.
/// Those added recently are not forgotten.
List<Track> forgotten(
  List<Track> favorites,
  Map<String, DateTime> lastPlayed,
  Map<String, int> addedAt, {
  required DateTime now,
}) {
  final before = now.subtract(const Duration(days: 60));
  DateTime? last(Track t) {
    final played = lastPlayed[t.id];
    if (played != null) return played;
    final added = addedAt[t.id] ?? 0;
    return added > 0 ? DateTime.fromMillisecondsSinceEpoch(added) : null;
  }

  final old = [
    for (final t in favorites)
      if (last(t) case final d? when d.isBefore(before)) t,
  ]..sort((a, b) => last(a)!.compareTo(last(b)!));
  return old.take(smartLimit).toList();
}
