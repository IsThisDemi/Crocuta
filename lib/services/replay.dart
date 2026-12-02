import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/artist.dart';
import '../models/artist_names.dart';
import '../models/track.dart';
import '../providers.dart';

/// Which period to summarise.
enum ReplayPeriod {
  week('Week', 'this week'),
  month('Month', 'this month'),
  year('Year', 'this year'),
  allTime('All Time', 'yet');

  /// Short, to fit four in a selector as wide as a phone.
  final String label;

  /// Per le frasi: "Nothing played this week".
  final String phrase;
  const ReplayPeriod(this.label, this.phrase);

  /// Since when it counts. Null for "all time".
  ///
  /// The week starts on Monday, as in the Italian calendar, and everything
  /// starts at midnight: "this month" on the first of the month at 9 must
  /// already contain the 8 o'clock listening.
  DateTime? start(DateTime now) => switch (this) {
    week => DateTime(now.year, now.month, now.day - (now.weekday - 1)),
    month => DateTime(now.year, now.month),
    year => DateTime(now.year),
    allTime => null,
  };
}

/// A track in the ranking.
class ReplayTrack {
  final Track track;
  final int plays;
  final int seconds;
  const ReplayTrack(this.track, this.plays, this.seconds);
}

/// An artist in the ranking.
class ReplayArtist {
  final String name;
  final String? artistId;
  final String artwork;
  final int plays;
  final int seconds;
  const ReplayArtist({
    required this.name,
    required this.artwork,
    required this.plays,
    required this.seconds,
    this.artistId,
  });
}

/// An album in the ranking.
class ReplayAlbum {
  final AlbumCard album;
  final int plays;
  const ReplayAlbum(this.album, this.plays);
}

/// The summary of a period.
class ReplaySummary {
  final int plays;
  final int seconds;
  final int songs;

  /// How many different artists, all of them: [artists] is only the
  /// ranking, the top twelve. The minutes card counted that, and said "12
  /// artists" to anyone who had listened to more.
  final int artistCount;
  final List<ReplayTrack> tracks;
  final List<ReplayArtist> artists;
  final List<ReplayAlbum> albums;

  /// Since when individual listens are recorded. The periods before that
  /// cannot be reconstructed, and the page must say so instead of showing
  /// a half-empty month as if it were true.
  final DateTime? countingSince;

  const ReplaySummary({
    this.plays = 0,
    this.seconds = 0,
    this.songs = 0,
    this.artistCount = 0,
    this.tracks = const [],
    this.artists = const [],
    this.albums = const [],
    this.countingSince,
  });
}

