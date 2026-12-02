import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Crocuta's log on file, on Windows and Linux.
///
/// On Mac the app's messages are read from the process output; on
/// Windows an app with a window has no console, and without this the
/// messages (the mixes, the cover cropping, the errors) went nowhere.
/// Here they go, with the time, to `crocuta.log` in the app's data folder.
/// Past 4 MB the file becomes `crocuta.old.log` and a new one is started.
class AppLog {
  static RandomAccessFile? _file;

  /// Where the log is, if there is one.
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
      debugPrint('log: no file ($e)');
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
