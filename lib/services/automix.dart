import 'dart:math' as math;

import '../models/lyrics.dart';
import 'beat_analysis.dart';
import 'key_analysis.dart';
import 'mix_choice.dart';
import 'phrase_analysis.dart';

/// Where the vocals end: the last line with text, plus the time to sing it.
/// Null without synced lyrics.
Duration? vocalsEndOf(Lyrics? lyrics) {
  if (lyrics == null) return null;
  for (final line in lyrics.lines.reversed) {
    if (line.text.trim().isEmpty) continue;
    return line.time + const Duration(seconds: 4);
  }
  return null;
}

/// Where the vocals start: the first line with text. Null without synced
/// lyrics, or if the first line is in the first instants — lyrics that start
/// at zero are usually just out of sync.
Duration? vocalsStartOf(Lyrics? lyrics) {
  if (lyrics == null) return null;
  for (final line in lyrics.lines) {
    if (line.text.trim().isEmpty) continue;
    return line.time > const Duration(milliseconds: 500) ? line.time : null;
  }
  return null;
}

/// The state of a player during a mix, at halfway [t] (0-1): its volume
/// (0-1), the gain of the three bands in dB, the two filters and how much
/// tempo echo.
///
/// Everything only goes down: the volume doesn't exceed 1, the bands don't
/// exceed zero, the filters take away and the echo takes the place of the dry
/// sound instead of adding to it (see applyTempoEcho in stem_mix.dart). It's
/// the rule that removed the "earrape" at the entrance of the second track:
/// in a mix nothing ever goes up.
///
/// It used to be a record of four numbers; with filters and echo it's a class
/// with the neutral values already written, so each style says only what it
/// moves.
class MixStage {
  final double volume;
  final double low;
  final double mid;
  final double high;

  /// The highpass frequency, in Hz: up to [highpassOff] it's off.
  final double highpass;

  /// The lowpass frequency, in Hz: from [lowpassOpen] up it's off.
  final double lowpass;

  /// How much tempo echo on the outgoing track, 0-1: at 1 the dry sound is
  /// gone and only the tail of the repeats remains. It lives in the outgoing
  /// track's separated stem, computed before the mix: libmpv has no echo
  /// filters.
  final double echo;

  const MixStage({
    required this.volume,
    this.low = 0,
    this.mid = 0,
    this.high = 0,
    this.highpass = 0,
    this.lowpass = lowpassOpen,
    this.echo = 0,
  });

  /// A track that sounds as it is, outside a mix.
  static const flat = MixStage(volume: 1);

  @override
  bool operator ==(Object other) =>
      other is MixStage &&
      other.volume == volume &&
      other.low == low &&
      other.mid == mid &&
      other.high == high &&
      other.highpass == highpass &&
      other.lowpass == lowpass &&
      other.echo == echo;

  @override
  int get hashCode =>
      Object.hash(volume, low, mid, high, highpass, lowpass, echo);

  @override
  String toString() =>
      'MixStage(vol ${volume.toStringAsFixed(2)}, '
      '${low.toStringAsFixed(1)}/${mid.toStringAsFixed(1)}/'
      '${high.toStringAsFixed(1)} dB, hp ${highpass.round()}, '
      'lp ${lowpass.round()}, echo ${echo.toStringAsFixed(2)})';
}

/// How much bass, mids and highs are cut when a band "leaves".
const double lowCutDb = -26;
const double midCutDb = -12;
const double highCutDb = -12;

/// Below this frequency the highpass is off: at 20 Hz it removes nothing
/// audible.
const double highpassOff = 20;

/// From this frequency up the lowpass is off: the track is open.
const double lowpassOpen = 16000;

double _smooth(double t, double from, double to) {
  final x = ((t - from) / (to - from)).clamp(0.0, 1.0);
  return x * x * (3 - 2 * x);
}

/// A frequency that goes from [from] to [to] exponentially, the way a sweep
/// is heard: each octave takes the same time.
double _sweep(double x, double from, double to) =>
    from * math.pow(to / from, x.clamp(0.0, 1.0)).toDouble();

/// The handover from one track to the other, in stages, the way a DJ does it
/// with the three EQ knobs.
///
/// The incoming track arrives quickly but without bass and with low mids: you
/// hear its highs, the hi-hat, over the full outgoing track. Then the mids
/// swap (35-55%), then the bass (55-70%), over a bar or two and not in one
/// beat: only one kick at a time, always, but without the sharp hit you'd
/// notice. Only then does the outgoing track go down, already without bass or
/// mids, and its highs fade last.
///
/// It used to be a sharp bass swap in one beat, and then the outgoing track
/// thinning out down to 800 Hz: a DJ move, which is exactly why you could
/// hear it. Apple makes the transition disappear, and so does this.
MixStage blendStage(double t, {required bool incoming}) {
  final mids = _smooth(t, 0.35, 0.55);
  final lows = _smooth(t, 0.55, 0.70);
  if (incoming) {
    return MixStage(
      volume: math.sin(_smooth(t, 0, 0.3) * math.pi / 2),
      low: lowCutDb * (1 - lows),
      mid: midCutDb * (1 - mids),
    );
  }
  return MixStage(
    volume: math.cos(_smooth(t, 0.65, 1) * math.pi / 2),
    low: lowCutDb * lows,
    mid: midCutDb * mids,
    high: highCutDb * _smooth(t, 0.5, 0.9),
  );
}

/// The long blend, from 16 to 32 bars: for two tracks that sit well
/// together — nearly equal tempos, close keys — and an outgoing track leaving
/// a calm outro. It's the DJs' "rolling": for half a minute or more the two
/// tracks really play together, the incoming one slowly growing under the
/// outro.
///
/// Compared to [blendStage] everything is more relaxed: the incoming track
/// takes 40% of the mix to rise, with its highs barely damped at the start;
/// the mids swap between 25 and 50%, the bass between 45 and 60% — over 32
/// bars that's five bars, a swap you don't hear coming — and the outgoing
/// track fades only in the last 40%.
///
/// It was the rolling curve before [learnedStage]: it stays here so we can go
/// back to it with one line in [BeatMixPlan.stage], if the DJ curves don't
/// convince on listening.
MixStage rollingStage(double t, {required bool incoming}) {
  final lows = _smooth(t, 0.45, 0.6);
  if (incoming) {
    return MixStage(
      volume: math.sin(_smooth(t, 0, 0.4) * math.pi / 2),
      low: lowCutDb * (1 - lows),
      mid: midCutDb * (1 - _smooth(t, 0.25, 0.5)),
      high: highCutDb * 0.5 * (1 - _smooth(t, 0, 0.3)),
    );
  }
  return MixStage(
    volume: math.cos(_smooth(t, 0.6, 1) * math.pi / 2),
    low: lowCutDb * lows,
    mid: midCutDb * _smooth(t, 0.4, 0.7),
    high: highCutDb * _smooth(t, 0.55, 0.95),
  );
}

/// The rolling with DJ curves: the median timings that DJtransGAN generates
/// over 516 transitions (Chen et al., "Automatic DJ Transitions with
/// Differentiable Audio Effects and Generative Adversarial Networks",
/// ICASSP 2022), without the network. The model's fades, linear in
/// amplitude, here are the usual [_smooth] ramps, with the same start and
/// end.
///
/// The model has no separate volume: the bands are the volume. Here the
/// player's volume follows the highest band, and the others sit below it in
/// dB, down to the usual cuts ([lowCutDb], [midCutDb], [highCutDb]): never
/// above zero.
///
/// - The outgoing track loses its bass early and slowly (-6 dB at 0.41),
///   keeps the mids full until 0.73 and drops them by 0.93; its highs go
///   down from 0.42 to 0.98, and are the last thing you hear.
/// - The incoming track arrives with only highs (0.15-0.60, -6 dB at 0.38),
///   then mids (0.61-0.76) and bass (0.62-0.90, -6 dB at 0.76) together.
///
/// Two differences from the model. The outgoing bass: in the model it falls
/// linearly until 0.79 and at 0.62, when the incoming bass starts, a fifth
/// of it is left, the bass sum at -13 dB (-18 with our ramps): a hole you
/// hear as a dip. Here they do the first half of the descent like the model,
/// up to 0.50 (-6 dB at 0.41), stop at -7 dB and leave in step with the
/// incoming bass (0.63-0.76): the two kicks cross at -14 dB each, only one
/// at a time, and the sum doesn't drop below -8 dB. And the air above 12
/// kHz, which the model handles separately, here goes with the highs: our
/// shelf starts at 5 kHz and doesn't separate them. The incoming bands
/// before their entrance, then, aren't zero but the usual cuts: a -12 dB on
/// the mids is what the knobs remove.
MixStage learnedStage(double t, {required bool incoming}) {
  // The amplitudes of each band, 0-1, as the model generates them.
  final double low, mid, high;
  if (incoming) {
    low = _smooth(t, 0.62, 0.90);
    mid = _smooth(t, 0.61, 0.76);
    high = _smooth(t, 0.15, 0.60);
  } else {
    low = 1 - 0.55 * _smooth(t, 0.02, 0.50) - 0.45 * _smooth(t, 0.63, 0.76);
    mid = 1 - _smooth(t, 0.73, 0.93);
    high = 1 - _smooth(t, 0.42, 0.98);
  }
  final volume = math.max(low, math.max(mid, high));
  // A band in dB below the volume, between the cut and zero. A band that's
  // off, or everything at zero volume, sits at the cut. Also an amplitude just
  // below zero, which is only the rounding of 1 - 0.55 - 0.45: the logarithm
  // would give NaN.
  double below(double a, double cut) => a <= 0 || volume <= 0
      ? cut
      : (20 * math.log(a / volume) / math.ln10).clamp(cut, 0.0).toDouble();
  return MixStage(
    volume: volume,
    low: below(low, lowCutDb),
    mid: below(mid, midCutDb),
    high: below(high, highCutDb),
  );
}

