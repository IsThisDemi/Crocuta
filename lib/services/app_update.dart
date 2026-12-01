import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Gli aggiornamenti di Crocuta, che non sta su nessuno store: le versioni
/// escono come release su GitHub, e l'app guarda li' se ce n'e' una piu'
/// nuova della sua.
///
/// La richiesta e' anonima e non porta niente di chi la fa: solo "qual e'
/// l'ultima release". Su Android l'app scarica anche l'APK, ne controlla
/// l'impronta con SHA256SUMS.txt della release e lo passa all'installatore
/// (AppUpdater.kt); altrove apre la pagina della release.
const updateRepo = 'IsThisDemi/Crocuta';

/// Una release pubblicata.
@immutable
class AppRelease {
  /// Senza la "v" del tag: `1.5.0`.
  final String version;
  final String pageUrl;
  final String notes;

  /// Nome del file -> indirizzo per scaricarlo.
  final Map<String, String> assets;

  const AppRelease({
    required this.version,
    required this.pageUrl,
    required this.notes,
    required this.assets,
  });

  static AppRelease? fromJson(Map<String, dynamic> json) {
    final tag = json['tag_name'] as String?;
    final page = json['html_url'] as String?;
    if (tag == null || page == null) return null;
    if (json['draft'] == true || json['prerelease'] == true) return null;
    return AppRelease(
      version: tag.startsWith('v') ? tag.substring(1) : tag,
      pageUrl: page,
      notes: json['body'] as String? ?? '',
      assets: {
        for (final a in (json['assets'] as List? ?? const []).cast<Map>())
          if (a['name'] is String && a['browser_download_url'] is String)
            a['name'] as String: a['browser_download_url'] as String,
      },
    );
  }

  /// L'APK per Android, se la release ce l'ha.
  String? get androidApk =>
      assets.keys.where((n) => n.endsWith('-android-arm64.apk')).firstOrNull;

  /// Le novita' in breve: i titoli in grassetto delle note (`**3D
  /// covers**`), come le scrive la release. Al massimo [max].
  List<String> highlights({int max = 4}) => [
    for (final raw in const LineSplitter().convert(notes))
      if (RegExp(r'^\*\*(.+)\*\*$').firstMatch(raw.trim()) case final m?)
        m.group(1)!.trim(),
  ].take(max).toList();

  /// Le prime righe delle note, senza markdown: per l'avviso, quando non
  /// ci sono titoli.
  String get summary {
    final lines = [
      for (final raw in const LineSplitter().convert(notes))
        raw
            .replaceAll(RegExp(r'^#+\s*'), '')
            .replaceAll(RegExp(r'^[-*]\s+'), '')
            .replaceAll('**', '')
            .replaceAllMapped(
              RegExp(r'\[([^\]]*)\]\([^)]*\)'),
              (m) => m.group(1)!,
            )
            .trim(),
    ].where((l) => l.isNotEmpty && !l.startsWith('Crocuta $version')).toList();
    final text = lines.take(4).join('\n');
    return text.length > 280 ? '${text.substring(0, 279)}…' : text;
  }
}

/// Le parti numeriche di una versione: `1.4.0+6` -> [1, 4, 0].
@visibleForTesting
List<int> versionParts(String v) {
  final core = (v.startsWith('v') ? v.substring(1) : v).split(RegExp(r'[+-]'));
  return [
    for (final p in core.first.split('.'))
      int.tryParse(RegExp(r'^\d+').stringMatch(p) ?? '') ?? 0,
  ];
}

/// Se [latest] e' piu' nuova di [current].
bool isNewerVersion(String latest, String current) {
  final a = versionParts(latest), b = versionParts(current);
  for (var i = 0; i < a.length || i < b.length; i++) {
    final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

/// L'impronta di [file] in un SHA256SUMS (`<hash>  <nome>` per riga).
@visibleForTesting
String? checksumFor(String sums, String file) {
  for (final line in const LineSplitter().convert(sums)) {
    final m = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+)$').firstMatch(line.trim());
    if (m != null && m.group(2)!.trim() == file) {
      return m.group(1)!.toLowerCase();
    }
  }
  return null;
}

class AppUpdateService {
  final http.Client _http;

  AppUpdateService([http.Client? client]) : _http = client ?? http.Client();

  static const _channel = MethodChannel('crocuta/update');

  /// L'ultima release, o null se la rete non risponde.
  Future<AppRelease?> latest() async {
    try {
      final res = await _http
          .get(
            Uri.https('api.github.com', '/repos/$updateRepo/releases/latest'),
            headers: {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'Crocuta',
            },
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;
      return AppRelease.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
    } catch (e) {
      debugPrint('aggiornamenti: niente ($e)');
      return null;
    }
  }

  /// Scarica l'APK di [release] e lo passa all'installatore di Android.
  ///
  /// Torna `started` (l'installatore e' aperto), `permission` (Android ha
  /// aperto la pagina del permesso: al ritorno si riprova) o lancia se il
  /// file non arriva o l'impronta non torna.
  Future<String> installAndroid(
    AppRelease release, {
    void Function(double progress)? onProgress,
  }) async {
    final name = release.androidApk;
    if (name == null) throw StateError('La release non ha un APK');
    final dir = Directory('${(await getTemporaryDirectory()).path}/updates');
    await dir.create(recursive: true);
    final file = File('${dir.path}/$name');

    final sumsUrl = release.assets['SHA256SUMS.txt'];
    final expected = sumsUrl == null
        ? null
        : checksumFor((await _http.get(Uri.parse(sumsUrl))).body, name);

    Future<bool> intact() async =>
        expected != null &&
        await file.exists() &&
        (await sha256.bind(file.openRead()).first).toString() == expected;

    if (!await intact()) {
      final req = http.Request('GET', Uri.parse(release.assets[name]!));
      final res = await _http.send(req);
      if (res.statusCode != 200) {
        throw HttpException('APK: ${res.statusCode}');
      }
      final total = res.contentLength ?? 0;
      var got = 0;
      final sink = file.openWrite();
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) onProgress?.call(got / total);
      }
      await sink.close();
      if (expected == null) {
        throw StateError("Impronta dell'APK non trovata");
      }
      if (!await intact()) {
        await file.delete();
        throw StateError("L'APK scaricato non corrisponde all'impronta");
      }
    }
    return await _channel.invokeMethod<String>('installApk', file.path) ??
        'started';
  }

  /// Via gli APK delle versioni gia' installate.
  Future<void> cleanUp() async {
    try {
      final dir = Directory('${(await getTemporaryDirectory()).path}/updates');
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }
}
