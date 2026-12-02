import '../models/track.dart';

/// From which track the radio asks for similar ones.
///
/// Before it was always the playing track: after the first round, a track
/// that came from the radio itself, and then a similar of the similar. A chain that
/// moved further away at every step, and in half an hour you were in another genre.
/// Now the radio stays anchored to where it started:
///
/// 1. first the tracks not coming from the radio — the track you
///    started it from, or the collection you were listening to —, from the closest to
///    the current track going backwards: the latest ones are the mood of now;
/// 2. once those are done, the radio tracks you listened to all the way
///    through ([liked]): the radio widens following what you liked, not
///    what happened. A skipped one guides nothing.
///
/// Each track serves as a starting point only once ([used]). Null if
/// none is left.
Track? pickRadioSeed({
  required List<Track> queue,
  required int current,
  required Set<String> radioIds,
  required Set<String> liked,
  required Set<String> used,
}) {
  final upTo = current.clamp(0, queue.length - 1);
  for (final fromRadio in [false, true]) {
    for (var i = upTo; i >= 0; i--) {
      final t = queue[i];
      if (used.contains(t.id)) continue;
      final isRadio = radioIds.contains(t.id);
      if (isRadio != fromRadio) continue;
      if (isRadio && !liked.contains(t.id)) continue;
      return t;
    }
  }
  return null;
}

/// The radio tracks of a starting point that can still be
/// added: not already in the queue, not recently listened to, without duplicates.
List<Track> freshRadio(
  List<Track> pool, {
  required Set<String> inQueue,
  required Set<String> recentlyHeard,
}) {
  final seen = <String>{};
  return [
    for (final t in pool)
      if (!inQueue.contains(t.id) &&
          !recentlyHeard.contains(t.id) &&
          seen.add(t.id))
        t,
  ];
}

/// Whether a radio track was listened to "all the way": at least
/// 80% — or up to half a minute from the end, which with AutoMix is where the
/// next track already begins.
bool listenedThrough(Duration listened, Duration? length) {
  if (length == null || length <= Duration.zero) {
    return listened >= const Duration(minutes: 2);
  }
  return listened >= length * 0.8 ||
      listened >= length - const Duration(seconds: 30);
}