/// The drop swap: the incoming track lets you hear the end of its intro over
/// the full outgoing track — without bass, with low mids — and on the "1" of
/// its drop, which falls on the "1" of a phrase of the outgoing track, the
/// bass swaps in one beat. From there the outgoing track, already without
/// bass, loses mids and highs and disappears in a couple of bars.
///
/// [swapAt] is where the drop falls, as a fraction of the mix; [swapWidth] is
/// half the duration of the swap, half a beat: it's the DJ's sharp gesture,
/// but not a cut, which clicks on the kick.
MixStage dropSwapStage(
  double t, {
  required bool incoming,
  double swapAt = 0.8,
  double swapWidth = 0.02,
}) {
  final swap = _smooth(t, swapAt - swapWidth, swapAt + swapWidth);
  if (incoming) {
    return MixStage(
      volume: math.sin(_smooth(t, 0, 0.5 * swapAt) * math.pi / 2),
      low: lowCutDb * (1 - swap),
      mid: -6 * (1 - _smooth(t, 0.3 * swapAt, swapAt)),
    );
  }
  final tail = (1 - swapAt).clamp(0.01, 1.0);
  return MixStage(
    volume: math.cos(_smooth(t, swapAt, 1) * math.pi / 2),
    low: lowCutDb * swap,
    mid: midCutDb * _smooth(t, swapAt, swapAt + 0.5 * tail),
    high: highCutDb * _smooth(t, swapAt, 1),
  );
}

/// The frequency the outgoing highpass reaches in the filter build: at 2.5
/// kHz the hiss of the cymbals remains, which then goes into echo.
const double buildHighpassTop = 2500;

/// The frequency the incoming lowpass starts from: at 300 Hz you hear its
/// thump and its shadow, "underwater".
const double buildLowpassFrom = 300;

/// The filter build: the outgoing track thins out with a highpass that
/// rises from 20 Hz to [buildHighpassTop] — the tension of a build — and at
/// the end throws itself into echo, while the incoming track grows under a
/// lowpass that opens from [buildLowpassFrom] up to the full track.
///
/// For two tracks that don't agree in a clean blend: an outgoing track that
/// arrives at the end still full and an incoming one that starts full, or two
/// clashing keys. The filters keep the two tracks in different bands for the
/// whole mix: they're heard together, but don't clash. The bass is handed
/// over halfway (50-62%), when the outgoing highpass is already above 150 Hz:
/// only one kick at a time here too.
MixStage filterBuildStage(double t, {required bool incoming}) {
  final lows = _smooth(t, 0.5, 0.62);
  if (incoming) {
    return MixStage(
      volume: math.sin(_smooth(t, 0, 0.35) * math.pi / 2),
      low: lowCutDb * (1 - lows),
      lowpass: _sweep(_smooth(t, 0.05, 0.9), buildLowpassFrom, lowpassOpen),
    );
  }
  return MixStage(
    volume: math.cos(_smooth(t, 0.65, 1) * math.pi / 2),
    low: lowCutDb * lows,
    highpass: _sweep(_smooth(t, 0.05, 0.85), highpassOff, buildHighpassTop),
    echo: _smooth(t, 0.55, 0.8),
  );
}

/// The simple, short fade: for two tracks that can't be beat-matched and
/// don't need it, because the outgoing track already ends fading out or the
/// incoming one starts softly, without drums. It isn't a fallback: it's the
/// right style when a built transition would be noticed more than the fade —
/// Apple sometimes does exactly this. Constant power: at halfway the two
/// tracks are at -3 dB each.
MixStage fadeStage(double t, {required bool incoming}) => MixStage(
  volume: incoming ? math.sin(t * math.pi / 2) : math.cos(t * math.pi / 2),
);

/// How long the simple fade lasts, in seconds.
const double fadeLength = 4;

/// The echo exit: when the incoming vocals arrive right away and there's no
/// room for a real transition. The outgoing track repeats its last beat
/// quieter and thinner each time — like a DJ's "loop roll", a tempo echo —
/// while the incoming track starts clean on the downbeat. Over the loop, an
/// echo of three quarters of a beat takes the place of the dry sound: the
/// tail keeps repeating while the volume goes down.
MixStage echoStage(double t, {required bool incoming}) {
  if (incoming) {
    return MixStage(
      volume: math.sin(_smooth(t, 0, 0.15) * math.pi / 2),
      low: lowCutDb * (1 - _smooth(t, 0.1, 0.35)),
    );
  }
  return MixStage(
    volume: math.pow(1 - t, 2).toDouble(),
    low: lowCutDb * _smooth(t, 0, 0.25),
    mid: midCutDb * _smooth(t, 0.2, 0.7),
    high: highCutDb * _smooth(t, 0.3, 1),
    echo: _smooth(t, 0.05, 0.45),
  );
}

/// The filtered transition, for two tracks whose beats can't be made to
/// coincide: tempos too far apart, or a grid that can't be trusted.
///
/// Like Spotify Mix presets and like Apple does when it can't beat-match: the
/// two tracks play together for about ten seconds, but only one of them ever
/// has the drums. The incoming track rises "underwater" — without bass,
/// closed highs — while the outgoing one plays full; at [cutDrop] the bass
/// swaps on the incoming downbeat, the outgoing track closes in echo (see
/// renderEchoOut) and the incoming one opens up. It used to be a four-second
/// change: correct, but it didn't feel like a transition.
MixStage cutStage(double t, {required bool incoming}) {
  final swap = _smooth(t, cutDrop - 0.03, cutDrop + 0.03);
  if (incoming) {
    return MixStage(
      volume: math.sin(_smooth(t, 0, 0.35) * math.pi / 2),
      low: lowCutDb * (1 - swap),
      mid: -8 * (1 - _smooth(t, 0.1, cutDrop)),
      high: highCutDb * (1 - _smooth(t, cutDrop, 0.85)),
    );
  }
  return MixStage(
    volume: math.cos(_smooth(t, cutDrop, 1) * math.pi / 2),
    low: lowCutDb * swap,
    mid: midCutDb * _smooth(t, cutDrop - 0.1, cutDrop + 0.1),
    high: highCutDb * 0.5 * _smooth(t, cutDrop, 1),
  );
}

/// How to set a highpass at [cutoff] Hz in libmpv: the frequency, and how
/// much of the filtered sound is heard (the `mix` of the ffmpeg filters).
///
/// Off means mix at zero: the filter is always in the chain, but the sound
/// comes out identical to how it comes in, so outside a mix the chain changes
/// nothing and during the mix one command is enough to move it. Between 20
/// and 40 Hz the mix rises from 0 to 1: at those frequencies the filter isn't
/// audible, and turning it on suddenly makes no steps.
({double f, double mix}) highpassSetting(double cutoff) {
  if (cutoff <= highpassOff) return (f: highpassOff, mix: 0);
  final mix = (math.log(cutoff / highpassOff) / math.ln2).clamp(0.0, 1.0);
  return (f: cutoff, mix: mix);
}

/// The highest lowpass requested from libmpv: above it, with a 32 kHz
/// track, we'd go past half the sampling rate.
const double _lowpassTop = 12000;

/// How to set a lowpass at [cutoff] Hz: up to 8 kHz full filter, then, as it
/// opens toward [lowpassOpen], the mix goes down to zero and the dry sound
/// takes the place of the filtered one. A lowpass at 16 kHz still removes a
/// bit of air: turning it off suddenly there would be audible.
({double f, double mix}) lowpassSetting(double cutoff) {
  if (cutoff >= lowpassOpen) return (f: _lowpassTop, mix: 0);
  final f = math.min(cutoff, _lowpassTop);
  if (cutoff <= 8000) return (f: f, mix: 1);
  final mix = 1 - math.log(cutoff / 8000) / math.log(lowpassOpen / 8000);
  return (f: f, mix: mix.clamp(0.0, 1.0));
}

String _hz(double f) => f.round().toString();
String _mix(double m) => m.toStringAsFixed(3);

/// AutoMix's filters in a player's chain, set to [s].
///
/// Always present when AutoMix is on, and with [MixStage.flat] all neutral —
/// bands at zero, filters with mix at zero — so the mix moves them with
/// `af-command` without rebuilding the chain, which makes a glitch when
/// rebuilt. The labels `@lo` `@mid` `@hi` `@hp` `@lp` are the ones the
/// commands address. Only filters the recompiled libmpv really has (see
/// tool/libmpv/crocuta-filters.patch): with one missing the chain is
/// rejected and the track doesn't play.
List<String> mixFilterChain(MixStage s) {
  final hp = highpassSetting(s.highpass);
  final lp = lowpassSetting(s.lowpass);
  return [
    '@lo:lavfi=[bass=f=120:g=${s.low.toStringAsFixed(1)}]',
    '@mid:lavfi=[equalizer=f=1000:t=o:w=2:g=${s.mid.toStringAsFixed(1)}]',
    '@hi:lavfi=[treble=f=5000:g=${s.high.toStringAsFixed(1)}]',
    '@hp:lavfi=[highpass=f=${_hz(hp.f)}:mix=${_mix(hp.mix)}]',
    '@lp:lavfi=[lowpass=f=${_hz(lp.f)}:mix=${_mix(lp.mix)}]',
  ];
}

/// How AutoMix's filters are really set in a player: what the chain or the
/// last command told them. It can lag a little behind the mix curve, because
/// steps that are too small aren't sent.
class MixFilterState {
  final double low, mid, high;
  final double hpF, hpMix, lpF, lpMix;

  const MixFilterState({
    required this.low,
    required this.mid,
    required this.high,
    required this.hpF,
    required this.hpMix,
    required this.lpF,
    required this.lpMix,
  });

  factory MixFilterState.of(MixStage s) {
    final hp = highpassSetting(s.highpass);
    final lp = lowpassSetting(s.lowpass);
    return MixFilterState(
      low: s.low,
      mid: s.mid,
      high: s.high,
      hpF: hp.f,
      hpMix: hp.mix,
      lpF: lp.f,
      lpMix: lp.mix,
    );
  }
}

