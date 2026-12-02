import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:media_kit/media_kit.dart' as mk;
import 'package:path_provider/path_provider.dart';

import 'beat_analysis.dart';
import 'beat_net.dart';
import 'heavy_work.dart';
import 'key_analysis.dart';
import 'onnx_net.dart';
import 'storage_service.dart';

/// The beat model, downloaded by tool/fetch_models.sh.
const beatModelAsset = 'assets/models/beat_this.onnx';

/// Analyzes tracks for AutoMix: real tempo, beats, start and end.
///
/// The audio is decoded with a hidden mpv player that writes to a file
/// instead of playing (`ao=pcm`), mono at 22 kHz. Beats and bars are found
/// by Beat This! (see beat_net.dart), in an isolate that keeps the model
/// loaded between tracks: loading it costs more than using it. The start
/// and end of the music, the loudness and the key stay what they always
/// were, computed on half the samples.
///
/// Only tracks already on disk: the next one is already downloaded by the
/// preloader, and analyzing a stream would mean downloading it twice.
class TrackAnalyzer {
  final StorageService storage;
  final Future<File?> Function(String audioId) fileFor;

  TrackAnalyzer({required this.storage, required this.fileFor});

  final Map<String, BeatGrid> _grids = {};
  final Map<String, Future<BeatGrid?>> _inflight = {};

  /// A queue: one analysis at a time, even if two ask for it.
  Future<void> _queue = Future.value();

  /// The grid already known, without doing anything.
  ///
  /// [minVersion] says how recent it must be. The mix wants the latest,
  /// with the phrase features; for reordering, tempo and key are enough,
  /// and they're there since version 3, and redoing the analysis of a whole
  /// playlist to reorder it would cost minutes.
  BeatGrid? known(String audioId, {int minVersion = beatGridVersion}) {
    final mem = _grids[audioId];
    if (mem != null && mem.version >= minVersion) return mem;
    final json = storage.beatGridJson(audioId);
    // Earlier analyses didn't have the beat network, or the phrase
    // features: they get redone, they cost a couple of seconds per track,
    // in the background.
    if (json == null || (json['v'] as num? ?? 1) < minVersion) return null;
    return _grids[audioId] = BeatGrid.fromJson(json);
  }

  /// The grid of [audioId], analyzing it if needed and if it's on disk.
  Future<BeatGrid?> gridFor(
    String audioId, {
    int minVersion = beatGridVersion,
  }) {
    final hit = known(audioId, minVersion: minVersion);
    if (hit != null) return Future.value(hit);
    return _inflight[audioId] ??= _enqueue(audioId).whenComplete(() {
      _inflight.remove(audioId);
    });
  }

  Future<BeatGrid?> _enqueue(String audioId) {
    final c = Completer<BeatGrid?>();
    _queue = _queue.then((_) async {
      try {
        c.complete(await _analyze(audioId));
      } catch (e) {
        debugPrint('analysis of $audioId failed: $e');
        c.complete(null);
      }
    });
    return c.future;
  }

  Future<BeatGrid?> _analyze(String audioId) async {
    final file = await fileFor(audioId);
    if (file == null) return null;
    final tmp = await getTemporaryDirectory();
    final pcm = File('${tmp.path}/analysis_$audioId.pcm');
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
      await native.setProperty(
        'af',
        'lavfi=[aresample=$beatNetRate,'
            'aformat=sample_fmts=s16:channel_layouts=mono]',
      );
      await player.open(mk.Media(file.path));
      await done.future.timeout(const Duration(seconds: 30));
      await sub.cancel();
    } finally {
      await player.dispose();
    }
    if (!pcm.existsSync()) return null;
    final bytes = await pcm.readAsBytes();
    try {
      pcm.deleteSync();
    } catch (_) {}
    final samples = Int16List.sublistView(bytes, 0, bytes.length ~/ 2 * 2);
    final sw = Stopwatch()..start();
    final grid = await heavyWork(
      () => (_worker ??= _BeatWorker.start()).analyze(samples),
    );
    debugPrint(
      'beats: $audioId in ${sw.elapsedMilliseconds} ms, '
      '${grid.bpm.toStringAsFixed(1)} BPM confidence '
      '${grid.confidence.toStringAsFixed(2)}, ending '
      '${grid.ending?.bpm.toStringAsFixed(1)} BPM confidence '
      '${grid.ending?.confidence.toStringAsFixed(2)}',
    );
    // The envelope in a file of its own, the grid without it in the store:
    // see BeatGrid.envelope.
    final json = grid.toJson();
    final env = json.remove('env');
    if (env is String) {
      try {
        final f = await _envelopeFile(audioId);
        await f.writeAsString(env);
      } catch (e) {
        debugPrint('envelope of $audioId not saved: $e');
      }
    }
    final kept = BeatGrid.fromJson(json);
    _grids[audioId] = kept;
    await storage.saveBeatGrid(audioId, json);
    return kept;
  }

  Directory? _envelopeDir;

  Future<File> _envelopeFile(String audioId) async {
    final dir = _envelopeDir ??= Directory(
      '${(await getApplicationSupportDirectory()).path}/envelopes',
    );
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return File('${dir.path}/$audioId.env');
  }

  /// The envelope of [audioId] for the blobs (see [BeatGrid.envelope]), if
  /// the track was analyzed with version 5 or later.
  Future<List<double>?> envelopeFor(String audioId) async {
    try {
      final f = await _envelopeFile(audioId);
      if (!f.existsSync()) return null;
      return decodeFeatures(await f.readAsString());
    } catch (_) {
      return null;
    }
  }

  _BeatWorker? _worker;
}

