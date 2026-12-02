import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'stream_resolver.dart';

/// Result of a completed preload.
class PreloadedSong {
  final File file;

  /// True when the bytes were already in cache before this call.
  final bool fromCache;

  /// How long the download took (0 when cached).
  final Duration elapsed;

  const PreloadedSong(this.file, this.fromCache, this.elapsed);
}

/// Downloads a WHOLE song to a local file, stitching together Google's
/// distribution windows (each freshly issued URL serves about its first
/// MiB, and a new URL restarts from its own byte zero).
///
/// Files live in two folders, and the difference matters:
///
/// - `songcache/` is the opportunistic stock, filled by prefetching the
///   next song and evicted when it exceeds the cap. It lets the next song
///   start without waiting.
/// - `downloads/` are the songs you chose yourself. They are never evicted
///   and stay available offline.
///
/// Both folders are read before going to the network. Until yesterday they
/// weren't: gigabytes were downloaded that nobody ever reopened.
class SongPreloader {
  final StreamResolver resolver;
  final http.Client _http = http.Client();
  final Map<String, Future<File?>> _inflight = {};

  SongPreloader({required this.resolver});

  Directory? _cache;
  Directory? _downloads;

  Future<Directory> _dir({bool permanent = false}) async {
    final cached = permanent ? _downloads : _cache;
    if (cached != null) return cached;
    final base = await getApplicationSupportDirectory();
    final dir = Directory(
      base.path + (permanent ? '/downloads' : '/songcache'),
    );
    if (!dir.existsSync()) dir.createSync(recursive: true);
    if (permanent) {
      _downloads = dir;
    } else {
      _cache = dir;
    }
    return dir;
  }

  /// Cap of the opportunistic stock.
  ///
  /// It was 2 GB, back when nobody reread those files: a whole library
  /// piled up for nothing. Now that it only serves to prefetch the next
  /// song, half a gig is already plenty — and what you really want to keep
  /// you download, and it ends up in the other folder.
  static const int maxCacheBytes = 512 * 1024 * 1024;

  /// A song's local file, if it exists and is intact.
  ///
  /// Downloads you chose first, then the stock. It's the method the player
  /// calls before turning to the network.
  Future<File?> fileFor(String videoId) async {
    for (final permanent in [true, false]) {
      final dir = await _dir(permanent: permanent);
      final f = File(dir.path + '/' + videoId + '.audio');
      if (_isComplete(f, File(dir.path + '/' + videoId + '.len'))) return f;
    }
    return null;
  }

  /// A file counts only if the `.len` next to it declares its same size:
  /// old versions could leave truncations (~1 MiB, the infamous cut at
  /// 1:04) and they were reused forever.
  bool _isComplete(File audio, File len) {
    if (!audio.existsSync() || !len.existsSync()) return false;
    if (audio.lengthSync() <= 4096) return false;
    return int.tryParse(len.readAsStringSync().trim()) == audio.lengthSync();
  }

  /// The ids of the songs downloaded on purpose.
  Future<Set<String>> downloadedIds() async {
    final dir = await _dir(permanent: true);
    return {
      for (final f in dir.listSync())
        if (f is File && f.path.endsWith('.audio'))
          f.uri.pathSegments.last.replaceAll('.audio', ''),
    };
  }

  /// Deletes a chosen download. The stock is left alone: it evicts
  /// itself.
  Future<void> removeDownload(String videoId) async {
    final dir = await _dir(permanent: true);
    for (final ext in ['.audio', '.len']) {
      final f = File(dir.path + '/' + videoId + ext);
      if (f.existsSync()) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
    }
  }

  /// Total size of the cached audio files.
  Future<int> cacheSizeBytes({bool permanent = false}) async {
    final dir = await _dir(permanent: permanent);
    var total = 0;
    for (final f in dir.listSync()) {
      if (f is File) total += f.lengthSync();
    }
    return total;
  }

