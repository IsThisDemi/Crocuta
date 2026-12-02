import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/track.dart';
import '../providers.dart';
import 'automix.dart';
import 'beat_analysis.dart';

/// How you want a transition between two tracks, decided by hand in the
/// mix editor (widgets/mix_editor.dart). Every null field is left to
/// AutoMix: you can choose only the style, or only where the second track
/// enters, and it computes the rest as always.
///
/// The choice applies to the pair, "this track and then that one",
/// wherever it is met: in a playlist, in the queue, on the radio. It syncs
/// with the other devices (sync_service.dart).
@immutable
class MixChoice {
  /// The style. [MixKind.quick] is not chosen: it is the short blend, and
  /// the bars decide it.
  final MixKind? kind;

  /// How many bars it lasts, 2-32.
  final int? bars;

  /// Where the ending track exits, in its own seconds: on a bar.
  final double? outStart;

  /// Where the arriving track starts, in its own seconds: on a bar.
  final double? inStart;

  const MixChoice({this.kind, this.bars, this.outStart, this.inStart});

  static const auto = MixChoice();

  bool get isAuto =>
      kind == null && bars == null && outStart == null && inStart == null;

  /// Whether the style is one of those without shared beats.
  bool get unmatched => kind == MixKind.cut || kind == MixKind.fade;

  MixChoice copyWith({
    MixKind? Function()? kind,
    int? Function()? bars,
    double? Function()? outStart,
    double? Function()? inStart,
  }) => MixChoice(
    kind: kind == null ? this.kind : kind(),
    bars: bars == null ? this.bars : bars(),
    outStart: outStart == null ? this.outStart : outStart(),
    inStart: inStart == null ? this.inStart : inStart(),
  );

  Map<String, dynamic> toJson() => {
    if (kind != null) 'k': kind!.name,
    if (bars != null) 'b': bars,
    if (outStart != null) 'o': double.parse(outStart!.toStringAsFixed(3)),
    if (inStart != null) 'i': double.parse(inStart!.toStringAsFixed(3)),
  };

  factory MixChoice.fromJson(Map json) => MixChoice(
    kind: switch (json['k']) {
      final String name => MixKind.values.asNameMap()[name],
      _ => null,
    },
    bars: (json['b'] as num?)?.toInt(),
    outStart: (json['o'] as num?)?.toDouble(),
    inStart: (json['i'] as num?)?.toDouble(),
  );

  @override
  bool operator ==(Object other) =>
      other is MixChoice &&
      other.kind == kind &&
      other.bars == bars &&
      other.outStart == outStart &&
      other.inStart == inStart;

  @override
  int get hashCode => Object.hash(kind, bars, outStart, inStart);

  @override
  String toString() => isAuto ? 'auto' : 'MixChoice(${toJson()})';
}

/// Everything the mix editor needs about "[out] then [incoming]": both
/// analyses, the waveforms, where the vocals are, and a way to plan the
/// transition for any choice, the same way the player will.
@immutable
class MixPair {
  final Track out;
  final Track incoming;

  /// The outgoing track's grid as the mix uses it: the one of its ending.
  final BeatGrid outGrid;
  final BeatGrid inGrid;

  /// The waves of the two tracks, [waveformRate] values per second, 0-1
  /// (see waveform.dart): empty if the analysis has no features.
  final List<double> outWave;
  final List<double> inWave;

  /// Where the outgoing track stops singing and the incoming one starts,
  /// from the synced lyrics, in seconds.
  final double? outVocalsEnd;
  final double? inVocalsStart;

  /// Where each line of the outgoing track's lyrics starts.
  final List<double> outLines;

  const MixPair({
    required this.out,
    required this.incoming,
    required this.outGrid,
    required this.inGrid,
    this.outWave = const [],
    this.inWave = const [],
    this.outVocalsEnd,
    this.inVocalsStart,
    this.outLines = const [],
  });

  /// Two tracks of the same album follow each other without a mix, unless
  /// a transition was set by hand.
  bool get sameAlbum => out.albumId != null && out.albumId == incoming.albumId;

  /// The transition for [choice]: [MixChoice.auto] gives AutoMix's own.
  BeatMixPlan? plan(MixChoice choice) => planBeatMix(
    out: outGrid,
    incoming: inGrid,
    vocalsEnd: outVocalsEnd,
    inVocalsStart: inVocalsStart,
    outLines: outLines,
    stems: true,
    choice: choice,
  );
}

/// A pair's key: "outgoing>incoming", with the tracks' ids.
String mixPairKey(String outId, String inId) => '$outId>$inId';

/// A style's name, as the listener sees it.
String mixKindLabel(MixKind kind) => switch (kind) {
  MixKind.blend || MixKind.quick => 'Blend',
  MixKind.rolling => 'Long Blend',
  MixKind.dropSwap => 'Drop Swap',
  MixKind.filterBuild => 'Rise',
  MixKind.echo => 'Echo Out',
  MixKind.cut => 'Filter Cut',
  MixKind.fade => 'Fade',
};

/// A line on what it does, for the editor.
String mixKindHint(MixKind kind) => switch (kind) {
  MixKind.blend ||
  MixKind.quick => 'Beats locked, the bass changes hands halfway',
  MixKind.rolling => 'A slow blend over a calm outro, up to 32 bars',
  MixKind.dropSwap =>
    "The next song's intro rides in, everything swaps on its drop",
  MixKind.filterBuild => 'A filter sweeps up with an echo, then the drop',
  MixKind.echo => 'The last beat echoes out as the next song starts',
  MixKind.cut => 'A filtered cut with an echo tail, no beatmatching',
  MixKind.fade => 'A plain crossfade, no beatmatching',
};

/// The styles that can be chosen, in the editor's order.
const mixKindChoices = [
  MixKind.blend,
  MixKind.rolling,
  MixKind.dropSwap,
  MixKind.filterBuild,
  MixKind.echo,
  MixKind.cut,
  MixKind.fade,
];

/// The transitions set by hand, by pair key. The player reads it when it
/// plans the next mix; the editor writes it.
final mixChoicesProvider =
    NotifierProvider<MixChoicesController, Map<String, MixChoice>>(
      MixChoicesController.new,
    );

class MixChoicesController extends Notifier<Map<String, MixChoice>> {
  @override
  Map<String, MixChoice> build() => {
    for (final e in ref.read(storageServiceProvider).mixChoices.entries)
      if (MixChoice.fromJson(e.value) case final c when !c.isAuto) e.key: c,
  };

  /// The choice for a pair, Auto if there's none.
  MixChoice of(String outId, String inId) =>
      state[mixPairKey(outId, inId)] ?? MixChoice.auto;

  Future<void> set(String outId, String inId, MixChoice choice) async {
    final key = mixPairKey(outId, inId);
    if ((state[key] ?? MixChoice.auto) == choice) return;
    state = {...state}..remove(key);
    if (!choice.isAuto) state = {...state, key: choice};
    await ref.read(storageServiceProvider).putMixChoice(key, {
      ...choice.toJson(),
      't': DateTime.now().millisecondsSinceEpoch,
    });
  }

  /// Back to Auto, for one pair.
  Future<void> reset(String outId, String inId) =>
      set(outId, inId, MixChoice.auto);

  /// Back to Auto for every pair in [tracks], in order: "reset all" in a
  /// playlist or in the queue.
  Future<void> resetAll(List<String> ids) async {
    for (var i = 0; i + 1 < ids.length; i++) {
      await reset(ids[i], ids[i + 1]);
    }
  }
}