/// The summary of [period], like Apple's Replay.
///
/// "All time" reads the totals, which count from the app's first day; the
/// other periods the log of individual listens, which exists since this
/// page did. The rankings are by time listened, as in Replay: ten listens
/// skipped after thirty seconds are not worth a whole album.
ReplaySummary buildReplay({
  required ReplayPeriod period,
  required DateTime now,
  required Map<String, TrackStats> allTime,
  required List<(String, DateTime, int)> log,
  required Map<String, Track> tracks,
  Map<String, String> artistPhotos = const {},
}) {
  final plays = <String, int>{};
  final seconds = <String, int>{};
  final since = period.start(now);
  if (since == null) {
    // The all-time totals can be inflated: an old version of the app, on
    // another device, also counted time spent paused, and the sync keeps
    // the higher value. Hope showed up as 29 listens for 68 minutes, the
    // maximum cap, when the log had 19 for 16 minutes. Where there is a
    // log it wins; the listens older than the log are estimated with the
    // average duration that track has in the log, and without a log at
    // most the track's duration.
    final logPlays = <String, int>{};
    final logSecs = <String, int>{};
    for (final (id, _, secs) in log) {
      logPlays[id] = (logPlays[id] ?? 0) + 1;
      logSecs[id] = (logSecs[id] ?? 0) + secs;
    }
    for (final e in allTime.entries) {
      final id = e.key;
      final count = e.value.playCount;
      final total = e.value.totalSeconds;
      final lp = logPlays[id] ?? 0;
      final ls = logSecs[id] ?? 0;
      final older = math.max(0, count - lp);
      final duration = tracks[id]?.duration?.inSeconds;
      final perPlay = lp > 0
          ? ls / lp
          : count == 0
          ? 0.0
          : math.min(total / count, (duration ?? total / count).toDouble());
      plays[id] = math.max(count, lp);
      seconds[id] = math.min(total, ls + (older * perPlay).round());
    }
  } else {
    for (final (id, at, secs) in log) {
      if (at.isBefore(since)) continue;
      plays[id] = (plays[id] ?? 0) + 1;
      seconds[id] = (seconds[id] ?? 0) + secs;
    }
  }

  int byTime(int sa, int pa, int sb, int pb) =>
      sb != sa ? sb.compareTo(sa) : pb.compareTo(pa);

  final ranked = <ReplayTrack>[
    for (final id in plays.keys)
      if (tracks[id] case final t?) ReplayTrack(t, plays[id]!, seconds[id]!),
  ]..sort((a, b) => byTime(a.seconds, a.plays, b.seconds, b.plays));

  final aPlays = <String, int>{};
  final aSecs = <String, int>{};
  final aId = <String, String>{};
  final aArt = <String, String>{};
  final alPlays = <String, int>{};
  final alCard = <String, AlbumCard>{};
  // From the most listened: so an artist's fallback cover is that of their
  // most listened track, not just any one.
  for (final r in ranked) {
    final t = r.track;
    final name = ArtistNames.splitArtists(t.author).firstOrNull ?? t.author;
    aPlays[name] = (aPlays[name] ?? 0) + r.plays;
    aSecs[name] = (aSecs[name] ?? 0) + r.seconds;
    if (t.artistId != null) aId.putIfAbsent(name, () => t.artistId!);
    if (t.thumbnailUrl.isNotEmpty) aArt.putIfAbsent(name, () => t.thumbnailUrl);
    if (t.albumId case final album?) {
      alPlays[album] = (alPlays[album] ?? 0) + r.plays;
      alCard.putIfAbsent(
        album,
        () => AlbumCard(
          browseId: album,
          title: t.albumName ?? t.title,
          subtitle: name,
          thumbnailUrl: t.thumbnailUrl,
        ),
      );
    }
  }

  final artists = [
    for (final name in aPlays.keys)
      ReplayArtist(
        name: name,
        artistId: aId[name],
        artwork: artistPhotos[name] ?? aArt[name] ?? '',
        plays: aPlays[name]!,
        seconds: aSecs[name]!,
      ),
  ]..sort((a, b) => byTime(a.seconds, a.plays, b.seconds, b.plays));

  final albums = [
    for (final id in alPlays.keys) ReplayAlbum(alCard[id]!, alPlays[id]!),
  ]..sort((a, b) => b.plays.compareTo(a.plays));

  return ReplaySummary(
    plays: plays.values.fold(0, (a, b) => a + b),
    seconds: seconds.values.fold(0, (a, b) => a + b),
    songs: plays.values.where((p) => p > 0).length,
    tracks: ranked.take(25).toList(),
    artistCount: artists.length,
    artists: artists.take(12).toList(),
    albums: albums.take(12).toList(),
    countingSince: log.isEmpty
        ? null
        : log.map((e) => e.$2).reduce((a, b) => a.isBefore(b) ? a : b),
  );
}

final replayProvider = Provider.family<ReplaySummary, ReplayPeriod>((
  ref,
  period,
) {
  // statsProvider changes on every recorded listen, and the log is written
  // first: watching it is enough to keep the page up to date.
  final allTime = ref.watch(statsProvider);
  final storage = ref.read(storageServiceProvider);
  // The freshest tracks last, so that they win: recents and favorites may
  // have been cleaned up (videos recast as songs) since the last listen.
  final tracks = {
    ...storage.statTracks,
    for (final t in ref.watch(favoritesProvider)) t.id: t,
    for (final t in ref.watch(recentlyPlayedProvider)) t.id: t,
  };
  return buildReplay(
    period: period,
    now: DateTime.now(),
    allTime: allTime,
    log: storage.playLog,
    tracks: tracks,
    artistPhotos: {
      for (final a in ref.watch(followsProvider))
        if (a.thumbnailUrl != null) a.name: a.thumbnailUrl!,
    },
  );
});