  /// Evicts the least recently used songs until the cache fits its budget.
  ///
  /// Nothing ever deleted these files, so a few hundred tracks at 4-10 MB
  /// each quietly grew to gigabytes inside the sandbox container, where the
  /// user would never find them.
  ///
  /// [keepId] is never evicted — that would pull the file out from under the
  /// track currently playing.
  Future<void> prune({int? maxBytes, String? keepId}) async {
    final limit = maxBytes ?? maxCacheBytes;
    try {
      final dir = await _dir();
      final songs = <File>[];
      var total = 0;
      for (final f in dir.listSync()) {
        if (f is File && f.path.endsWith('.audio')) {
          songs.add(f);
          total += f.lengthSync();
        }
      }
      if (total <= limit) return;

      songs.sort(
        (a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()),
      );

      // Drop to 90% of the budget rather than exactly to it, so the next
      // launch does not immediately prune again for the sake of one file.
      final target = (limit * 0.9).round();
      for (final f in songs) {
        if (total <= target) break;
        final id = f.uri.pathSegments.last.replaceAll('.audio', '');
        if (id == keepId || _inflight.containsKey(id)) continue;
        final size = f.lengthSync();
        try {
          f.deleteSync();
          File(dir.path + '/' + id + '.len').deleteSync();
        } catch (_) {
          continue;
        }
        total -= size;
      }
    } catch (_) {
      // Housekeeping is best-effort: never let it break playback.
    }
  }

  /// Returns the cached local file, downloading it when missing.
  /// Returns null when even the first window cannot be fetched.
  Future<PreloadedSong?> ensureDownloaded(
    String videoId, {
    void Function(double progress)? onProgress,

    /// true puts it among the chosen downloads, which are never evicted.
    bool permanent = false,
  }) async {
    final dir = await _dir(permanent: permanent);
    final dest = File(dir.path + '/' + videoId + '.audio');
    final lenFile = File(dir.path + '/' + videoId + '.len');

    // Cache hit ONLY if the file side matches the expected size: old
    // versions could save partial files (~1 MiB = the infamous cut at
    // 1:04) and they were reused forever.
    if (_isComplete(dest, lenFile)) {
      // Mark it as freshly used: prune() evicts by modification time, and
      // without this touch the cache would be FIFO by download date, quietly
      // throwing out the song you replay every day in favour of one you
      // heard once.
      try {
        dest.setLastModifiedSync(DateTime.now());
      } catch (_) {}
      return PreloadedSong(dest, true, Duration.zero);
    }
    // Cache without metadata or corrupted: delete and download again.
    if (dest.existsSync()) {
      try {
        dest.deleteSync();
        if (lenFile.existsSync()) lenFile.deleteSync();
      } catch (_) {}
    }

    final existing = _inflight[videoId];
    if (existing != null) {
      try {
        final f = await existing;
        if (f != null && f.existsSync()) {
          return PreloadedSong(f, false, Duration.zero);
        }
      } catch (_) {}
    }

    // If the song is already in the stock, a chosen download is just a
    // move: downloading it again would be wasted bandwidth.
    if (permanent) {
      final cached = await _dir();
      final from = File(cached.path + '/' + videoId + '.audio');
      final fromLen = File(cached.path + '/' + videoId + '.len');
      if (_isComplete(from, fromLen)) {
        try {
          from.renameSync(dest.path);
          fromLen.renameSync(lenFile.path);
          return PreloadedSong(dest, true, Duration.zero);
        } catch (_) {}
      }
    }

    final task = _download(videoId, dest, onProgress);
    _inflight[videoId] = task;
    try {
      final f = await task;
      if (f == null) return null;
      return PreloadedSong(f, false, Duration.zero);
    } finally {
      _inflight.remove(videoId);
    }
  }