/// The beats isolate: the model is loaded once, at the first analysis, and
/// stays ready for the following ones.
class _BeatWorker {
  final Future<SendPort> _port;

  _BeatWorker._(this._port);

  static _BeatWorker start() {
    final ready = Completer<SendPort>();
    () async {
      final model = await rootBundle.load(beatModelAsset);
      final inbox = ReceivePort();
      await Isolate.spawn(_beatWorkerMain, (
        inbox.sendPort,
        TransferableTypedData.fromList([
          model.buffer.asUint8List(model.offsetInBytes, model.lengthInBytes),
        ]),
      ));
      ready.complete(await inbox.first as SendPort);
    }().catchError((Object e) {
      if (!ready.isCompleted) ready.completeError(e);
    });
    return _BeatWorker._(ready.future);
  }

  Future<BeatGrid> analyze(Int16List samples) async {
    final port = await _port;
    final reply = ReceivePort();
    port.send((TransferableTypedData.fromList([samples]), reply.sendPort));
    final msg = await reply.first;
    reply.close();
    if (msg is String) throw Exception(msg);
    return BeatGrid.fromJson((msg as Map).cast<String, dynamic>());
  }
}

void _beatWorkerMain((SendPort, TransferableTypedData) args) {
  final (main, model) = args;
  final bytes = model.materialize().asUint8List();
  // On Mac and Windows the model stays loaded, with thirty-second chunks.
  // On iPhone fifteen-second chunks, on the CPU, and the model is released
  // after each track: the memory ONNX Runtime keeps for its computations
  // doesn't go back to the system while the session lives, and iOS killed
  // the app.
  final phone = Platform.isIOS || Platform.isAndroid;
  OnnxBeatNet open() => phone
      ? OnnxBeatNet.fromBytes(bytes, frames: beatNetChunkSmall, coreml: false)
      : OnnxBeatNet.fromBytes(bytes);
  final kept = phone ? null : open();
  final inbox = ReceivePort();
  main.send(inbox.sendPort);
  inbox.listen((msg) {
    final (data, reply) = msg as (TransferableTypedData, SendPort);
    final net = kept ?? open();
    try {
      final pcm = data.materialize().asInt16List();
      reply.send(analyzeTrack(pcm, net).toJson());
    } catch (e) {
      reply.send('$e');
    } finally {
      if (kept == null) net.release();
    }
  });
}

/// A whole track, from mono samples at [beatNetRate].
///
/// The network finds beats and downbeats; from those, a grid for the start
/// and one for the ending, each over its own minute and a quarter. The
/// rest (where the music starts and ends, the loudness, the key) is done
/// by the usual analysis on half the samples. A grid the network can't
/// make stays the classic one, with zero confidence: the mix is done
/// without shared beats.
@visibleForTesting
BeatGrid analyzeTrack(Int16List pcm, BeatLogitsNet net) {
  final half = Int16List(pcm.length ~/ 2);
  for (var i = 0; i < half.length; i++) {
    half[i] = (pcm[2 * i] + pcm[2 * i + 1]) ~/ 2;
  }
  final base = analyzeBeats(half).withKey(estimateKey(half, analysisRate));
  final mono = Float32List(pcm.length);
  for (var i = 0; i < pcm.length; i++) {
    mono[i] = pcm[i] / 32768;
  }
  final found = trackBeats(mono, net);
  const window = 75.0;
  final head = fitGrid(
    found.beats,
    found.downbeats,
    from: base.musicStart,
    to: base.musicStart + window,
  );
  final tail = fitGrid(
    found.beats,
    found.downbeats,
    from: base.musicEnd - window,
    to: base.musicEnd,
  );
  return BeatGrid(
    bpm: head?.bpm ?? base.bpm,
    firstBeat: head?.firstBeat ?? base.firstBeat,
    downbeat: head?.downbeat ?? base.downbeat,
    musicStart: base.musicStart,
    musicEnd: base.musicEnd,
    confidence: head?.confidence ?? 0,
    energy: base.energy,
    features: base.features,
    envelope: base.envelope,
    key: base.key,
    ending: (
      bpm: tail?.bpm ?? base.bpm,
      firstBeat: tail?.firstBeat ?? base.firstBeat,
      downbeat: tail?.downbeat ?? base.downbeat,
      confidence: tail?.confidence ?? 0,
    ),
    version: beatGridVersion,
  );
}
