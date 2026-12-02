import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fftea/fftea.dart';

/// A song's key: the root note (0 = C, 11 = B), major or minor, and how
/// far the estimate can be trusted.
class MusicalKey {
  final int pitchClass;
  final bool minor;

  /// By how much the chosen key beats the second, 0-1. Below 0.05 the
  /// estimate is almost a coin toss: songs with no clear center, or
  /// spoken ones.
  final double confidence;

  const MusicalKey(this.pitchClass, this.minor, [this.confidence = 1]);

  static const _names = [
    'C', 'C♯', 'D', 'E♭', 'E', 'F', 'F♯', 'G', 'A♭', 'A', 'B♭', 'B', //
  ];

  String get name => '${_names[pitchClass]}${minor ? 'm' : ''}';

  /// The number on the Camelot wheel, the DJs' one: keys with close numbers,
  /// or with the same number, mix without clashing.
  int get camelot => minor
      ? const [5, 12, 7, 2, 9, 4, 11, 6, 1, 8, 3, 10][pitchClass]
      : const [8, 3, 10, 5, 12, 7, 2, 9, 4, 11, 6, 1][pitchClass];

  String get camelotName => '$camelot${minor ? 'A' : 'B'}';

  /// The same key shifted by [semitones] semitones, with the same
  /// confidence: it's the one you hear when AutoMix shifts a song (see
  /// keyShiftFor). One semitone up is seven slots ahead on the wheel,
  /// one down five.
  MusicalKey transposed(int semitones) => semitones == 0
      ? this
      : MusicalKey((pitchClass + semitones) % 12, minor, confidence);

  /// How much it clashes to go from this key to [other], 0-1, on the wheel:
  /// same slot 0, one next to it or the relative (same number, other
  /// letter) a little, farther away always more.
  double distanceTo(MusicalKey other) {
    final d = (camelot - other.camelot).abs();
    final steps = math.min(d, 12 - d) + (minor == other.minor ? 0 : 1);
    return switch (steps) {
      0 => 0,
      1 => 0.3,
      2 => 0.7,
      _ => 1,
    };
  }
}

/// The Albrecht and Shanahan profiles: how much each of the twelve notes
/// "belongs" to a major or minor key, measured on a corpus of music.
/// Tested on the library songs against the published keys, together with
/// Krumhansl-Kessler, Temperley and KeyFinder's: these get 5 out of 7
/// right (Krumhansl 2), and the other two they get wrong by a fifth, i.e.
/// one slot on the wheel — for reordering, almost nothing.
const _majorProfile = [
  0.238, 0.006, 0.111, 0.006, 0.137, 0.094, 0.016, 0.214, 0.009, 0.080, //
  0.008, 0.081,
];
const _minorProfile = [
  0.220, 0.006, 0.104, 0.123, 0.019, 0.103, 0.012, 0.214, 0.062, 0.022, //
  0.061, 0.052,
];

const int _frame = 8192;

/// Estimates the key from mono samples at [rate] Hz.
///
/// The classic method: for each window, how much energy falls on each of
/// the twelve notes (the chromagram), summed over the whole song and
/// compared with the profiles of the 24 keys. Every window weighs the
/// same, so the loud chorus doesn't count more than the verse. Null on a
/// song that is too short or silent.
MusicalKey? estimateKey(Int16List samples, int rate) {
  final frames = samples.length ~/ _frame;
  if (frames < 8) return null;
  final fft = FFT(_frame);
  final window = Float64List(_frame);
  for (var i = 0; i < _frame; i++) {
    window[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / (_frame - 1));
  }
  // From each band to its note, between 100 Hz and 5 kHz: below it's mostly
  // the kick, which confuses. Also tried 65 Hz - 2 kHz: worse.
  final pcOf = Int8List(_frame ~/ 2)..fillRange(0, _frame ~/ 2, -1);
  for (var k = 1; k < _frame ~/ 2; k++) {
    final f = k * rate / _frame;
    if (f < 100 || f > 5000) continue;
    final midi = 69 + 12 * math.log(f / 440) / math.ln2;
    pcOf[k] = midi.round() % 12;
  }

  final chroma = Float64List(12);
  final buf = Float64List(_frame);
  final frameChroma = Float64List(12);
  for (var t = 0; t < frames; t++) {
    final start = t * _frame;
    for (var i = 0; i < _frame; i++) {
      buf[i] = samples[start + i] / 32768 * window[i];
    }
    final bins = fft.realFft(buf);
    frameChroma.fillRange(0, 12, 0);
    var sum = 0.0;
    for (var k = 1; k < _frame ~/ 2; k++) {
      final pc = pcOf[k];
      if (pc < 0) continue;
      final z = bins[k];
      // The energy and not the amplitude: the dominant notes count more than
      // the carpet of harmonics between one and the other.
      final m = z.x * z.x + z.y * z.y;
      frameChroma[pc] += m;
      sum += m;
    }
    // Nearly silent windows say nothing, and normalized they would
    // inflate the noise.
    if (sum < 1e-3) continue;
    for (var pc = 0; pc < 12; pc++) {
      chroma[pc] += frameChroma[pc] / sum;
    }
  }
  if (chroma.every((c) => c == 0)) return null;

  var best = -2.0, second = -2.0;
  var bestPc = 0;
  var bestMinor = false;
  for (final minor in [false, true]) {
    final profile = minor ? _minorProfile : _majorProfile;
    for (var tonic = 0; tonic < 12; tonic++) {
      final r = _correlation(chroma, profile, tonic);
      if (r > best) {
        second = best;
        best = r;
        bestPc = tonic;
        bestMinor = minor;
      } else if (r > second) {
        second = r;
      }
    }
  }
  return MusicalKey(bestPc, bestMinor, (best - second).clamp(0.0, 1.0));
}

/// Pearson correlation between the chromagram and the profile shifted to
/// the tonic [tonic].
double _correlation(Float64List chroma, List<double> profile, int tonic) {
  var mc = 0.0, mp = 0.0;
  for (var i = 0; i < 12; i++) {
    mc += chroma[i];
    mp += profile[i];
  }
  mc /= 12;
  mp /= 12;
  var num = 0.0, dc = 0.0, dp = 0.0;
  for (var i = 0; i < 12; i++) {
    final c = chroma[(i + tonic) % 12] - mc;
    final p = profile[i] - mp;
    num += c * p;
    dc += c * c;
    dp += p * p;
  }
  return dc == 0 || dp == 0 ? 0 : num / math.sqrt(dc * dp);
}
