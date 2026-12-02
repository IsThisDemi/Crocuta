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

/// Il soggetto di una copertina staccato dallo sfondo, per le copertine in
/// rilievo: la persona di una foto esce dalla macchia (vedi
/// SubjectLifter.swift e widgets/lifted_subject.dart).
///
/// Si calcola una volta per immagine e si tiene su disco: un PNG con il
/// solo soggetto, o un segno che un soggetto non c'e' (una copertina
/// grafica), cosi' non si riprova.
///
/// Su Mac e iPhone lo fa il sistema (Vision), su Android ML Kit di Google
/// (SubjectLifter.swift e .kt, dietro lo stesso canale). Su Windows e
/// Linux una rete di scontorno nostra, IS-Net, che la build mette accanto
/// all'app (vedi subject_net.dart): senza, le copertine restano piatte.
class SubjectLift {
  static const _channel = MethodChannel('crocuta/subject');

  static bool get isSupported =>
      !kIsWeb &&
      (Platform.isMacOS ||
          Platform.isIOS ||
          Platform.isAndroid ||
          _netModel != null);

  /// La rete per Windows e Linux, nella cartella data dell'app (la copia
  /// la build, dopo tool/fetch_models).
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

  /// Per i test: la cartella delle sagome, al posto di quella dell'app.
  @visibleForTesting
  static set debugDirectory(Directory dir) => _dir = dir;
  static final Map<String, Future<File?>> _inflight = {};

  /// Il soggetto di [url] (la versione grande, la stessa che mostra la
  /// copertina), o null se non c'e'.
  static Future<File?> of(String url) {
    if (!isSupported || url.isEmpty) return Future.value(null);
    // Il blocco, non la freccia: con la freccia la callback restituiva il
    // Future tolto dalla mappa — questo stesso — e whenComplete lo
    // aspettava: non finiva mai.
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

    // La stessa immagine della copertina grande (Thumbnail con hiRes): il
    // soggetto ci cade sopra pixel per pixel.
    final bytes =
        await _download(hiResArtwork(url) ?? url) ??
        (hiResArtwork(url) == null ? null : await _download(url));
    // Nel log un pezzo dell'indirizzo basta a riconoscere la copertina.
    final name = url.length > 48 ? '…${url.substring(url.length - 48)}' : url;
    if (bytes == null) {
      debugPrint('rilievo: $name non scaricata, si riprova');
      return null; // la rete: si riprova la prossima volta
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
              ? 'rilievo: $name staccata in ${clock.elapsedMilliseconds} ms'
              : 'rilievo: $name piatta ($reason) in '
                    '${clock.elapsedMilliseconds} ms',
        );
      } else {
        lifted = await _channel.invokeMethod<Uint8List>('lift', bytes);
      }
    } on PlatformException catch (e) {
      // Anche ML Kit che sta ancora scaricando il suo modello: si riprova
      // la prossima volta, senza segnare che il soggetto non c'e'.
      debugPrint('rilievo: non calcolato ($e)');
      return null;
    } on MissingPluginException {
      return null;
    } on SubjectNetException catch (e) {
      debugPrint('rilievo: non calcolato ($e)');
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

/// La rete di Windows e Linux non ha girato (il modello non si carica, la memoria):
/// come un errore del sistema altrove, si riprova la prossima volta.
class SubjectNetException implements Exception {
  final String message;

  SubjectNetException(this.message);

  @override
  String toString() => message;
}

/// L'isolate della rete di Windows e Linux: una copertina alla volta, e la
/// interfaccia intanto si muove. La rete si carica alla prima e si libera
/// dopo un minuto senza lavoro: sono centinaia di MB, e servono solo
/// quando arrivano copertine nuove.
class _SubjectWorker {
  final Future<SendPort> _port;

  _SubjectWorker(String model) : _port = _start(model);

  static Future<SendPort> _start(String model) async {
    final inbox = ReceivePort();
    await Isolate.spawn(_subjectWorkerMain, (inbox.sendPort, model));
    return await inbox.first as SendPort;
  }

  /// Il PNG del soggetto, o null col motivo per cui resta piatta.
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

/// Il soggetto di una copertina, quando le copertine in rilievo sono
/// accese.
final subjectProvider = FutureProvider.autoDispose.family<File?, String>((
  ref,
  url,
) async {
  if (!ref.watch(depthCoverProvider)) return null;
  return SubjectLift.of(url);
});
