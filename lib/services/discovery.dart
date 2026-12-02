import 'package:flutter/material.dart';

import '../models/artist_names.dart';
import '../models/track.dart';

/// Discovery of new music: Discover Weekly and the Daily Mixes.
///
/// All from your listens and from YouTube's radios, computed here: the
/// radios of the tracks you listen to most say what is near your tastes,
/// and your listens say what you already know.

/// A track's main artist: the first of the names.
String mainArtist(Track t) =>
    ArtistNames.splitArtists(t.author).firstOrNull ?? t.author;

/// Discover Weekly: the tracks you have never heard, from the radios of
/// your most listened.
///
/// It counts how many radios propose the same track: appearing near two or
/// three tracks you love is a stronger signal than appearing near one. On
/// a tie, position counts: YouTube puts the closest at the top. At most
/// two tracks per artist, because a discovery playlist made of a single
/// artist discovers nothing.
List<Track> pickDiscover(
  List<List<Track>> radios,
  Set<String> heard, {
  int limit = 30,
}) {
  final count = <String, int>{};
  final bestRank = <String, int>{};
  final byId = <String, Track>{};
  for (final radio in radios) {
    final seen = <String>{};
    for (var i = 0; i < radio.length; i++) {
      final t = radio[i];
      if (heard.contains(t.id) || !seen.add(t.id)) continue;
      byId[t.id] = t;
      count[t.id] = (count[t.id] ?? 0) + 1;
      final r = bestRank[t.id];
      if (r == null || i < r) bestRank[t.id] = i;
    }
  }
  final ids = byId.keys.toList()
    ..sort((a, b) {
      final c = count[b]!.compareTo(count[a]!);
      return c != 0 ? c : bestRank[a]!.compareTo(bestRank[b]!);
    });
  final perArtist = <String, int>{};
  final out = <Track>[];
  for (final id in ids) {
    final t = byId[id]!;
    final artist = mainArtist(t).toLowerCase();
    if ((perArtist[artist] ?? 0) >= 2) continue;
    perArtist[artist] = (perArtist[artist] ?? 0) + 1;
    out.add(t);
    if (out.length >= limit) break;
  }
  return out;
}

/// A Daily Mix: the tracks you know around an artist you listen to, and
/// the new ones close to them, alternating. [seeds] are your tracks by
/// that artist; [radios] their radios.
List<Track> buildMix({
  required List<Track> seeds,
  required List<List<Track>> radios,
  required Set<String> heard,
  int known = 12,
  int fresh = 13,
}) {
  final knownOut = <Track>[];
  final freshOut = <Track>[];
  final seen = <String>{};
  for (final t in seeds) {
    if (seen.add(t.id) && knownOut.length < known) knownOut.add(t);
  }
  // The radios read by rows, one track from each at a time: so the mix
  // draws from all of them, not only the first.
  final longest = radios.fold(0, (n, r) => r.length > n ? r.length : n);
  for (var i = 0; i < longest; i++) {
    for (final r in radios) {
      if (i >= r.length) continue;
      final t = r[i];
      if (!seen.add(t.id)) continue;
      if (heard.contains(t.id)) {
        if (knownOut.length < known) knownOut.add(t);
      } else if (freshOut.length < fresh) {
        freshOut.add(t);
      }
    }
  }
  // Alternating: a track you know, a new one.
  final out = <Track>[];
  for (var i = 0; i < knownOut.length || i < freshOut.length; i++) {
    if (i < knownOut.length) out.add(knownOut[i]);
    if (i < freshOut.length) out.add(freshOut[i]);
  }
  return out;
}

/// The artists for the Daily Mixes: the most listened, each with their
/// most listened tracks (up to [perArtist]). [plays] are the listens per
/// track, [tracks] the known tracks.
List<(String artist, List<Track> seeds)> mixArtists(
  Map<String, int> plays,
  Map<String, Track> tracks, {
  int artists = 4,
  int perArtist = 3,
}) {
  final byArtist = <String, List<String>>{};
  final artistPlays = <String, int>{};
  final names = <String, String>{};
  for (final e in plays.entries) {
    final t = tracks[e.key];
    if (t == null) continue;
    final name = mainArtist(t);
    final key = name.toLowerCase();
    names[key] = name;
    (byArtist[key] ??= []).add(e.key);
    artistPlays[key] = (artistPlays[key] ?? 0) + e.value;
  }
  final top = artistPlays.keys.toList()
    ..sort((a, b) => artistPlays[b]!.compareTo(artistPlays[a]!));
  return [
    for (final key in top.take(artists))
      (
        names[key]!,
        [
          for (final id
              in (byArtist[key]!
                    ..sort((a, b) => plays[b]!.compareTo(plays[a]!)))
                  .take(perArtist))
            tracks[id]!,
        ],
      ),
  ];
}

/// The Daily Mixes' colours, one per mix, like Spotify's numbered covers:
/// they are recognisable at a glance.
const dailyMixColors = [
  [Color(0xFFF59E0B), Color(0xFFEF4444)],
  [Color(0xFF10B981), Color(0xFF3B82F6)],
  [Color(0xFFA855F7), Color(0xFFEC4899)],
  [Color(0xFF84CC16), Color(0xFF14B8A6)],
];

/// The Monday of the week of [d]: Discover Weekly changes then.
String weekKey(DateTime d) {
  final monday = DateTime(d.year, d.month, d.day - (d.weekday - 1));
  return '${monday.year}-${monday.month}-${monday.day}';
}

String dayKey(DateTime d) => '${d.year}-${d.month}-${d.day}';