/// The `af-command` commands to bring a player's filters from [applied] to
/// [now], and how they'll be afterwards.
///
/// Only what moved enough to be heard — a quarter of a decibel, 2% of
/// frequency, two hundredths of mix — or that reaches the neutral value,
/// which must be reached exactly. Each command less is less work for libmpv,
/// which receives them twenty-five times a second.
///
/// The comparison is with the last value *sent*, not with the last step of
/// the curve: before it was with the step, and in a long blend the bands move
/// by a tenth of a decibel every 40 ms — always under the threshold, never
/// sent, and the outgoing bass stayed full until the end.
///
/// The frequency before the mix: a filter that turns on already starts from
/// the right frequency.
({List<List<String>> commands, MixFilterState applied}) mixFilterCommands(
  MixFilterState applied,
  MixStage now,
) {
  final want = MixFilterState.of(now);
  final out = <List<String>>[];
  double band(String label, double a, double b) {
    if (a == b) return a;
    if ((a - b).abs() < 0.25 && b != 0) return a;
    out.add(['af-command', label, 'g', b.toStringAsFixed(1)]);
    return b;
  }

  double freq(String label, double a, double b, {required bool atRest}) {
    if (a == b) return a;
    if ((a - b).abs() / a < 0.02 && !atRest) return a;
    out.add(['af-command', label, 'f', _hz(b)]);
    return b;
  }

  double mix(String label, double a, double b) {
    if (a == b) return a;
    if ((a - b).abs() < 0.02 && b != 0 && b != 1) return a;
    out.add(['af-command', label, 'mix', _mix(b)]);
    return b;
  }

  final low = band('lo', applied.low, want.low);
  final mid = band('mid', applied.mid, want.mid);
  final high = band('hi', applied.high, want.high);
  final hpF = freq('hp', applied.hpF, want.hpF, atRest: want.hpMix == 0);
  final hpMix = mix('hp', applied.hpMix, want.hpMix);
  final lpF = freq('lp', applied.lpF, want.lpF, atRest: want.lpMix == 0);
  final lpMix = mix('lp', applied.lpMix, want.lpMix);
  return (
    commands: out,
    applied: MixFilterState(
      low: low,
      mid: mid,
      high: high,
      hpF: hpF,
      hpMix: hpMix,
      lpF: lpF,
      lpMix: lpMix,
    ),
  );
}

/// How long the filtered transition usually lasts, in seconds: the real
/// duration is adjusted so the swap falls on an incoming downbeat.
const double cutLength = 8;

/// At what point of the filtered transition the bass swaps.
const double cutDrop = 0.55;

/// The type of transition, chosen for each pair of tracks: see
/// [chooseMixStyle].
enum MixKind {
  /// Sixteen bars in stages: tracks with nearly equal tempos and sure beats.
  blend,

  /// Eight bars (or four): they agree, but with less margin.
  quick,

  /// The long blend, 16-32 bars, on a calm outro, with the DJ curves:
  /// see [learnedStage].
  rolling,

  /// The swap on the incoming track's drop: see [dropSwapStage].
  dropSwap,

  /// The filter build and the echo: see [filterBuildStage].
  filterBuild,

  /// Two bars in echo: the incoming vocals arrive right away.
  echo,

  /// No shared beats, filtered and with the exit echo: [cutStage].
  cut,

  /// No shared beats, a short fade: [fadeStage].
  fade,
}

/// What to do with the outgoing track's vocals and backing, when they're
/// separated.
///
/// Times are in seconds from the start of the mix. It's the part the whole
/// mix couldn't do: touching the vocals without touching the music.
class StemPlan {
  /// From here the outgoing vocals are already off: a beat before the
  /// incoming track sings. Infinite if the vocals don't meet.
  final double duckAt;

  /// The start of the bar where the outgoing track sings for the last time:
  /// that vocals-only bar repeats in echo over the music.
  final double? echoFrom;

  /// How long the echo bar lasts.
  final double echoLength;

  /// How many times it repeats, quieter each time.
  final int echoRepeats;

  /// The vocal handover: at this instant the outgoing track has finished its
  /// line and the vocals pass to the incoming track, which until now has
  /// come in with the backing alone. Null if the vocals don't meet or if
  /// there's no line that ends in time.
  final double? exchangeAt;

  /// How far the outgoing vocals can stay on, at most: the latest [duckAt]
  /// the plan accepts when waiting for the pause (see vocal_pause.dart) moves
  /// it. Null means [duckAt] itself: when the vocals go off because the
  /// incoming track is about to sing, turning them off later would mean two
  /// voices together, and it can only be moved earlier. In the handover
  /// instead the incoming track stays silent until it's its turn, and the
  /// handover can slide as far as the plan accepts: two bars after the
  /// incoming track would have started, and one bar before the end.
  final double? latestDuck;

  const StemPlan({
    this.duckAt = double.infinity,
    this.echoFrom,
    this.echoLength = 0,
    this.echoRepeats = 0,
    this.exchangeAt,
    this.latestDuck,
  });

  /// Where the outgoing vocals start to go off: [duckFade] before
  /// [duckAt], and in the vocal handover half a crossfade before the handover.
  /// Null if the vocals never go off.
  double? get handoverStart => duckAt.isFinite ? duckAt - duckFade : null;

  /// The latest point where the fade-out can start.
  double get latestHandoverStart => (latestDuck ?? duckAt) - duckFade;

  /// The same plan with the vocals starting to go off at [start]: the
  /// fade-out, and the handover to the incoming track if there is one, moved
  /// together. Echo and limit stay as they are.
  StemPlan handoverAt(double start) => StemPlan(
    // In the handover the outgoing vocals go off over the whole crossfade,
    // centered on the handover; otherwise over [duckFade].
    duckAt: start + (exchangeAt == null ? duckFade : exchangeFade),
    echoFrom: echoFrom,
    echoLength: echoLength,
    echoRepeats: echoRepeats,
    exchangeAt: exchangeAt == null ? null : start + exchangeFade / 2,
    latestDuck: latestDuck,
  );

  /// How long the vocal handover lasts: the two voices cross over for half a
  /// second, centered on the end of the line.
  static const exchangeFade = 0.5;

  /// The incoming vocals' volume at instant [t] of the mix: zero until the
  /// handover, then full. Without a handover, always full.
  double incomingVoice(double t) {
    final at = exchangeAt;
    if (at == null) return 1;
    return ((t - (at - exchangeFade / 2)) / exchangeFade).clamp(0.0, 1.0);
  }

  /// The volume of repeat [k] (from 1): each time a bit further away.
  static double echoGain(int k) => math.pow(0.55, k).toDouble();

  /// How long the vocals fade-out lasts: a beat, enough not to hear a cut
  /// and short enough not to overlap with the incoming track.
  static const duckFade = 0.5;
}

/// A beat-matched mix: where the playing track leaves, where the next one
/// enters, how many bars it lasts, at what speed the incoming track goes and
/// whether the outgoing one has to repeat a stretch to get there.
class BeatMixPlan {
  final MixKind kind;

  /// From where, in the outgoing track, the mix starts: a bar downbeat.
  final double outStart;

  /// Where the incoming track starts from: its first downbeat after the
  /// initial silence.
  final double inStart;

  /// How many bars of the outgoing track the mix lasts.
  final int bars;

  /// The duration of the mix, in seconds of the outgoing track.
  final double length;

  /// At what speed the incoming track plays during the mix, so the beats
  /// coincide.
  final double speed;

  /// At what speed the outgoing track plays during the mix: 1, except when
  /// the tempos are too far apart for the incoming track alone to move. Then
  /// they meet halfway, and the outgoing track gets there slowly in the bars
  /// before the mix.
  final double outSpeed;

  /// The stretch of the outgoing track to repeat in time, if needed: the
  /// last bar when the mix goes past the music, the last beat in the echo.
  final double? loopStart;
  final double? loopEnd;

  /// The volume of the two tracks in the overlapping stretches, in dB. The
  /// player compares them and corrects the incoming track by the difference.
  final double? outLevel;
  final double? inLevel;

  /// What to do with separated vocals and backing. Null without separation:
  /// then the mix is the usual one, on whole tracks.
  final StemPlan? stems;

  /// In the hard cut, how long a beat of the outgoing track lasts: the step
  /// of its exit echo. Null in the other mixes.
  final double? echoBeat;

  /// Whether the beats of the two tracks coincide. False when the tempos
  /// don't agree: the mix is short and the incoming track stays at its own
  /// speed.
  final bool matched;

  /// In the drop swap, where the incoming track's drop falls, as a fraction
  /// of the mix, and half the duration of the bass swap.
  final double swapAt;
  final double swapWidth;

  /// The step of the tempo echo on the outgoing track, in seconds of the
  /// outgoing track: three quarters of a beat in the echo exit, half in the
  /// filter build. Null in the styles without echo.
  final double? echoDelay;

  /// By how many semitones the incoming track is shifted, -1, 0 or +1 (see
  /// [keyShiftFor]): the label is applied at load time and stays until the
  /// end of the track. [speed] stays the tempo you hear; the speed to give
  /// mpv is [mpvSpeed].
  final int keyShift;

  /// The keys and the shift on one line, for the log.
  final String keyNote;

  /// Why this style, in words: it goes into the log.
  final String reason;

  /// Phrases and sections of the two tracks and where the mix falls, for the log.
  final String notes;

  /// How long a beat lasts in the two tracks' grids, in seconds of each
  /// track: the one at the end of the outgoing track, the one at the start
  /// of the incoming track. They serve the tempo control during the mix (see
  /// mix_sync.dart), which measures each one's phase on its own beat. Null
  /// in mixes without shared beats: there's no phase to keep there.
  final double? outBeat;
  final double? inBeat;

  const BeatMixPlan({
    required this.kind,
    required this.outStart,
    required this.inStart,
    required this.bars,
    required this.length,
    required this.speed,
    this.outSpeed = 1,
    this.loopStart,
    this.loopEnd,
    this.outLevel,
    this.inLevel,
    this.stems,
    this.matched = true,
    this.echoBeat,
    this.swapAt = 0.8,
    this.swapWidth = 0.02,
    this.echoDelay,
    this.keyShift = 0,
    this.keyNote = '',
    this.reason = '',
    this.notes = '',
    this.outBeat,
    this.inBeat,
  });

