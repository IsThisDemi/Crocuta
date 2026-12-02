import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../providers.dart';
import 'artwork.dart';
import 'onnx_net.dart';
import 'subject_net.dart';

/// The subject of a cover cut out from the background, for the raised
/// covers: the person in a photo comes out of the blotch (see
/// SubjectLifter.swift and widgets/lifted_subject.dart).
///
/// It's computed once per image and kept on disk: a PNG with just the
/// subject, or a mark that there is no subject (a graphic cover), so it
/// isn't retried.
///
/// On Mac and iPhone the system does it (Vision), on Android Google's ML
/// Kit (SubjectLifter.swift and .kt, behind the same channel). On Windows
/// and Linux our own cutout network, IS-Net, which the build places next to
/// the app (see subject_net.dart): without it, the covers stay flat.
class SubjectLift {
  static const _channel = MethodChannel('crocuta/subject');

  static bool get isSupported =>
      !kIsWeb &&
      (Platform.isMacOS ||
          Platform.isIOS ||
          Platform.isAndroid ||
          _netModel != null);

  /// The network for Windows and Linux, in the app's data folder (the build
  /// copies it, after tool/fetch_models).
  static final String? _netModel = () {
    if (kIsWeb || !(Platform.isWindows || Platform.isLinux)) return null;
    final sep = Platform.pathSeparator;
    final path = [
      File(Platform.resolvedExecutable).parent.path,
      'data',
      'subject.onnx',
    ].join(sep);
    return File(path).existsSync() ? path : null;
  }();

  static _SubjectWorker? _worker;

  static Directory? _dir;

  /// For tests: the silhouettes folder, instead of the app's.
  @visibleForTesting
  static set debugDirectory(Directory dir) => _dir = dir;
  static final Map<String, Future<File?>> _inflight = {};

  /// The subject of [url] (the large version, the same one the cover
  /// shows), or null if there is none.
  static Future<File?> of(String url) {
    if (!isSupported || url.isEmpty) return Future.value(null);
    // The block, not the arrow: with the arrow the callback returned the
    // Future removed from the map — this very one — and whenComplete
    // waited on it: it never finished.
    return _inflight[url] ??= _of(url).whenComplete(() {
      _inflight.remove(url);
    });
  }

  static Future<File?> _of(String url) async {
    final dir = _dir ??= Directory(
      '${(await getApplicationSupportDirectory()).path}/subjects',
    );
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final key = sha1.convert(utf8.encode(url)).toString();
    final png = File('${dir.path}/$key.png');
    final none = File('${dir.path}/$key.none');
    if (png.existsSync()) return png;
    if (none.existsSync()) return null;

    // The same image as the large cover (Thumbnail with hiRes): the
    // subject falls on it pixel for pixel.
    final bytes =
        await _download(hiResArtwork(url) ?? url) ??
        (hiResArtwork(url) == null ? null : await _download(url));
    // In the log a piece of the address is enough to recognize the cover.
    final name = url.length > 48 ? '…${url.substring(url.length - 48)}' : url;
    if (bytes == null) {
      debugPrint('relief: $name not downloaded, will retry');
      return null; // the network: retry next time
    }
    final Uint8List? lifted;
    final clock = Stopwatch()..start();
    try {
      final model = _netModel;
      if (model != null) {
        final (png, reason) = await (_worker ??= _SubjectWorker(
          model,
        )).lift(bytes);
        lifted = png;
        debugPrint(
          png != null
              ? 'relief: $name lifted in ${clock.elapsedMilliseconds} ms'
              : 'relief: $name flat ($reason) in '
                    '${clock.elapsedMilliseconds} ms',
        );
      } else {
        lifted = await _channel.invokeMethod<Uint8List>('lift', bytes);
      }
    } on PlatformException catch (e) {
      // Also ML Kit still downloading its model: retry next time, without
      // marking that the subject isn't there.
      debugPrint('relief: not computed ($e)');
      return null;
    } on MissingPluginException {
      return null;
    } on SubjectNetException catch (e) {
      debugPrint('relief: not computed ($e)');
      return null;
    }
    if (lifted == null) {
      await none.writeAsString('');
      return null;
    }
    await png.writeAsBytes(lifted, flush: true);
    return png;
  }

  static Future<Uint8List?> _download(String url) async {
    try {
      final r = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 15));
      return r.statusCode == 200 ? r.bodyBytes : null;
    } catch (_) {
      return null;
    }
  }
}

/// The Windows and Linux network didn't run (the model doesn't load, memory):
/// like a system error elsewhere, retry next time.
class SubjectNetException implements Exception {
  final String message;

  SubjectNetException(this.message);

  @override
  String toString() => message;
}

/// The isolate of the Windows and Linux network: one cover at a time, while
/// the interface keeps moving. The network loads on the first and is freed
/// after a minute without work: it's hundreds of MB, and it's only needed
/// when new covers arrive.
class _SubjectWorker {
  final Future<SendPort> _port;

  _SubjectWorker(String model) : _port = _start(model);

  static Future<SendPort> _start(String model) async {
    final inbox = ReceivePort();
    await Isolate.spawn(_subjectWorkerMain, (inbox.sendPort, model));
    return await inbox.first as SendPort;
  }

  /// The subject's PNG, or null with the reason it stays flat.
  Future<(Uint8List?, String?)> lift(Uint8List bytes) async {
    final port = await _port;
    final reply = ReceivePort();
    port.send((TransferableTypedData.fromList([bytes]), reply.sendPort));
    final msg = await reply.first;
    reply.close();
    if (msg is String) throw SubjectNetException(msg);
    final (png, reason) = msg as (TransferableTypedData?, String?);
    return (png?.materialize().asUint8List(), reason);
  }
}

void _subjectWorkerMain((SendPort, String) args) {
  final (main, model) = args;
  OnnxSubjectNet? net;
  Timer? idle;
  final inbox = ReceivePort();
  main.send(inbox.sendPort);
  inbox.listen((msg) {
    final (data, reply) = msg as (TransferableTypedData, SendPort);
    idle?.cancel();
    try {
      final current = net ??= OnnxSubjectNet.fromFile(model);
      String? reason;
      final png = liftSubject(
        data.materialize().asUint8List(),
        (input) => current.run(input, subjectNetSize),
        onReject: (r) => reason = r,
      );
      reply.send((
        png == null ? null : TransferableTypedData.fromList([png]),
        reason,
      ));
    } catch (e) {
      reply.send('$e');
    } finally {
      idle = Timer(const Duration(minutes: 1), () {
        net?.release();
        net = null;
      });
    }
  });
}

/// The subject of a cover, when the raised covers are
/// turned on.
final subjectProvider = FutureProvider.autoDispose.family<File?, String>((
  ref,
  url,
) async {
  if (!ref.watch(depthCoverProvider)) return null;
  return SubjectLift.of(url);
});
