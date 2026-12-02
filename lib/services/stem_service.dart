import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:path_provider/path_provider.dart';

import 'automix.dart';
import 'heavy_work.dart';
import 'onnx_net.dart';
import 'stem_mix.dart';
import 'stem_separator.dart';
import 'vocal_pause.dart';

/// The separation model, in the app's resources.
const stemModelAsset = 'assets/models/voc_ft.onnx';

/// Prepares the outgoing track's section for a mix with separated vocals
/// and backing.
///
/// Only the section that is needed, not the whole track: as in kumone,
/// separating thirty seconds costs about ten seconds on the Mac, and the
/// whole track is there to do it in. The result is not kept: every
/// transition is redone from scratch, like AutoMix's other choices.
class StemService {
  final Future<File?> Function(String audioId) fileFor;

  StemService({required this.fileFor});

  /// The outgoing section's file for [plan], or null if it fails.
  ///
  /// With the file comes the plan as the separated vocals left it: if the
  /// vocals' switch-off fell mid-phrase, moved to the nearest pause (see
  /// placeVocalHandover), and the log line that says so. The section is
  /// already computed with the new plan; the incoming section must be
  /// requested with that one.
  Future<({File file, BeatMixPlan plan, String note})?> renderOutgoing(
    String audioId,
    BeatMixPlan plan,
  ) => _render(audioId, plan, incoming: false);

  /// The incoming section's file for the vocal handover of [plan].
  Future<File?> renderIncoming(String audioId, BeatMixPlan plan) async =>
      (await _render(audioId, plan, incoming: true))?.file;

  /// The backing of the whole track, without vocals, for karaoke: a wav in
  /// the temporary folder, as long as the track.
  ///
  /// In a separate isolate, like the mix, but launched by hand: so it can
  /// report how far along it is with [onProgress]. A whole track takes tens
  /// of seconds, and waiting without knowing how long reads like a freeze.
  Future<File?> renderInstrumental(
    String audioId, {
    void Function(double progress)? onProgress,
  }) => heavyWork(() => _instrumental(audioId, onProgress));

  Future<File?> _instrumental(
    String audioId,
    void Function(double progress)? onProgress,
  ) async {
    final samples = await _decode(audioId, 0, null);
    if (samples == null) return null;
    final model = await rootBundle.load(stemModelAsset);
    final port = ReceivePort();
    final errors = ReceivePort();
    await Isolate.spawn(_instrumentalWorker, (
      port.sendPort,
      TransferableTypedData.fromList([
        model.buffer.asUint8List(model.offsetInBytes, model.lengthInBytes),
      ]),
      TransferableTypedData.fromList([samples.$1]),
      TransferableTypedData.fromList([samples.$2]),
    ), onError: errors.sendPort);
    final done = Completer<TransferableTypedData?>();
    final sub = port.listen((msg) {
      if (msg is double) {
        onProgress?.call(msg);
      } else if (msg is TransferableTypedData && !done.isCompleted) {
        done.complete(msg);
      }
    });
    final errSub = errors.listen((e) {
      if (!done.isCompleted) done.complete(null);
    });
    final sw = Stopwatch()..start();
    final wav = await done.future;
    await sub.cancel();
    await errSub.cancel();
    port.close();
    errors.close();
    if (wav == null) return null;
    debugPrint(
      'karaoke: backing of $audioId separated in ${sw.elapsedMilliseconds} ms',
    );
    final tmp = await getTemporaryDirectory();
    final file = File('${tmp.path}/karaoke_$audioId.wav');
    await file.writeAsBytes(wav.materialize().asUint8List());
    return file;
  }

  /// The outgoing track's section for the hard cut, with the exit echo.
  ///
  /// No separation: only decoding and a computed echo, ready in a fraction
  /// of a second.
  Future<File?> renderEchoOut(String audioId, BeatMixPlan plan) async {
    final beat = plan.echoBeat;
    if (beat == null) return null;
    final drop = plan.length * cutDrop;
    final samples = await _decode(audioId, plan.outStart, plan.outStart + drop);
    if (samples == null) return null;
    final sw = Stopwatch()..start();
    final wav = await compute(_echoOut, (
      samples.$1,
      samples.$2,
      drop,
      beat,
      plan.length,
    ));
    debugPrint('echo: ready in ${sw.elapsedMilliseconds} ms');
    final tmp = await getTemporaryDirectory();
    final file = File(
      '${tmp.path}/echo_${audioId}_${DateTime.now().millisecondsSinceEpoch}.wav',
    );
    await file.writeAsBytes(wav);
    return file;
  }

  Future<({File file, BeatMixPlan plan, String note})?> _render(
    String audioId,
    BeatMixPlan plan, {
    required bool incoming,
  }) async {
    final window = incoming ? incomingWindow(plan) : outgoingWindow(plan);
    final samples = await _decode(audioId, window.start, window.end);
    if (samples == null) return null;
    final model = await rootBundle.load(stemModelAsset);
    final modelBytes = TransferableTypedData.fromList([
      model.buffer.asUint8List(model.offsetInBytes, model.lengthInBytes),
    ]);
    final left = TransferableTypedData.fromList([samples.$1]);
    final right = TransferableTypedData.fromList([samples.$2]);
    final sw = Stopwatch()..start();
    // Top-level and with transferable data: a closure here would carry the
    // service along, which cannot be sent to another isolate.
    final (wav, placed, note) = await heavyWork(
      () => Isolate.run(
        () => _separateAndRender(modelBytes, left, right, plan, incoming),
      ),
    );
    debugPrint(
      'stem: ${incoming ? 'incoming' : 'outgoing'} '
      '${(window.end - window.start).toStringAsFixed(1)} s separated '
      'in ${sw.elapsedMilliseconds} ms',
    );
    final tmp = await getTemporaryDirectory();
    final file = File(
      '${tmp.path}/stem_${incoming ? 'in' : 'out'}_${audioId}_'
      '${DateTime.now().millisecondsSinceEpoch}.wav',
    );
    await file.writeAsBytes(wav.materialize().asUint8List());
    return (file: file, plan: placed, note: note);
  }

