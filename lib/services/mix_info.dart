import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/track.dart';
import 'automix.dart' show MixStage, highpassOff, lowpassOpen;

/// The AutoMix mix in progress: who is going out, who is coming in and how
/// far along it is.
///
/// It lives outside PlayerState on purpose: the progress changes dozens of
/// times a second, and inside the player state it would rebuild everyone
/// watching it. Here only whoever draws the mix watches it.
class MixInfo {
  final Track from;
  final Track to;

  /// From 0 (all outgoing) to 1 (all incoming).
  final double progress;

  const MixInfo({required this.from, required this.to, required this.progress});
}

final mixInfoProvider = StateProvider<MixInfo?>((ref) => null);

/// Bass, mids and highs of a track over time, 0-1, at [rate] values per
/// second (see services/waveform.dart, bandsOf).
typedef MixBands = ({List<double> low, List<double> mid, List<double> high});

/// The upcoming AutoMix mix: where it starts in the track being heard, how
/// long it lasts, the waves and bands of the two tracks, and what AutoMix
/// does instant by instant. The progress bar shows it before it arrives (how
/// the two waves will intertwine), and during the mix it draws the two
/// tracks on it with bass, mids and highs as the mix lets them through.
class MixPlanInfo {
  /// The outgoing track it applies to: once the mix is over, the plan is
  /// stale.
  final String fromId;
  final Track to;

  /// Where it starts in the outgoing track and how long it lasts, in
  /// seconds of the outgoing one.
  final double outStart;
  final double length;

  /// Where the incoming one starts, and how many of its seconds pass for each
  /// second of the outgoing one (the two can play at different speeds).
  final double inStart;
  final double inPerOut;

  /// The incoming track's wave (see waveformOf), at [waveRate] values per
  /// second: for the mix preview on the bar.
  final List<double> toWave;
  final double waveRate;

  /// The bands of the two tracks, at [bandRate] values per second.
  final MixBands? fromBands;
  final MixBands? toBands;
  final double bandRate;

  /// What AutoMix does to the two tracks along the mix — volume, bass, mids,
  /// highs, filters, echo —, sampled at equal steps from start to end.
  final List<MixStage> outStages;
  final List<MixStage> inStages;

  /// Where the outgoing voice is off, and where it passes to the incoming
  /// one, in fractions of the mix: null if the voices do not meet.
  final double? voiceOff;
  final double? voiceSwap;

  const MixPlanInfo({
    required this.fromId,
    required this.to,
    required this.outStart,
    required this.length,
    required this.inStart,
    required this.inPerOut,
    required this.toWave,
    required this.waveRate,
    required this.fromBands,
    required this.toBands,
    required this.bandRate,
    required this.outStages,
    required this.inStages,
    this.voiceOff,
    this.voiceSwap,
  });

  /// The stage at [u] (0-1) of the mix, between one sample and the next the
  /// nearest.
  static MixStage stageAt(List<MixStage> stages, double u) {
    if (stages.isEmpty) return MixStage.flat;
    final i = (u * (stages.length - 1)).round().clamp(0, stages.length - 1);
    return stages[i];
  }
}

final mixPlanProvider = StateProvider<MixPlanInfo?>((ref) => null);

/// How audible the bass, mids and highs of a track are at a stage of the mix,
/// 0-1: volume, equalizer and filters together. For the bar, which draws
/// them; the real sound is made by mpv's filters.
extension MixStageAudible on MixStage {
  ({double low, double mid, double high}) get audible {
    double lin(double db) => math.pow(10, db / 20).toDouble();
    double cut(double from, double to, double at) =>
        (math.log(at / from) / math.log(to / from)).clamp(0.0, 1.0);
    // The high-pass eats the bass up to 300 Hz; the low-pass the
    // highs from 16 kHz down, and below 2.5 kHz the mids too.
    final hp = highpass <= highpassOff ? 0.0 : cut(highpassOff, 300, highpass);
    final lpHigh = lowpass >= lowpassOpen
        ? 0.0
        : cut(lowpassOpen, 2000, lowpass);
    final lpMid = lowpass >= 2500 ? 0.0 : cut(2500, 300, lowpass);
    return (
      low: (volume * lin(low) * (1 - hp)).clamp(0.0, 1.0),
      mid: (volume * lin(mid) * (1 - lpMid)).clamp(0.0, 1.0),
      high: (volume * lin(high) * (1 - lpHigh)).clamp(0.0, 1.0),
    );
  }
}
