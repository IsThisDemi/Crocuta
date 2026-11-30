import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../providers.dart';
import 'artwork.dart';

/// Il soggetto di una copertina staccato dallo sfondo, per le copertine in
/// rilievo: la persona di una foto esce dalla macchia (vedi
/// SubjectLifter.swift e widgets/lifted_subject.dart).
///
/// Si calcola una volta per immagine e si tiene su disco: un PNG con il
/// solo soggetto, o un segno che un soggetto non c'e' (una copertina
/// grafica), cosi' non si riprova. Solo su Mac e iPhone, dove lo fa il
/// sistema sul chip neurale.
class SubjectLift {
  static const _channel = MethodChannel('crocuta/subject');

  static bool get isSupported =>
      !kIsWeb && (Platform.isMacOS || Platform.isIOS);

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
    if (bytes == null) return null; // la rete: si riprova la prossima volta
    final Uint8List? lifted;
    try {
      lifted = await _channel.invokeMethod<Uint8List>('lift', bytes);
    } on PlatformException catch (e) {
      debugPrint('rilievo: non calcolato ($e)');
      return null;
    } on MissingPluginException {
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

/// Il soggetto di una copertina, quando le copertine in rilievo sono
/// accese.
final subjectProvider = FutureProvider.autoDispose.family<File?, String>((
  ref,
  url,
) async {
  if (!ref.watch(depthCoverProvider)) return null;
  return SubjectLift.of(url);
});