  Future<File?> _download(
    String videoId,
    File dest,
    void Function(double progress)? onProgress,
  ) async {
    final sw = Stopwatch()..start();
    var attempt = 0;
    // HLS first: the segments are immune to the progressive cut at ~1 MiB,
    // so the file in cache is always complete. Fall back to progressive
    // only if HLS isn't offered/downloadable.
    var rs = await resolver.resolve(videoId, attempt: attempt, preferHls: true);
    rs ??= await resolver.resolve(
      videoId,
      attempt: ++attempt,
      preferHls: false,
    );
    if (rs == null) debugPrint('PRELOAD: resolve NULL for ' + videoId);
    if (rs != null && rs.isHls) debugPrint('PRELOAD: HLS only, not handled');
    if (rs == null || rs.isHls) return null;
    debugPrint(
      'PRELOAD start: ' +
          videoId +
          ' via ' +
          rs.clientName +
          ' limited=' +
          rs.limited.toString(),
    );

    final tmp = File(dest.path + '.part');
    final dir = dest.parent;
    final sink = tmp.openWrite();
    var pos = 0; // ABSOLUTE offset in the file: never restart from 0 with a
    // fresh URL, otherwise the beginning would be downloaded again.
    int? total;
    var refreshes = 0;
    const maxChunk = 2097152;
    ResolvedStream cur = rs;

    try {
      while (refreshes <= 8) {
        if (total != null && pos >= total) break;
        final want = (total == null ? maxChunk : total - pos).clamp(
          1,
          maxChunk,
        );

        final res = await _get(cur.url, cur.userAgent, pos, pos + want - 1);
        if (res.total != null && res.total! > 0) total = res.total;

        if (res.body.isEmpty) {
          // Window/URL exhausted: resolve a FRESH URL and retry at the
          // SAME absolute offset. If the new one also refuses the range,
          // the session is limited: clean abort (null), no corrupted
          // files with the beginning duplicated.
          refreshes++;
          attempt++;
          final r2 = await resolver.resolve(
            videoId,
            attempt: attempt,
            preferHls: false,
          );
          if (r2 == null || r2.isHls) {
            if (refreshes >= 3 && pos < 4096) break; // no data: abort
            continue;
          }
          cur = r2;
          continue;
        }

        sink.add(res.body);
        pos += res.body.length;
        final t = total;
        if (t != null && t > 0 && onProgress != null) onProgress(pos / t);
      }
      await sink.flush();
      await sink.close();
    } catch (e) {
      debugPrint('PRELOAD error: ' + e.toString());
      await sink.close().catchError((_) {});
      if (tmp.existsSync()) tmp.deleteSync();
      rethrow;
    }

    // Completeness check: if we know the total and bytes are missing, the
    // file does NOT go in the cache (it would stop halfway during playback).
    if (total != null && pos < total) {
      debugPrint(
        'PRELOAD incomplete: ' +
            pos.toString() +
            '/' +
            total.toString() +
            'B, discarding',
      );
      if (tmp.existsSync()) tmp.deleteSync();
      return null;
    }

    if (pos < 4096) {
      debugPrint('PRELOAD: too little data (' + pos.toString() + 'B), null');
      if (tmp.existsSync()) tmp.deleteSync();
      return null;
    }
    if (tmp.existsSync()) tmp.renameSync(dest.path);
    // NB: path consistent with the read side (<id>.len, NOT .audio.len)
    File(dir.path + '/' + videoId + '.len').writeAsStringSync(pos.toString());
    sw.stop();
    debugPrint(
      'PRELOAD ok: ' +
          videoId +
          ' ' +
          pos.toString() +
          'B in ' +
          sw.elapsed.inSeconds.toString() +
          's (' +
          refreshes.toString() +
          ' finestre)',
    );
    return dest;
  }

  Future<_Range> _get(String url, String ua, int s, int e) async {
    final req = http.Request('GET', Uri.parse(url));
    req.headers['Range'] = 'bytes=' + s.toString() + '-' + e.toString();
    req.headers['User-Agent'] = ua;
    final streamed = await _http.send(req).timeout(const Duration(seconds: 25));
    if (streamed.statusCode != 200 && streamed.statusCode != 206) {
      await streamed.stream.drain<void>().catchError((_) {});
      return _Range.empty();
    }
    int? total;
    final cr = streamed.headers['content-range'];
    if (cr != null) {
      final slash = cr.lastIndexOf('/');
      if (slash >= 0 && slash + 1 < cr.length) {
        total = int.tryParse(cr.substring(slash + 1).trim());
      }
    }
    final body = <int>[];
    var last = DateTime.now().millisecondsSinceEpoch;
    final start0 = last;
    try {
      await for (final chunk in streamed.stream) {
        body.addAll(chunk);
        last = DateTime.now().millisecondsSinceEpoch;
        if (last - start0 > 60000 ||
            DateTime.now().millisecondsSinceEpoch - last > 10000) {
          break;
        }
      }
    } catch (_) {}
    return _Range(body, streamed.contentLength, total);
  }

  /// Best-effort background warmup of the next track in queue.
  void warmup(String videoId) {
    ensureDownloaded(videoId).catchError((_) => null);
  }

  void dispose() => _http.close();
}

class _Range {
  final List<int> body;
  final int? declaredLength;
  final int? total;
  const _Range(this.body, this.declaredLength, this.total);
  static _Range empty() => const _Range(<int>[], null, null);
}
