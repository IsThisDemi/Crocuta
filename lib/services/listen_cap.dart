/// The most a single play can be worth, in seconds.
///
/// A play doesn't last longer than the song: the extra time is an error,
/// not music. A 39-hour one came out, counted by the clock with a night
/// of pause in it. Half a minute of margin for AutoMix's speeds; with no
/// known duration, a quarter of an hour.
int listenCap(int? durationSeconds) =>
    durationSeconds != null && durationSeconds > 0
    ? durationSeconds + 30
    : 15 * 60;