  /// The same plan with another [StemPlan]: when the separation, once
  /// finished, moves the vocal handover to a pause in the singing.
  BeatMixPlan withStems(StemPlan stems) => BeatMixPlan(
    kind: kind,
    outStart: outStart,
    inStart: inStart,
    bars: bars,
    length: length,
    speed: speed,
    outSpeed: outSpeed,
    loopStart: loopStart,
    loopEnd: loopEnd,
    outLevel: outLevel,
    inLevel: inLevel,
    stems: stems,
    matched: matched,
    echoBeat: echoBeat,
    swapAt: swapAt,
    swapWidth: swapWidth,
    echoDelay: echoDelay,
    keyShift: keyShift,
    keyNote: keyNote,
    reason: reason,
    notes: notes,
    outBeat: outBeat,
    inBeat: inBeat,
  );

  bool get loops => loopStart != null;

  /// The mpv speed for the incoming track in the mix: [speed] divided by the
  /// shift ratio, which the label adds by itself.
  double get mpvSpeed => mpvSpeedFor(speed, keyShift);

  /// How long the mix lasts in real seconds: [length] is measured in the
  /// outgoing track, which may play at [outSpeed].
  double get wallLength => length / outSpeed;

  /// How many seconds of the incoming track play in [wall] seconds of mix.
  double incomingSeconds(double wall) => wall * speed;

  MixStage stage(double t, {required bool incoming}) => switch (kind) {
    MixKind.blend || MixKind.quick => blendStage(t, incoming: incoming),
    // The rolling with DJ curves, to compare by ear with the blend: to go
    // back to the previous curves, [rollingStage] is enough.
    MixKind.rolling => learnedStage(t, incoming: incoming),
    MixKind.dropSwap => dropSwapStage(
      t,
      incoming: incoming,
      swapAt: swapAt,
      swapWidth: swapWidth,
    ),
    MixKind.filterBuild => filterBuildStage(t, incoming: incoming),
    MixKind.echo => echoStage(t, incoming: incoming),
    MixKind.cut => cutStage(t, incoming: incoming),
    MixKind.fade => fadeStage(t, incoming: incoming),
  };
}

/// The log line for a plan: `mix: plan <outgoing> > <incoming>:` style, bars,
/// speed (and mpv's, if the incoming track is shifted), tempos, keys and
/// shift, vocals, echo, the reason and the phrases. It's the one to look at
/// in crocuta.log when a mix sounds odd.
String describeBeatMix(
  BeatMixPlan plan, {
  required String from,
  required String to,
  required BeatGrid out,
  required BeatGrid incoming,
}) {
  final mpv = plan.keyShift == 0
      ? ''
      : ' (mpv ${plan.mpvSpeed.toStringAsFixed(3)})';
  return 'mix: plan $from > $to: ${plan.kind.name} '
      '${plan.bars} bars from ${plan.outStart.toStringAsFixed(1)} s '
      '(${plan.length.toStringAsFixed(1)} s, speed '
      '${plan.speed.toStringAsFixed(3)}$mpv, outgoing '
      '${plan.outSpeed.toStringAsFixed(3)}, beat-matched ${plan.matched}, '
      'BPM ${out.bpm.toStringAsFixed(1)} > ${incoming.bpm.toStringAsFixed(1)} '
      'confidence ${out.confidence.toStringAsFixed(2)}/'
      '${incoming.confidence.toStringAsFixed(2)}, '
      'shift ${plan.keyShift > 0 ? '+' : ''}${plan.keyShift} '
      'semitones, ${plan.keyNote}, '
      'vocals off at ${plan.stems?.duckAt.toStringAsFixed(1)}, '
      'echo ${plan.stems?.echoFrom?.toStringAsFixed(1)}, '
      'handover ${plan.stems?.exchangeAt?.toStringAsFixed(1)}, '
      'tempo echo ${plan.echoDelay?.toStringAsFixed(3)} s) '
      'because ${plan.reason}; ${plan.notes}';
}

/// The incoming track's level correction during the mix, in dB: the
/// difference between the two overlapping stretches, measured on the audio.
///
/// Only downward. It used to reach +4 dB when the incoming track was
/// quieter, but a modern master is already at 0 dBFS: any positive gain
/// saturates it, and the saturation lasted until the correction went back to
/// zero, half a decibel per second — the full-volume entrance that then
/// "normalizes". When the incoming track is quieter the outgoing one goes
/// down instead: see [mixGains].
///
/// At most 3 dB: with 6, added to the rest, the whole mix sounded like a
/// volume dip.
double levelTrimDb({required double outLevel, required double inLevel}) =>
    (outLevel - inLevel).clamp(-3.0, 0.0);

/// By how much the outgoing track is lowered when the incoming one is
/// quieter, in positive dB: the other half of [levelTrimDb].
double outgoingCutDb({required double outLevel, required double inLevel}) =>
    (outLevel - inLevel).clamp(0.0, 3.0);

/// How much of a track's energy remains with the bands and filters of [s],
/// 0-1, in amplitude. The weights are those of a typical master, in power:
/// half in the bass, a third in the mids, the rest in the highs. Filters are
/// counted by their effect at the center of each band — 80 Hz, 1 kHz, 6 kHz
/// — like a two-pole Butterworth highpass and lowpass, the ones in ffmpeg.
/// Echo isn't: it takes the place of the dry sound without adding power, and
/// counting it in full is the conservative estimate.
double bandEnergy(MixStage s) {
  double g(double db) => math.pow(10, db / 20).toDouble();
  double hp(double f) {
    final m = highpassSetting(s.highpass);
    if (m.mix == 0) return 1;
    final r = math.pow(f / m.f, 2).toDouble();
    return (1 - m.mix) + m.mix * r / math.sqrt(1 + r * r);
  }

  double lp(double f) {
    final m = lowpassSetting(s.lowpass);
    if (m.mix == 0) return 1;
    final r = math.pow(f / m.f, 2).toDouble();
    return (1 - m.mix) + m.mix / math.sqrt(1 + r * r);
  }

  final low = g(s.low) * hp(80) * lp(80);
  final mid = g(s.mid) * hp(1000) * lp(1000);
  final high = g(s.high) * hp(6000) * lp(6000);
  return math.sqrt(0.5 * low * low + 0.35 * mid * mid + 0.15 * high * high);
}

/// The volumes of the two tracks at an instant of the mix, from 0 to 1.
///
/// They start from the [MixStage] curves, with two corrections:
///
/// - the outgoing track goes down by [outCutDb] as the incoming one rises, so
///   the two levels meet without ever raising anything;
/// - together they don't exceed the power of a single track. The curves keep
///   both tracks full for a stretch (the incoming one with the bass cut, the
///   outgoing one whole): summed they were 3 dB louder and up to 6 dB on the
///   peaks, and two masters at 0 dBFS summed saturate. Brought back to
///   constant power they keep the same balance.
///
/// The power is counted with the bands of [outShape] and [inShape], when
/// present: an incoming track without bass and with low mids has a sixth of
/// the energy of a full track. Counted as full, the outgoing track went down
/// by 3 dB to make room for a track that was barely there, and the whole mix
/// sounded like a volume dip.
({double out, double inc}) mixGains(
  double outVolume,
  double inVolume, {
  double outCutDb = 0,
  MixStage? outShape,
  MixStage? inShape,
}) {
  var out = outVolume * math.pow(10, -outCutDb * inVolume / 20).toDouble();
  var inc = inVolume;
  final eo = outShape == null ? 1.0 : bandEnergy(outShape);
  final ei = inShape == null ? 1.0 : bandEnergy(inShape);
  final power = math.sqrt(out * out * eo * eo + inc * inc * ei * ei);
  if (power > 1) {
    out /= power;
    inc /= power;
  }
  return (out: out, inc: inc);
}

/// The speed at which to play a track at [inBpm] so it beats at [outBpm],
/// counting that double and half tempo are the same beat. Null if the
/// difference is too big: beyond 8% a sped-up track sounds distorted, so
/// it's better not to force it.
double? beatMatchSpeed(double outBpm, double inBpm) {
  double? best;
  for (final m in [0.5, 1.0, 2.0]) {
    final r = outBpm / (inBpm * m);
    if ((r - 1).abs() > 0.08) continue;
    if (best == null || (r - 1).abs() < (best - 1).abs()) best = r;
  }
  return best;
}

/// The speeds of outgoing and incoming tracks to beat together.
///
/// Up to 8% only the incoming track moves, as before. Beyond that, up to
/// 25%, they meet halfway — the geometric mean of the two tempos — and each
/// shifts by 12% at most: two tracks at 85 and 98 BPM meet at 91, 140 and 120
/// at 130. It's the DJs' "tempo blend", pushed as far as Apple pushes it: a
/// touch of artifact in exchange for the beat-matched mix.
({double out, double inc})? tempoBlend(double outBpm, double inBpm) {
  double? best;
  for (final m in [0.5, 1.0, 2.0]) {
    final r = outBpm / (inBpm * m);
    if (best == null || (r - 1).abs() < (best - 1).abs()) best = r;
  }
  final r = best!;
  if ((r - 1).abs() <= 0.08) return (out: 1, inc: r);
  if ((r - 1).abs() <= 0.25) {
    final half = math.sqrt(r);
    return (out: 1 / half, inc: half);
  }
  return null;
}