  /// The section [start, end) of the track, stereo float at [stemRate].
  ///
  /// With the same hidden reader as the beat analysis, which writes to a
  /// file instead of playing. The seek is sample-accurate (hr-seek): the
  /// section must match what the player is playing, or the player swap at
  /// the start of the mix would be heard.
  Future<(Float32List, Float32List)?> _decode(
    String audioId,
    double start,
    double? end,
  ) async {
    final file = await fileFor(audioId);
    if (file == null) return null;
    final tmp = await getTemporaryDirectory();
    final pcm = File('${tmp.path}/stem_$audioId.pcm');
    final player = mk.Player();
    try {
      final native = player.platform;
      if (native is! mk.NativePlayer) return null;
      final done = Completer<void>();
      final sub = player.stream.completed.listen((c) {
        if (c && !done.isCompleted) done.complete();
      });
      await native.setProperty('ao', 'pcm');
      await native.setProperty('ao-pcm-file', pcm.path);
      await native.setProperty('ao-pcm-waveheader', 'no');
      await native.setProperty('hr-seek', 'yes');
      await native.setProperty('start', start.toStringAsFixed(4));
      if (end != null) {
        await native.setProperty('end', end.toStringAsFixed(4));
      }
      await native.setProperty(
        'af',
        'lavfi=[aresample=$stemRate,'
            'aformat=sample_fmts=flt:channel_layouts=stereo]',
      );
      await player.open(mk.Media(file.path));
      // A whole track decodes in a few seconds, a section in less than one:
      // the margin is for the slower phones.
      await done.future.timeout(Duration(seconds: end == null ? 120 : 30));
      await sub.cancel();
    } finally {
      await player.dispose();
    }
    if (!pcm.existsSync()) return null;
    final bytes = await pcm.readAsBytes();
    try {
      pcm.deleteSync();
    } catch (_) {}
    // sublistView counts in elements of the source, that is bytes: up to
    // the last whole frame, eight bytes for two float channels.
    final all = Float32List.sublistView(bytes, 0, bytes.length ~/ 8 * 8);
    final n = all.length ~/ 2;
    final l = Float32List(n), r = Float32List(n);
    for (var i = 0; i < n; i++) {
      l[i] = all[2 * i];
      r[i] = all[2 * i + 1];
    }
    return (l, r);
  }
}

/// In the isolate: separates, and for the outgoing track measures the
/// vocals and moves their switch-off to the nearest pause before computing
/// the section (the vocals alone exist only here, and the section must be
/// computed with the right plan). The plan comes back, with the log line;
/// for the incoming track it comes back as it was.
(TransferableTypedData, BeatMixPlan, String) _separateAndRender(
  TransferableTypedData model,
  TransferableTypedData left,
  TransferableTypedData right,
  BeatMixPlan plan,
  bool incoming,
) {
  final net = OnnxSpectrogramNet.fromBytes(model.materialize().asUint8List());
  try {
    final stems = StemSeparator(net).separate(
      left.materialize().asFloat32List(),
      right.materialize().asFloat32List(),
    );
    var placed = plan;
    var note = '';
    if (!incoming) {
      // The separated section starts at outgoingWindow(plan).start, which
      // with the echo loop may lie before the mix: the mix's vocals start
      // at outStart, as renderOutgoing reads it.
      final env = vocalEnvelope(
        stems.vocalsL,
        stems.vocalsR,
        from: plan.outStart - outgoingWindow(plan).start,
        length: plan.length,
        rate: stemRate,
      );
      (plan: placed, note: note) = placeVocalHandover(plan, env);
    }
    return (
      TransferableTypedData.fromList([
        wavFloat32(
          incoming
              ? renderIncoming(stems, placed)
              : renderOutgoing(stems, placed),
        ),
      ]),
      placed,
      note,
    );
  } finally {
    net.release();
  }
}

/// The karaoke job, in the isolate: separates the whole track and sends
/// back the progress, then the wav of the backing alone.
void _instrumentalWorker(
  (
    SendPort,
    TransferableTypedData,
    TransferableTypedData,
    TransferableTypedData,
  )
  args,
) {
  final (port, model, left, right) = args;
  final net = OnnxSpectrogramNet.fromBytes(model.materialize().asUint8List());
  try {
    var last = -1.0;
    final stems = StemSeparator(net).separate(
      left.materialize().asFloat32List(),
      right.materialize().asFloat32List(),
      onBlock: (p) {
        // One message every two percentage points: more is not visible.
        if (p - last < 0.02 && p < 1) return;
        last = p;
        port.send(p);
      },
    );
    final n = stems.baseL.length;
    final interleaved = Float32List(n * 2);
    for (var i = 0; i < n; i++) {
      interleaved[2 * i] = stems.baseL[i];
      interleaved[2 * i + 1] = stems.baseR[i];
    }
    port.send(TransferableTypedData.fromList([wavFloat32(interleaved)]));
  } finally {
    net.release();
  }
}

Uint8List _echoOut((Float32List, Float32List, double, double, double) a) {
  final (l, r, drop, beat, length) = a;
  return wavFloat32(
    renderEchoOut(l, r, drop: drop, beat: beat, length: length),
  );
}
