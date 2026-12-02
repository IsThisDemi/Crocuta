import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Il log di Crocuta su file, su Windows e Linux.
///
/// Su Mac i messaggi dell'app si leggono dall'uscita del processo; su
/// Windows un'app con la finestra non ha console, e senza questo i
/// messaggi (i mix, il ritaglio delle copertine, gli errori) non finivano
/// da nessuna parte. Qui vanno, con l'ora, in `crocuta.log` nella cartella
/// dei dati dell'app. Oltre i 4 MB il file diventa `crocuta.old.log` e se
/// ne comincia uno nuovo.
class AppLog {
  static RandomAccessFile? _file;

  /// Dov'e' il log, se c'e'.
  static String? path;

  static Future<void> start() async {
    if (kIsWeb || !(Platform.isWindows || Platform.isLinux)) return;
    if (_file != null) return;
    try {
      final dir = await getApplicationSupportDirectory();
      await dir.create(recursive: true);
      final log = File('${dir.path}${Platform.pathSeparator}crocuta.log');
      if (log.existsSync() && log.lengthSync() > 4 * 1024 * 1024) {
        log.renameSync('${dir.path}${Platform.pathSeparator}crocuta.old.log');
      }
      _file = log.openSync(mode: FileMode.append);
      path = log.path;
    } catch (e) {
      debugPrint('log: niente file ($e)');
      return;
    }
    _write('--- Crocuta avviata (${Platform.operatingSystemVersion})');

    final print = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) _write(message);
      print(message, wrapWidth: wrapWidth);
    };
    final flutterError = FlutterError.onError;
    FlutterError.onError = (details) {
      _write('ERRORE ${details.exceptionAsString()}\n${details.stack}');
      flutterError?.call(details);
    };
    final platformError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      _write('ERRORE $error\n$stack');
      return platformError?.call(error, stack) ?? false;
    };
  }

  static void _write(String message) {
    final f = _file;
    if (f == null) return;
    try {
      f.writeStringSync('${DateTime.now().toIso8601String()} $message\n');
    } catch (_) {}
  }
}