// --- The one-semitone key correction ---
//
// When the keys of the two tracks clash, the incoming track is shifted by a
// semitone, up or down, toward a key that agrees with the outgoing one: the
// same, the relative, or an adjacent slot on the Camelot wheel. Never more
// than a semitone: beyond that, a voice sounds like someone else singing.
//
// How, in our libmpv. mpv's speed change already goes through
// `scaletempo2` (stretches or shortens without touching the pitch) as long
// as `audio-pitch-correction` stays on, as it is by default: it's the
// key-lock of the beat-matched mix, and it's already there. For the pitch
// instead we need a "tape" resampling, which shifts pitch and tempo
// together:
// - `rubberband` is GPL, and anyway it isn't there;
// - ffmpeg's `asetrate` (the usual way) isn't among the compiled filters
//   (see tool/libmpv/crocuta-filters.patch: there are `aresample` and
//   `atempo`);
// - `atempo` after a resampling would give the right tempo, but its
//   timestamps count output seconds and not the track's: the position mpv
//   reports would drift by a second a minute, and the beat-matched mix
//   relies exactly on the position;
// - media_kit's `pitch` rewrites the whole `af` at every speed change and
//   turns the correction off: it would take away the mix's chain.
// What's left is mpv's own `format`, which is in every libmpv: with
// `out-srate` it only changes the sample rate label, without converting —
// 48000 samples declared as 50854 sound a semitone higher and 5.9% faster.
// It's mpv's `asetrate`, and it leaves the track's timestamps where they
// were. mpv's speed is then divided by the same ratio, and scaletempo2 brings
// the tempo back exactly to the mix's: pitch shifted, beats where they must
// be.
//
// The label is applied when the track loads, before it's heard: `format`
// doesn't accept `af-command`, and changing it means rebuilding the chain,
// with the glitch that follows. That's why the shift stays until the end of
// the track instead of going back after the mix: going back in a few bars
// would mean a dozen rebuilt chains, one glitch each; and even if it could
// slide, a semitone slipping away sounds like a tape slowing down on held
// notes, while a track a semitone higher, once the outgoing one that served
// as reference is over, almost nobody notices. DJs with key-lock do the
// same: the track stays where they brought it. The next mix starts from the
// shifted key.

/// The frequency the shift rests on: the track is first brought to 48 kHz,
/// so the label doesn't depend on the file's (44.1 kHz or 48), and after the
/// label it goes back to 48 kHz, so the rest of the chain and the audio
/// output see a normal rate and don't ask the system to open the device at
/// 50854 Hz.
const int keyShiftBaseRate = 48000;

/// By how much the estimated key must win over the second one for us to
/// shift onto it: twice what's enough to choose the style (0.05, see
/// MusicalKey.confidence). Shifting a track onto a wrong key creates the
/// clash instead of removing it. On the library's tracks about half stays
/// below: then no shift.
const double keyShiftMinConfidence = 0.1;

/// How much scaletempo2 can stretch or shorten the incoming track at most,
/// shift included: the same 12% that the tempo blend grants every track
/// (see [tempoBlend]). A semitone alone is worth 5.9%.
const double keyShiftMaxStretch = 0.12;

/// The rate declared for a shift of [semitones] semitones: 50854 for one up,
/// 45306 for one down, 48000 for none.
int keyShiftRateFor(int semitones) =>
    (keyShiftBaseRate * math.pow(2, semitones / 12)).round();

/// The pitch (and tempo) ratio the label really gives: the one rounded to
/// the hertz, not exact 2^(1/12), so the mix's tempo comes back exact. The
/// pitch error is thousandths of a cent.
double keyShiftRatio(int semitones) =>
    semitones == 0 ? 1 : keyShiftRateFor(semitones) / keyShiftBaseRate;

/// The speed to give mpv so a track shifted by [semitones] plays at
/// [tempo]: the label already speeds it up by its ratio, and scaletempo2
/// does the rest without touching the pitch.
double mpvSpeedFor(double tempo, int semitones) =>
    tempo / keyShiftRatio(semitones);

/// The shift's filters, at the head of the chain: empty without a shift, so
/// the chain stays as before. At the head so bands, filters and equalizer
/// already work on the shifted sound, with the frequencies you hear.
List<String> keyShiftChain(int semitones) => semitones == 0
    ? const []
    : [
        '@key:format=srate=$keyShiftBaseRate:'
            'out-srate=${keyShiftRateFor(semitones)}',
        '@keyrs:format=srate=$keyShiftBaseRate',
      ];

/// A player's whole `af` chain: the key shift, if any, AutoMix's filters if
/// it's on, the equalizer.
///
/// The shift stays even if AutoMix turns off mid-track: mpv's speed counts
/// it (see [mpvSpeedFor]), and removing it would make the track go slower or
/// faster than it should.
String playerFilterChain({
  required bool automix,
  MixStage stage = MixStage.flat,
  int keyShift = 0,
  String eq = '',
}) => [
  ...keyShiftChain(keyShift),
  if (automix) ...mixFilterChain(stage),
  if (eq.isNotEmpty) eq,
].join(',');

/// By how many semitones to shift the incoming track so its key agrees with
/// the outgoing track's [out]: -1, 0 or +1. [speed] is the speed at which
/// the incoming track plays in the mix.
///
/// Zero when one of the two isn't known or isn't sure (below
/// [keyShiftMinConfidence]), when they already agree (distance up to 0.3:
/// same slot, relative, an adjacent one), or when neither shift gets there.
/// Between the two that get there, the one that brings them closest; at equal
/// distance the one that asks less of scaletempo2 — an incoming track
/// already sped up for the mix is shifted up, since the label speeds it up
/// too and scaletempo2 works less — and if that's equal too, up, as DJs do
/// to raise the energy. Always the same result for the same pair.
int keyShiftFor(
  MusicalKey? out,
  MusicalKey? incoming, {
  double speed = 1,
  double minConfidence = keyShiftMinConfidence,
}) {
  if (out == null || incoming == null) return 0;
  if (out.confidence < minConfidence || incoming.confidence < minConfidence) {
    return 0;
  }
  if (out.distanceTo(incoming) <= 0.3) return 0;
  var best = 0;
  var bestDistance = double.infinity;
  var bestStretch = double.infinity;
  for (final s in const [1, -1]) {
    final d = out.distanceTo(incoming.transposed(s));
    if (d > 0.3) continue;
    final stretch = (mpvSpeedFor(speed, s) - 1).abs();
    if (stretch > keyShiftMaxStretch) continue;
    if (d < bestDistance || (d == bestDistance && stretch < bestStretch)) {
      best = s;
      bestDistance = d;
      bestStretch = stretch;
    }
  }
  return best;
}

/// The mix's keys on one line, for the log: the two on the wheel, and the
/// shift if any, or why there isn't one.
String keyShiftNote(
  MusicalKey? out,
  MusicalKey? incoming,
  int shift, {
  double speed = 1,
}) {
  if (out == null || incoming == null) return 'keys unknown';
  final pair = '${out.camelotName} > ${incoming.camelotName}';
  final conf =
      '${out.confidence.toStringAsFixed(2)}/'
      '${incoming.confidence.toStringAsFixed(2)}';
  if (shift != 0) {
    final to = incoming.transposed(shift);
    return 'keys $pair (confidence $conf), incoming '
        '${shift > 0 ? '+' : ''}$shift semitone: ${to.name} ${to.camelotName}';
  }
  final d = out.distanceTo(incoming);
  if (d <= 0.3) return 'keys $pair compatible';
  if (out.confidence < keyShiftMinConfidence ||
      incoming.confidence < keyShiftMinConfidence) {
    return 'keys $pair, low confidence ($conf): no shift';
  }
  final reachable = [
    1,
    -1,
  ].any((s) => out.distanceTo(incoming.transposed(s)) <= 0.3);
  return reachable
      ? 'keys $pair: a semitone would make them agree, but the incoming '
            'track would be stretched beyond ${(keyShiftMaxStretch * 100).round()}%'
      : 'keys $pair, no semitone brings them closer';
}

/// The facts of a pair of tracks the mix style is chosen from: all measured
/// on the two tracks' audio, nothing random. The same pair always gets the
/// same mix.
class MixFacts {
  /// Whether both tracks have phrases and sections from the audio. Without,
  /// only the tempo is known, and the styles are the old ones: blend or
  /// short blend.
  final bool phrased;

  /// Tempos within 4%, with the outgoing track at its own speed.
  final bool closeTempo;

  /// How much the keys clash, 0-1 (see MusicalKey.distanceTo). Null if one
  /// of the two isn't known.
  final double? keyDistance;

  /// By how many semitones the incoming track is shifted (see
  /// [keyShiftFor]): then [keyDistance] is already the one after the shift,
  /// and the style says so.
  final int keyShift;

  /// Whether the outgoing track has a calm outro after the vocals, at least
  /// 4 dB below its typical volume, and how many bars it lasts.
  final bool lowOutro;
  final int outroBars;

  /// How many bars of the mix the incoming track's vocal-free intro lasts,
  /// before the full track comes in. Zero if it starts full.
  final int introBars;

  /// By how much the incoming track rises where the intro ends, in dB: a
  /// real drop is at least [dropRiseDb]. Null if the intro has vocals, or
  /// there isn't one.
  final double? dropRise;

  const MixFacts({
    this.phrased = false,
    this.closeTempo = false,
    this.keyDistance,
    this.keyShift = 0,
    this.lowOutro = false,
    this.outroBars = 0,
    this.introBars = 0,
    this.dropRise,
  });
}

/// The mix style for a pair of tracks, and why.
///
/// The rules, in order, as a DJ would apply them:
///
/// 1. The long blend ([MixKind.rolling]) when the two tracks are made to
///    sit together for a long time: tempos within 4%, close keys on the
///    wheel, an outgoing track leaving a calm outro of at least 16 bars and
///    an incoming track with an intro of at least 16.
/// 2. The filter build ([MixKind.filterBuild]) when the keys clash: the
///    filters keep the two tracks in different bands, and the clash isn't
///    heard.
/// 3. The drop swap ([MixKind.dropSwap]) when the outgoing track is still
///    full and the incoming one has an intro of at least 4 bars that leads
///    into a drop: the drop falls on the "1" of the outgoing phrase.
/// 4. The filter build again when the outgoing track is still full and the
///    incoming one starts full: a blend would overlap two whole tracks.
/// 5. Otherwise the blend in stages, long or short depending on the tempos.
///
/// The hard cut and the fade aren't here: they're for when the beats don't
/// agree, and the plan without a shared tempo chooses them.
({MixKind kind, String reason}) chooseMixStyle(MixFacts f) {
  final closeOrNot = f.closeTempo ? 'close tempos' : 'slightly distant tempos';
  if (!f.phrased) {
    return (
      kind: f.closeTempo ? MixKind.blend : MixKind.quick,
      reason: '$closeOrNot, without section analysis',
    );
  }
  // The distance is the one you'll hear: after the one-semitone shift, if
  // the plan decided one. Two keys that clashed and that the shift brought
  // in agreement no longer ask for the filter build, and can also do the
  // long blend.
  final key = f.keyDistance;
  final keyOk = key != null && key <= 0.3;
  final keyClash = key != null && key >= 0.7;
  final shifted = f.keyShift == 0
      ? ''
      : ' (with the incoming track shifted by ${f.keyShift > 0 ? '+' : ''}'
            '${f.keyShift} semitone)';
  if (f.closeTempo &&
      keyOk &&
      f.lowOutro &&
      f.outroBars >= 16 &&
      f.introBars >= 16) {
    return (
      kind: MixKind.rolling,
      reason:
          'calm outro of ${f.outroBars} bars, intro of ${f.introBars}, '
          'compatible tempos and keys$shifted, DJ curves',
    );
  }
  if (keyClash) {
    return (
      kind: MixKind.filterBuild,
      reason: 'clashing keys: the filters keep the two tracks apart',
    );
  }
  final rise = f.dropRise;
  if (!f.lowOutro && f.introBars >= 4 && rise != null && rise >= dropRiseDb) {
    return (
      kind: MixKind.dropSwap,
      reason:
          'incoming drop after ${f.introBars} bars of intro '
          '(+${rise.toStringAsFixed(0)} dB), outgoing track still full',
    );
  }
  if (!f.lowOutro && f.introBars < 4) {
    return (
      kind: MixKind.filterBuild,
      reason: 'outgoing track still full and incoming track starts full',
    );
  }
  return (
    kind: f.closeTempo ? MixKind.blend : MixKind.quick,
    reason: '$closeOrNot${f.lowOutro ? ', calm outro' : ''}',
  );
}

/// The length one step shorter: 32, 16, 8, 4, 2 bars. The drop swap has 10
/// or 6, and goes down to the same ones.
int _shorter(int bars) => bars > 16
    ? 16
    : bars > 8
    ? 8
    : bars > 4
    ? 4
    : bars ~/ 2;

/// Plans the mix between two analyzed tracks, like a DJ.
///
/// The style depends on the pair (see [chooseMixStyle]): sixteen bars if the
/// tempos are nearly equal and the beats sure, eight if they agree with less
/// margin, up to thirty-two on a calm outro, the drop swap, the filter
/// build, two bars in echo if the incoming vocals arrive right away. The
/// transition always ends before the incoming track starts singing: two
/// voices together are the worst mix there is, in both directions.
///
/// The mix starts on the "1" of a phrase of the outgoing track (see
/// PhraseMap): at the start of its outro, if it has one, and always after
/// the last line. The incoming track starts so that the end of its intro —
/// its drop — in turn falls on a phrase of the outgoing track, usually right
/// at the end of the mix. Without phrases from the audio, the outro is where
/// the music drops at least 4 dB below the track's typical level, and the
/// phrases are groups of four bars. If the music ends before the mix, its
/// last stretch repeats in time.
///
/// When the beats aren't reliable or the tempos too different, the hard cut
/// of [cutStage] or the fade of [fadeStage]: no shared beats, so no beats
/// overlapping each other.
///
/// [notBefore] is for the mix that arrives late — the next track's analysis
/// or lyrics ready only after the chosen point: the plan is redone from there
/// on instead of giving up. Giving up meant letting the track end, trailing
/// silence included, and starting the other from its initial silence: the
/// two tracks silent together.
BeatMixPlan? planBeatMix({
  required BeatGrid out,
  required BeatGrid incoming,
  double? vocalsEnd,
  double? inVocalsStart,
  List<double> outLines = const [],
  double minConfidence = 0.8,
  bool stems = false,
  double? notBefore,
  int outKeyShift = 0,
  MixChoice? choice,
}) {
  // Phrases are searched once: the outgoing track on its end grid, the
  // incoming one on its start grid, the same ones the mix uses.
  final outMap = analyzePhrases(out);
  final inMap = analyzePhrases(incoming);
  BeatMixPlan? plan({required bool echoFirst}) => _planBeatMix(
    out: out,
    incoming: incoming,
    outMap: outMap,
    inMap: inMap,
    vocalsEnd: vocalsEnd,
    inVocalsStart: inVocalsStart,
    outLines: outLines,
    minConfidence: minConfidence,
    stems: stems,
    echoFirst: echoFirst,
    notBefore: notBefore,
    outKeyShift: outKeyShift,
    choice: choice,
  );
  // A handover decided by hand doesn't move to the last sung bar: it's
  // already where you put it.
  if (!stems || (choice != null && !choice.isAuto)) {
    return plan(echoFirst: false);
  }
  // First the move only stems allow: entering on the last sung bar and
  // sending it into echo. If the incoming track sings too early for the echo
  // to fit, the usual mix — which waits for the end of the line and
  // shortens to avoid overlapping voices — with the vocals off only where
  // really needed.
  final echo = plan(echoFirst: true);
  if (echo?.stems?.echoFrom != null) return echo;
  return plan(echoFirst: false);
}

BeatMixPlan? _planBeatMix({
  required BeatGrid out,
  required BeatGrid incoming,
  required PhraseMap outMap,
  required PhraseMap inMap,
  double? vocalsEnd,
  double? inVocalsStart,
  List<double> outLines = const [],
  double minConfidence = 0.35,
  bool stems = false,
  bool echoFirst = false,
  double? notBefore,
  int outKeyShift = 0,
  MixChoice? choice,
}) {
  final sure =
      out.confidence >= minConfidence && incoming.confidence >= minConfidence;
  final blend = sure ? tempoBlend(out.bpm, incoming.bpm) : null;
  // Without shared beats, or if you chose a style that doesn't need them:
  // the cut or the fade. A beat-matched style chosen on two tracks that
  // don't agree becomes the cut: overlapping beats sound worse.
  if (blend == null || (choice?.unmatched ?? false)) {
    return _planCut(
      out: out,
      incoming: incoming,
      outMap: outMap,
      vocalsEnd: vocalsEnd,
      notBefore: notBefore,
      choice: choice,
    );
  }
  final speed = blend.inc;
  final outSpeed = blend.out;
  // Seconds of the incoming track in seconds of the outgoing one, and vice
  // versa: the two measures of the mix.
  double inToOut(double x) => x / speed * outSpeed;
  double outToIn(double x) => x / outSpeed * speed;

  final bar = out.barLength;
  final compatible = outSpeed == 1 && (speed - 1).abs() <= 0.04;

  var inStart = incoming.barAtOrAfter(incoming.musicStart - 0.05);
  if (inStart < 0) inStart += incoming.barLength;
  final inFirst = inStart;

  // --- The pair's facts, for the style ---
  //
  // The incoming track's intro: how far it goes without vocals, in mix bars
  // (with double or half tempo they aren't its own). If the vocals start
  // before the end of the intro, the useful intro ends there, and a drop
  // after the vocals isn't a drop to swap on.
  final drop = inMap.introEnd;
  final cleanIntro =
      drop != null &&
      (inVocalsStart == null || inVocalsStart >= drop - incoming.barLength);
  final introUntil = drop == null
      ? inFirst
      : cleanIntro
      ? drop
      : math.max(inFirst, inVocalsStart!);
  final introBars = math.max(
    0,
    ((introUntil - inFirst) / outToIn(bar) + 1e-6).floor(),
  );
  // The outgoing track's outro, from the sections.
  final outroAt = outMap.outroStart;
  final typical = out.medianLevel;
  final outroLevel = outroAt == null
      ? null
      : out.levelBetween(outroAt, out.musicEnd);
  final lowOutro =
      outroAt != null &&
      outroLevel != null &&
      typical != null &&
      outroLevel <= typical - 4 &&
      (vocalsEnd == null || outroAt >= vocalsEnd - bar);
  final outroBars = outroAt == null
      ? 0
      : ((out.musicEnd - outroAt) / bar + 1e-6).floor();
  // The keys as heard: the outgoing track with the shift it got on entry
  // (it stays until its end), the incoming one with the one given to it now,
  // if they clash. The same pair, the same shift.
  final outKey = out.key?.transposed(outKeyShift);
  final keyShift = keyShiftFor(outKey, incoming.key, speed: speed);
  final inKey = incoming.key?.transposed(keyShift);
  final keyDistance = switch ((outKey, inKey)) {
    (final a?, final b?) when a.confidence >= 0.05 && b.confidence >= 0.05 =>
      a.distanceTo(b),
    _ => null,
  };
  final style = chooseMixStyle(
    MixFacts(
      phrased: outMap.phrased && inMap.phrased,
      closeTempo: compatible,
      keyDistance: keyDistance,
      keyShift: keyShift,
      lowOutro: lowOutro,
      outroBars: outroBars,
      introBars: introBars,
      dropRise: cleanIntro ? inMap.introRise : null,
    ),
  );
  var kind = style.kind;
  final why = [style.reason];
  // The style or length chosen by hand: they hold even against AutoMix's
  // rules (the long blend on vocals that arrive early, for example).
  final manual = choice?.kind != null || choice?.bars != null;
  if (choice?.kind case final k?) {
    kind = k;
    why.add('style chosen by hand: ${k.name}');
  }

  var bars = switch (kind) {
    // Thirty-two only if outro and intro both have them, and if they fit in a
    // minute: beyond that, even the best blend feels long.
    MixKind.rolling =>
      outroBars >= 32 && introBars >= 32 && 32 * bar <= 64 ? 32 : 16,
    // Four or eight bars of intro before the drop, and two after: the
    // outgoing track vanishes on the new phrase.
    MixKind.dropSwap => (introBars >= 8 ? 8 : 4) + 2,
    MixKind.blend => 16,
    _ => 8,
  };
  // Never beyond half a minute: at 80 BPM sixteen bars are 48 seconds.
  if (kind == MixKind.blend) {
    while (bars > 8 && bars * bar > 32) {
      bars = _shorter(bars);
    }
    if (bars < 16) kind = MixKind.quick;
  }
  if (manual) {
    bars = choice?.bars ?? (kind == MixKind.echo ? 2 : bars);
    bars = bars.clamp(1, 32);
    if (kind == MixKind.blend && bars < 16) kind = MixKind.quick;
    if (kind == MixKind.quick && bars >= 16) kind = MixKind.blend;
    if (choice?.bars != null) why.add('$bars bars chosen by hand');
  }

  // --- Where the incoming track starts ---
  //
  // Its drop must fall on the "1" of a phrase of the outgoing track. The mix
  // starts on a phrase and lasts a multiple of four bars: it's enough for
  // the incoming track to start as many bars before the drop as the mix
  // lasts (in the drop swap, as many as precede the swap). An intro longer
  // than the mix is partly skipped, as every DJ does; a shorter one stays
  // whole, and the drop falls inside the mix, after its bars.
  if (cleanIntro) {
    final align = kind == MixKind.dropSwap ? bars - 2 : bars;
    if (introBars >= align) {
      final x = drop - outToIn(align * bar);
      final k = ((x - incoming.firstBar) / incoming.barLength).roundToDouble();
      final snapped = incoming.firstBar + k * incoming.barLength;
      if (snapped >= inFirst - 1e-6) inStart = snapped;
    }
  }
  // Where it enters, chosen by hand: on the nearest bar of its grid.
  if (choice?.inStart case final x?) {
    final k = ((x - incoming.firstBar) / incoming.barLength).roundToDouble();
    inStart = math.max(0, incoming.firstBar + k * incoming.barLength);
    why.add("entry chosen by hand at ${inStart.toStringAsFixed(1)} s");
  }

  // From where to exit, for a mix of length [length].
  double pickStart(double length) {
    var start = out.barAtOrBefore(out.musicEnd - length);
    if (outMap.phrased) {
      // The outro found from the sections already starts on a boundary: we
      // mix on a part made to be left, not on the last chorus.
      if (outroAt != null &&
          outroAt + length <= out.musicEnd + 1e-6 &&
          outroAt >= out.musicEnd - 90 &&
          (vocalsEnd == null || outroAt >= vocalsEnd - bar)) {
        start = outroAt;
      }
    } else if (typical != null) {
      // Without sections, the outro from the volume.
      final from = math.max(vocalsEnd ?? out.musicEnd - 60, out.musicEnd - 60);
      // The first calm bar, and the three after it calm too: a real outro
      // already starts on a phrase, and asking for the phrase here sometimes
      // started still inside the last chorus.
      for (
        var b = out.barAtOrAfter(from);
        b + length <= out.musicEnd;
        b += bar
      ) {
        final first = out.levelBetween(b, b + bar);
        final next = out.levelBetween(b, b + 4 * bar);
        if (first != null &&
            next != null &&
            first <= typical - 4 &&
            next <= typical - 4) {
          start = b;
          break;
        }
      }
    }
    if (vocalsEnd != null) {
      final afterVocals = out.barAtOrAfter(vocalsEnd);
      if (afterVocals < start) {
        // A long tail after the vocals is skipped, but never more than thirty
        // seconds before the end: a real instrumental ending should be heard.
        // With phrases, from the "1" of the first phrase after the vocals.
        if (afterVocals >= out.musicEnd - 30 && start - afterVocals > 8 * bar) {
          final phrase = outMap.atOrAfter(afterVocals);
          start = phrase != null && phrase < start ? phrase : afterVocals;
        }
      } else if (afterVocals > start && !echoFirst) {
        // The vocals last almost until the end: we wait for the line, and
        // the loop provides the missing music. With separated vocals it isn't
        // needed: the phrase ends and goes into echo over the music that's
        // already changing.
        final lastBar = out.barAtOrBefore(out.musicEnd) - bar;
        start = afterVocals < lastBar ? afterVocals : lastBar;
      }
    }
    return start;
  }

  // On the phrase: the mix starts on the "1" of a phrase.
  //
  // With phrases from the audio, the found boundary or the 8-bar phrase
  // nearest within two bars, or the 4-bar phrase within one (see
  // PhraseMap.nearest). Without, at the start of a group of four bars counted
  // from the first downbeat of the music, if there's one within at most a
  // bar. Always without needing the loop. The nearest and not always the
  // next: the calm ending found from the volume arrives at most a bar after
  // the real phrase, and going forward would skip a whole one.
  double onPhrase(double start, double length) {
    if (outMap.phrased) {
      bool ok(double p) =>
          p >= out.musicStart &&
          p + length <= out.musicEnd + 1e-6 &&
          (notBefore == null || p >= notBefore);
      // If there's no suitable nearby one — usually because the mix would end
      // past the music — the last 8-bar phrase or the last boundary before,
      // up to eight bars: better to leave a bit early than mid-phrase.
      final back = outMap.atOrBefore(start, reach: 8);
      return outMap.nearest(start, ok: ok) ??
          (back != null && ok(back) ? back : start);
    }
    final after = out.phraseAtOrAfter(start);
    final before = after - 4 * bar;
    final phrase = (after - start) <= (start - before) ? after : before;
    if ((phrase - start).abs() <= bar + 1e-6 &&
        phrase >= out.musicStart &&
        phrase + length <= out.musicEnd) {
      return phrase;
    }
    return start;
  }

  var length = bars * bar;
  var start = pickStart(length);
  if (notBefore != null && start < notBefore) {
    start = out.barAtOrAfter(notBefore);
    // Fewer bars fit from here: shorten, sixteen, eight, four.
    final was = kind;
    while (bars > 4 && start + length > out.musicEnd) {
      bars = _shorter(bars);
      kind = MixKind.quick;
      length = bars * bar;
    }
    if (kind != was) why.add('late: $bars bars');
    // Too late even for four bars: the hard cut, on time.
    if (start + length > out.musicEnd) {
      return _planCut(
        out: out,
        incoming: incoming,
        outMap: outMap,
        vocalsEnd: vocalsEnd,
        notBefore: notBefore,
      );
    }
  }

  // With separated vocals, if the outgoing track sings until near the end,
  // the mix starts a bar before its last sung bar: the phrase ends, comes
  // back in echo, and the other track enters underneath. It's the gesture
  // that distinguishes a mix from a fade, and without stems it couldn't be
  // done — the echoed vocals would have dragged all the music along. With
  // phrases the mix instead starts on the "1" of the phrase where that bar
  // falls, at most four bars before: the vocals end over the rising
  // incoming track, and come back in echo.
  double? echoBar;
  if (echoFirst &&
      vocalsEnd != null &&
      vocalsEnd > out.musicEnd - 45 &&
      vocalsEnd < out.musicEnd - out.beatLength) {
    final last = out.barAtOrBefore(vocalsEnd - 0.05);
    final from = outMap.atOrBefore(last - bar) ?? last - bar;
    if (from >= out.musicStart) {
      start = from;
      echoBar = last;
    }
  }

  if (echoBar == null) start = onPhrase(start, length);

  // The two voices clash only if they overlap in time: if the incoming
  // track starts singing while the outgoing one is still singing. Before,
  // only the presence of incoming vocals counted, and "Illegal" — which
  // sings after a few seconds — came out of "Girl Like Me", which in the mix
  // sings at most the first second, with a two-bar echo instead of a
  // transition. Without the outgoing track's lyrics we don't know how far it
  // sings: we stay cautious.
  final outSingsFor = vocalsEnd == null
      ? double.infinity
      : math.max(0.0, vocalsEnd - start);
  final inSingsAfter = inVocalsStart == null
      ? double.infinity
      : inToOut(inVocalsStart - inStart);
  final outMaySing = inSingsAfter < outSingsFor + out.beatLength;
  // With separated vocals the clash doesn't shorten the mix: it's enough to
  // turn off the outgoing vocals a beat before the other one sings, and the
  // transition stays long. Without, the only way was the two-bar echo.
  // The vocal handover, for a mix starting at [from] and lasting [len]: the
  // first end of line of the outgoing track after the incoming one would have
  // started singing, within two bars — more and too much would be taken from
  // the incoming track — and with at least a bar of mix afterward.
  double? exchangeFor(double from, double len) {
    if (!stems || !inSingsAfter.isFinite) return null;
    final ends = [
      for (final l in outLines) l - from,
      if (vocalsEnd != null) vocalsEnd - from,
    ]..sort();
    for (final e in ends) {
      if (e < inSingsAfter) continue;
      if (e > inSingsAfter + 2 * bar || e > len - bar) return null;
      return e;
    }
    return null;
  }

  // With separated vocals the mix isn't shortened if the voices can pass
  // the baton, or if it's enough to turn off the outgoing one leaving it at
  // least a bar.
  final duckable =
      stems &&
      (exchangeFor(start, length) != null ||
          inSingsAfter - out.beatLength >= bar);
  if (outMaySing &&
      inVocalsStart != null &&
      inVocalsStart > inStart &&
      !echoFirst &&
      !duckable &&
      !manual) {
    final room = inToOut(inVocalsStart - inStart);
    final fit = (room / bar).floor();
    if (fit < 4) {
      kind = MixKind.echo;
      bars = 2;
      why.add('incoming track sings right away: two-bar echo');
    } else {
      final was = bars;
      while (bars > fit) {
        bars = _shorter(bars);
      }
      if (bars < 4) bars = 4;
      if (bars != was) why.add('shortened to $bars bars: incoming track sings');
      if (bars != was || kind == MixKind.blend || kind == MixKind.quick) {
        kind = bars >= 16 ? MixKind.blend : MixKind.quick;
      }
    }
    length = bars * bar;
    start = pickStart(length);
    if (outMap.phrased) start = onPhrase(start, length);
  }
  // The exit chosen by hand: on the nearest bar, and never before the music
  // starts.
  if (choice?.outStart case final x?) {
    final k = ((x - out.firstBar) / out.barLength).roundToDouble();
    start = math.max(out.musicStart, out.firstBar + k * out.barLength);
    why.add("exit chosen by hand at ${start.toStringAsFixed(1)} s");
  }
  // If the loop is needed to get to the end, at most eight bars: the same bar
  // repeated sixteen times, for half a minute, is noticeable. And the drop
  // swap wants the outgoing track full until the drop, not a looped bar. The
  // filter build holds up the loop: under the rising highpass it's a DJ's
  // "loop roll".
  if (!manual &&
      (kind == MixKind.blend ||
          kind == MixKind.rolling ||
          kind == MixKind.dropSwap) &&
      start + length > out.musicEnd) {
    bars = 8;
    kind = MixKind.quick;
    length = bars * bar;
    why.add('the music ends first: eight bars with the loop');
  }
  if (start < out.musicStart) start = out.musicStart;
  if (notBefore != null && start < notBefore) {
    start = out.barAtOrAfter(notBefore);
  }

  double? loopStart, loopEnd;
  if (kind == MixKind.echo) {
    // The echo: the last beat before the mix, repeated.
    loopEnd = start;
    loopStart = start - out.beatLength;
  } else if (start + length > out.musicEnd) {
    loopEnd = out.barAtOrBefore(out.musicEnd);
    loopStart = loopEnd - bar;
    if (loopStart < start) {
      loopStart = null;
      loopEnd = null;
    }
  }

  StemPlan? stemPlan;
  if (stems) {
    // The two voices: from when the incoming track sings, once the mix has started.
    var duckAt = outMaySing
        ? math.max(0.0, inSingsAfter - out.beatLength)
        : double.infinity;
    // Turning off the vocals at instant zero means cutting them mid-phrase:
    // less than a bar and we leave it. The usual mix has already shortened to
    // avoid overlapping voices.
    if (duckAt < bar) duckAt = double.infinity;
    // Even better than the cut: the outgoing track finishes the line and the vocals pass.
    final exchangeAt = outMaySing ? exchangeFor(start, length) : null;
    if (exchangeAt != null) duckAt = exchangeAt + StemPlan.exchangeFade / 2;
    // The last bar sung by the outgoing track, if it falls in the mix and
    // there's room to repeat it at least twice before the other one sings.
    double? echoFrom;
    var repeats = 0;
    if (vocalsEnd != null && vocalsEnd > start && vocalsEnd < start + length) {
      final from = (echoBar ?? out.barAtOrBefore(vocalsEnd - 0.05)) - start;
      if (from >= 0) {
        // The echo is outgoing vocals: it must end before the incoming track
        // sings, whatever is decided about the fade-out.
        final limit = math.min(length, inSingsAfter - out.beatLength);
        repeats = math.min(3, ((limit - (from + bar)) / bar).floor());
        if (repeats >= 2) echoFrom = from;
      }
    }
    stemPlan = StemPlan(
      duckAt: duckAt,
      echoFrom: echoFrom,
      echoLength: echoFrom == null ? 0 : bar,
      echoRepeats: echoFrom == null ? 0 : repeats,
      exchangeAt: exchangeAt,
      // The handover can slide as far as [exchangeFor] would have accepted
      // it: two bars after the incoming track would have started, and one bar
      // before the end of the mix.
      latestDuck: exchangeAt == null
          ? null
          : math.min(inSingsAfter + 2 * bar, length - bar) +
                StemPlan.exchangeFade / 2,
    );
  }

  // The drop swap: the swap on the "1" of the drop, after the intro bars,
  // and a beat wide.
  final swapAt = kind == MixKind.dropSwap ? (bars - 2) / bars : 0.8;
  final swapWidth = kind == MixKind.dropSwap
      ? 0.5 * out.beatLength / length
      : 0.02;
  // The tempo echo: three quarters of a beat in the echo exit — the DJs'
  // "dotted eighth", which fits between the beats instead of doubling them —
  // half in the filter build, which has to push.
  final echoDelay = switch (kind) {
    MixKind.echo => 0.75 * out.beatLength,
    MixKind.filterBuild => 0.5 * out.beatLength,
    _ => null,
  };

  return BeatMixPlan(
    stems: stemPlan,
    kind: kind,
    outStart: start,
    inStart: inStart,
    bars: bars,
    length: length,
    speed: speed,
    outSpeed: outSpeed,
    loopStart: loopStart,
    loopEnd: loopEnd,
    swapAt: swapAt,
    swapWidth: swapWidth,
    echoDelay: echoDelay,
    keyShift: keyShift,
    keyNote: keyShiftNote(outKey, incoming.key, keyShift, speed: speed),
    reason: why.join('; '),
    notes: _phraseNotes(
      outMap: outMap,
      inMap: inMap,
      outStart: start,
      inStart: inStart,
      drop: drop,
      inBar: outToIn(bar),
    ),
    outLevel: out.levelBetween(start, math.min(start + length, out.musicEnd)),
    inLevel: incoming.levelBetween(
      inStart,
      inStart + length / outSpeed * speed,
    ),
    outBeat: out.beatLength,
    inBeat: incoming.beatLength,
  );
}

/// The mix's phrases and sections on one line, for the log: where the
/// outgoing track leaves and what point that is, where the incoming track
/// enters and where its drop falls, and the sections of the two tracks.
String _phraseNotes({
  required PhraseMap outMap,
  required PhraseMap inMap,
  required double outStart,
  required double inStart,
  required double? drop,
  required double inBar,
}) {
  final section = outMap.sectionAt(outStart);
  final landing = drop == null || drop < inStart
      ? ''
      : ', drop at ${drop.toStringAsFixed(1)} s which falls '
            '${((drop - inStart) / inBar).toStringAsFixed(1)} bars into the mix';
  return 'exit ${outStart.toStringAsFixed(1)} s on ${outMap.levelOf(outStart)}'
      '${section == null ? '' : ' (${section.kind.name})'}; '
      'incoming from ${inStart.toStringAsFixed(1)} s$landing; '
      'outgoing: ${outMap.describe()}; incoming: ${inMap.describe()}';
}

/// The plan without shared beats: the filtered transition or the fade, and
/// where the incoming track starts from.
///
/// The fade when nothing else is needed: the outgoing track already ends
/// fading out (the last eight seconds 6 dB below its typical level) or the
/// incoming one starts softly. Otherwise the filtered transition, with the
/// exit echo.
///
/// The midpoint — the bass swap, or the center of the fade — falls after the
/// end of the vocals, at the start of the calm ending if there is one,
/// otherwise shortly before the music ends: the tail of silence or fade-out
/// isn't listened to. On a downbeat of the outgoing track, or on the "1" of
/// one of its phrases, if its grid can be trusted. In the filtered
/// transition the incoming track starts from its first downbeat and rises
/// for a whole number of its bars, about four and a half seconds: that way
/// the swap falls on its downbeat too.
BeatMixPlan _planCut({
  required BeatGrid out,
  required BeatGrid incoming,
  required PhraseMap outMap,
  double? vocalsEnd,
  double? notBefore,
  MixChoice? choice,
}) {
  final outTypical = out.medianLevel;
  final inTypical = incoming.medianLevel;
  final outTail = out.levelBetween(out.musicEnd - 8, out.musicEnd);
  final inHead = incoming.levelBetween(
    incoming.musicStart,
    incoming.musicStart + 8,
  );
  final quietEnd =
      outTypical != null && outTail != null && outTail <= outTypical - 6;
  final quietStart =
      inTypical != null && inHead != null && inHead <= inTypical - 6;
  final fade = switch (choice?.kind) {
    MixKind.fade => true,
    MixKind.cut => false,
    _ => quietEnd || quietStart,
  };
  final reason = choice?.kind == MixKind.fade || choice?.kind == MixKind.cut
      ? 'style chosen by hand: ${choice!.kind!.name}'
      : !fade
      ? 'beats that do not match: filtered transition with echo'
      : quietEnd
      ? 'beats that do not match, the outgoing track ends fading out'
      : 'beats that do not match, the incoming track starts softly';

  final target = fade ? fadeLength / 2 : cutLength * cutDrop;
  var before = target;
  var inStart = incoming.musicStart;
  if (!fade && incoming.confidence >= 0.8) {
    inStart = incoming.barAtOrAfter(incoming.musicStart - 0.05);
    if (inStart < 0) inStart += incoming.barLength;
    final bars = math.max(1, (target / incoming.barLength).round());
    before = bars * incoming.barLength;
  }
  final length = fade ? fadeLength : before / cutDrop;

  var drop = out.musicEnd - 0.5;
  final typical = out.medianLevel;
  if (typical != null) {
    final from = math.max(vocalsEnd ?? out.musicEnd - 30, out.musicEnd - 30);
    for (var t = from; t + 1 <= out.musicEnd; t += 0.5) {
      final level = out.levelBetween(t, t + 4);
      if (level != null && level <= typical - 6) {
        drop = t + before;
        break;
      }
    }
  }
  if (vocalsEnd != null && drop < vocalsEnd && vocalsEnd < out.musicEnd) {
    drop = vocalsEnd;
  }
  if (out.confidence >= 0.8) {
    // The "1" of a nearby phrase, if there are phrases; the downbeat after,
    // otherwise, and if it falls past the end of the music the one before.
    final phrase = outMap.nearest(
      drop,
      ok: (p) =>
          p <= out.musicEnd && (vocalsEnd == null || p >= vocalsEnd - 0.05),
    );
    if (phrase != null) {
      drop = phrase;
    } else {
      final after = out.barAtOrAfter(drop);
      drop = after <= out.musicEnd ? after : out.barAtOrBefore(drop);
    }
  }
  drop = math.min(drop, out.musicEnd);
  // The exit and entry chosen by hand, as they are: without shared beats
  // there's no bar to align them on.
  if (choice?.outStart case final x?) drop = x + before;
  if (choice?.inStart case final x?) inStart = math.max(0, x);
  if (notBefore != null && drop - before < notBefore) drop = notBefore + before;
  final start = math.max(out.musicStart, drop - before);

  return BeatMixPlan(
    kind: fade ? MixKind.fade : MixKind.cut,
    outStart: start,
    inStart: inStart,
    bars: 0,
    length: length,
    speed: 1,
    matched: false,
    stems: const StemPlan(),
    echoBeat: fade ? null : out.beatLength.clamp(0.3, 0.9).toDouble(),
    // Without shared beats the incoming track plays as it is: the overlap is
    // short, and shifting it for the whole track wouldn't be worth it.
    keyNote: 'no key shift without a beat-matched mix',
    reason: reason,
    notes:
        'center ${drop.toStringAsFixed(1)} s on ${outMap.levelOf(drop)}; '
        'outgoing: ${outMap.describe()}',
    outLevel: out.levelBetween(start, math.min(drop, out.musicEnd)),
    inLevel: incoming.levelBetween(inStart + before, inStart + length),
  );
}
