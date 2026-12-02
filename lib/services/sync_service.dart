import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/track.dart';
import 'storage_service.dart';
import 'listen_cap.dart';

/// Syncs library and listens between your devices, through a
/// Google Apps Script Web App that writes to a file in your Drive.
///
/// Why Apps Script: there's nothing to pay for or maintain, it runs on
/// your account and the data stays in your own Drive. The limit to know
/// is that a Web App published as "accessible to anyone" is protected only
/// by the secrecy of the URL: the shared secret adds a barrier,
/// but it isn't real authentication. Fine for favorites and listens, not for
/// anything you'd mind having read.
///
/// Address and secret are NOT in the code: each person writes them in the
/// Settings of their own device, and the app can be given to friends
/// without everything ending up on the Drive of whoever built it. A `.env`
/// at build time (`--dart-define-from-file=.env`) only serves
/// as the initial value, the first time the app starts.
class SyncService {
  static const _envUrl = String.fromEnvironment('CROCUTA_SYNC_URL');
  static const _envSecret = String.fromEnvironment('CROCUTA_SYNC_SECRET');

  /// The configuration in use; Settings and Library listen to it.
  static final config = ValueNotifier<SyncConfig>(const SyncConfig('', ''));

  final StorageService _storage;
  final http.Client _client;

  SyncService(this._storage, {http.Client? client})
    : _client = client ?? http.Client();

  /// Off until there are an address and a secret.
  static bool get isConfigured => config.value.isComplete;

  /// The secret in use: Crocuta Connect also uses it to recognize the
  /// same person's devices.
  static String get secret => config.value.secret;

  /// Loads the saved configuration. The first time, if the build carries
  /// a `.env`, it's adopted and saved: from then on what's on the
  /// device counts, even with a build that doesn't have one.
  static Future<void> load(StorageService storage) async {
    var url = storage.syncUrl;
    var secret = storage.syncSecret;
    if (url == null && secret == null && _envUrl.isNotEmpty) {
      url = _envUrl;
      secret = _envSecret;
      await storage.setSyncConfig(url, secret);
    }
    config.value = SyncConfig(url ?? '', secret ?? '');
  }

  /// Saves a new configuration; an empty one turns sync off.
  static Future<void> configure(StorageService storage, SyncConfig c) async {
    await storage.setSyncConfig(c.url, c.secret);
    config.value = c;
  }

  /// Reads the remote, merges, rewrites locally and sends the result back up.
  ///
  /// A single pass for both directions: two devices syncing in
  /// turn converge on the same state, because each one
  /// already uploads the merge result and not just its own half.
  Future<SyncOutcome> sync() async {
    if (!isConfigured) return SyncOutcome.disabled;
    try {
      final remote = await _pull();
      final merged = _merge(local: _snapshot(), remote: remote);
      await _restore(merged);
      await _push(merged);
      await _storage.setLastSync(DateTime.now());
      return SyncOutcome.done;
    } catch (e) {
      developer.log('sync fallita: $e');
      return SyncOutcome.failed;
    }
  }

  // -------------------------------------------------------------------
  // Transport
  // -------------------------------------------------------------------

  Future<Map<String, dynamic>> _pull() async {
    final c = config.value;
    final uri = Uri.parse(
      c.url,
    ).replace(queryParameters: {'secret': c.secret, 'action': 'get'});
    final resp = await _client.get(uri).timeout(const Duration(seconds: 20));
    if (resp.statusCode != 200) {
      throw Exception('the server responded ${resp.statusCode}');
    }
    final body = jsonDecode(resp.body);
    if (body is! Map) throw Exception('unrecognized response');
    return Map<String, dynamic>.from(body);
  }

  Future<void> _push(Map<String, dynamic> data) async {
    final c = config.value;
    final uri = Uri.parse(c.url);
    // Apps Script answers with a redirect to its own origin: the client
    // follows it by itself, but only if the body is plain text.
    final resp = await _client
        .post(
          uri,
          headers: {'Content-Type': 'text/plain;charset=utf-8'},
          body: jsonEncode({'secret': c.secret, 'action': 'put', 'data': data}),
        )
        .timeout(const Duration(seconds: 20));
    // Any outcome below 400 is accepted, not only 200: Apps Script
    // answers the POST with a redirect to googleusercontent and an HTML
    // page, while the write has already happened. Demanding 200
    // would have made a successful sync fail.
    if (resp.statusCode >= 400) {
      throw Exception('the server refused the save (${resp.statusCode})');
    }
  }

  // -------------------------------------------------------------------
  // Local snapshot
  // -------------------------------------------------------------------

  Map<String, dynamic> _snapshot() => {
    'version': 1,
    'favorites': [for (final t in _storage.favorites) t.toJson()],
    'recent': [for (final t in _storage.recentlyPlayed) t.toJson()],
    'playlists': _storage.playlists,
    'followed': _storage.followed,
    'stats': _storage.getAllPlayStats(),
    'log': _storage.playLogByTrack,
    'statTracks': _storage.statTracksJson,
    'mixes': _storage.mixChoices,
    'marks': {
      'fav': _storage.marks('fav'),
      'recent': _storage.marks('recent'),
      'pl': _storage.marks('pl'),
      'artist': _storage.marks('artist'),
    },
    'graves': {
      'fav': _storage.graves('fav'),
      'recent': _storage.graves('recent'),
      'pl': _storage.graves('pl'),
      'artist': _storage.graves('artist'),
    },
  };

  // -------------------------------------------------------------------
  // Merge
  // -------------------------------------------------------------------

  static Map<String, int> _ts(Map<String, dynamic> side, String box, String k) {
    final b = (side[box] as Map?) ?? const {};
    final inner = (b[k] as Map?) ?? const {};
    return {
      for (final e in inner.entries)
        e.key.toString(): (e.value as num?)?.toInt() ?? 0,
    };
  }

  /// Merges two snapshots.
  ///
  /// The rule is always the same: for each entry the most recent date
  /// between "added" and "deleted" wins, whichever device it comes
  /// from. That's why deletions are recorded: without that, it was enough
  /// for one device to never have heard of the removal
  /// to send it back up and the favorite would return on its own.
  static Map<String, dynamic> _merge({
    required Map<String, dynamic> local,
    required Map<String, dynamic> remote,
  }) {
    final out = <String, dynamic>{'version': 1};

    for (final kind in ['fav', 'recent']) {
      final key = kind == 'fav' ? 'favorites' : 'recent';
      final marks = _maxOf(
        _ts(local, 'marks', kind),
        _ts(remote, 'marks', kind),
      );
      final graves = _maxOf(
        _ts(local, 'graves', kind),
        _ts(remote, 'graves', kind),
      );

      final byId = <String, Track>{};
      for (final side in [remote, local]) {
        for (final raw in (side[key] as List?) ?? const []) {
          final t = Track.fromJson(Map<String, dynamic>.from(raw as Map));
          // Local goes second and so wins over the copies, but only
          // by merging: a fallback cover doesn't dislodge the real one.
          byId[t.id] = byId[t.id]?.refreshedFrom(t) ?? t;
        }
      }

      final alive = <String>[];
      for (final id in byId.keys) {
        final added = marks[id] ?? 0;
        final removed = graves[id];
        if (removed != null && removed >= added) continue;
        alive.add(id);
      }
      alive.sort((a, b) => (marks[b] ?? 0).compareTo(marks[a] ?? 0));

      final kept = kind == 'recent' ? alive.take(30).toList() : alive;
      out[key] = [for (final id in kept) byId[id]!.toJson()];
      _put(out, 'marks', kind, {for (final id in kept) id: marks[id] ?? 0});
      _put(out, 'graves', kind, graves);
    }

    // Playlists: for each one the version with the most recent date wins,
    // whole. Merging the tracks of two different versions of the same playlist
    // would produce an order that neither device chose.
    final plMarks = _maxOf(
      _ts(local, 'marks', 'pl'),
      _ts(remote, 'marks', 'pl'),
    );
    final plGraves = _maxOf(
      _ts(local, 'graves', 'pl'),
      _ts(remote, 'graves', 'pl'),
    );
    final pls = <String, Map<String, dynamic>>{};
    for (final side in [local, remote]) {
      final sideMarks = _ts(side, 'marks', 'pl');
      for (final raw in (side['playlists'] as List?) ?? const []) {
        final pl = Map<String, dynamic>.from(raw as Map);
        final id = pl['id'] as String?;
        if (id == null) continue;
        final mine = sideMarks[id] ?? 0;
        final best = pls[id];
        if (best == null || mine >= (plMarks[id] ?? 0)) {
          if (best == null || mine > ((best['_ts'] as int?) ?? -1)) {
            pls[id] = {...pl, '_ts': mine};
          }
        }
      }
    }
    final livePls = <Map<String, dynamic>>[];
    for (final e in pls.entries) {
      final removed = plGraves[e.key];
      if (removed != null && removed >= (plMarks[e.key] ?? 0)) continue;
      livePls.add({...e.value}..remove('_ts'));
    }
    out['playlists'] = livePls;
    _put(out, 'marks', 'pl', {
      for (final pl in livePls) pl['id'] as String: plMarks[pl['id']] ?? 0,
    });
    _put(out, 'graves', 'pl', plGraves);

    // Followed artists: presence only, no content to merge.
    // The same rule applies: the most recent date between followed and
    // unfollowed wins.
    final arMarks = _maxOf(
      _ts(local, 'marks', 'artist'),
      _ts(remote, 'marks', 'artist'),
    );
    final arGraves = _maxOf(
      _ts(local, 'graves', 'artist'),
      _ts(remote, 'graves', 'artist'),
    );
    final artists = <String, Map<String, dynamic>>{};
    for (final side in [remote, local]) {
      for (final raw in (side['followed'] as List?) ?? const []) {
        final a = Map<String, dynamic>.from(raw as Map);
        final id = a['browseId'] as String?;
        if (id != null) artists[id] = a;
      }
    }
    final liveArtists = <Map<String, dynamic>>[];
    for (final e in artists.entries) {
      final removed = arGraves[e.key];
      if (removed != null && removed >= (arMarks[e.key] ?? 0)) continue;
      liveArtists.add(e.value);
    }
    out['followed'] = liveArtists;
    _put(out, 'marks', 'artist', {
      for (final a in liveArtists)
        a['browseId'] as String: arMarks[a['browseId']] ?? 0,
    });
    _put(out, 'graves', 'artist', arGraves);

    // What the listened tracks looked like: without it, a listen made
    // on the other device counted in the total but not in the ranking.
    final statTracks = {
      ...((remote['statTracks'] as Map?) ?? const {}),
      ...((local['statTracks'] as Map?) ?? const {}),
    };
    // The cap of each listen, from the track's duration. Here too and not
    // only when recording: the merge keeps the higher value of the
    // two devices, and a wrong listen left on the other one would come back
    // on every pass.
    int capOf(String id) {
      final t = statTracks[id];
      return listenCap(t is Map ? (t['duration'] as num?)?.toInt() : null);
    }

    // Statistics: the higher value is kept for each field.
    //
    // Not the sum, on purpose: summing two devices that have already
    // synced would count the same listens twice, and the
    // number would grow by itself on every pass. The maximum underestimates
    // when you listen to the same track on two devices without
    // syncing in between, and that's an error that doesn't accumulate.
    final stats = <String, Map<String, dynamic>>{};
    for (final side in [local, remote]) {
      final raw = (side['stats'] as Map?) ?? const {};
      for (final e in raw.entries) {
        final id = e.key.toString();
        final v = Map<String, dynamic>.from(e.value as Map);
        final cur = stats[id];
        final count = _maxInt(cur?['count'], v['count']);
        final total = _maxInt(cur?['totalSeconds'], v['totalSeconds']);
        final ceiling = count * capOf(id);
        stats[id] = {
          'count': count,
          'totalSeconds': total > ceiling ? ceiling : total,
          'lastPlayed': _maxInt(cur?['lastPlayed'], v['lastPlayed']),
        };
      }
    }
    out['stats'] = stats;

    // The log of single listens: here we can union, not just take
    // the maximum. A listen is a track that started at a certain second, and the
    // same listen coming back from Drive is the same one, not
    // another: the union never counts twice, however many passes
    // are made. Two devices starting the same track in the
    // same second are the only case that gets lost.
    final log = <String, Map<int, int>>{};
    for (final side in [local, remote]) {
      final raw = (side['log'] as Map?) ?? const {};
      for (final e in raw.entries) {
        final byTime = log.putIfAbsent(e.key.toString(), () => {});
        for (final pair in (e.value as List?) ?? const []) {
          final p = pair as List;
          if (p.length < 2) continue;
          final at = (p[0] as num).toInt();
          final cap = capOf(e.key.toString());
          final raw = (p[1] as num).toInt();
          final secs = raw > cap ? cap : raw;
          byTime[at] = _maxInt(byTime[at], secs);
        }
      }
    }
    out['log'] = {
      for (final e in log.entries)
        e.key: [
          for (final at in (e.value.keys.toList()..sort())) [at, e.value[at]],
        ],
    };

    out['statTracks'] = statTracks;

    // Transitions set by hand: for each pair the newer change wins, a reset
    // to Auto included.
    final mixes = <String, dynamic>{};
    for (final side in [remote, local]) {
      for (final e in ((side['mixes'] as Map?) ?? const {}).entries) {
        final entry = e.value;
        if (entry is! Map) continue;
        final t = (entry['t'] as num?)?.toInt() ?? 0;
        final best = mixes[e.key] as Map?;
        if (best == null || t >= ((best['t'] as num?)?.toInt() ?? 0)) {
          mixes[e.key.toString()] = Map<String, dynamic>.from(entry);
        }
      }
    }
    out['mixes'] = mixes;
    return out;
  }

  static int _maxInt(dynamic a, dynamic b) {
    final x = (a as num?)?.toInt() ?? 0;
    final y = (b as num?)?.toInt() ?? 0;
    return x > y ? x : y;
  }

  static Map<String, int> _maxOf(Map<String, int> a, Map<String, int> b) {
    final out = {...a};
    for (final e in b.entries) {
      if ((out[e.key] ?? 0) < e.value) out[e.key] = e.value;
    }
    return out;
  }

  static void _put(
    Map<String, dynamic> out,
    String box,
    String kind,
    Map<String, int> v,
  ) {
    final b = Map<String, dynamic>.from((out[box] as Map?) ?? {});
    b[kind] = v;
    out[box] = b;
  }

  // -------------------------------------------------------------------
  // Local write
  // -------------------------------------------------------------------

  Future<void> _restore(Map<String, dynamic> data) async {
    await _storage.replaceFavorites([
      for (final raw in (data['favorites'] as List?) ?? const [])
        Track.fromJson(Map<String, dynamic>.from(raw as Map)),
    ]);
    await _storage.replaceRecentlyPlayed([
      for (final raw in (data['recent'] as List?) ?? const [])
        Track.fromJson(Map<String, dynamic>.from(raw as Map)),
    ]);
    await _storage.savePlaylists([
      for (final raw in (data['playlists'] as List?) ?? const [])
        Map<String, dynamic>.from(raw as Map),
    ]);
    await _storage.saveFollowed([
      for (final raw in (data['followed'] as List?) ?? const [])
        Map<String, dynamic>.from(raw as Map),
    ]);
    await _storage.replaceMixChoices({
      for (final e in ((data['mixes'] as Map?) ?? const {}).entries)
        if (e.value is Map)
          e.key.toString(): Map<String, dynamic>.from(e.value as Map),
    });
    await _storage.replaceAllPlayStats({
      for (final e in ((data['stats'] as Map?) ?? const {}).entries)
        e.key.toString(): Map<String, dynamic>.from(e.value as Map),
    });
    final log = {
      for (final e in ((data['log'] as Map?) ?? const {}).entries)
        e.key.toString(): [
          for (final p in (e.value as List?) ?? const [])
            [((p as List)[0] as num).toInt(), (p[1] as num).toInt()],
        ],
    };
    // Rewrite only if the other device brought something: the
    // merge always contains at least all of the local, so at equal
    // count it's the same log, and rewriting it on every pass — on the Mac
    // on every window change — would be wasted work.
    final merged = log.values.fold<int>(0, (n, l) => n + l.length);
    if (merged != _storage.playLogLength) await _storage.replacePlayLog(log);
    await _storage.addStatTracks({
      for (final e in ((data['statTracks'] as Map?) ?? const {}).entries)
        e.key.toString(): Map<String, dynamic>.from(e.value as Map),
    });
    for (final kind in ['fav', 'recent', 'pl', 'artist']) {
      await _storage.setMarks(kind, _ts(data, 'marks', kind));
      await _storage.setGraves(kind, _ts(data, 'graves', kind));
    }
  }

  /// Exposed for tests: the merge is the part worth testing.
  static Map<String, dynamic> mergeForTest({
    required Map<String, dynamic> local,
    required Map<String, dynamic> remote,
  }) => _merge(local: local, remote: remote);
}

enum SyncOutcome { done, failed, disabled }

/// Where the script is and which secret is used to talk to it.
class SyncConfig {
  final String url;
  final String secret;

  const SyncConfig(this.url, this.secret);

  bool get isComplete => url.isNotEmpty && secret.isNotEmpty;

  /// The code to paste on the other device: address and secret in
  /// one line, so on the phone a long URL isn't copied by hand.
  String get setupCode =>
      'crocuta:${base64Url.encode(utf8.encode(jsonEncode({'u': url, 's': secret})))}';

  /// The opposite of [setupCode]; `null` if the text isn't a code.
  static SyncConfig? fromSetupCode(String text) {
    final t = text.trim();
    // The prefix regardless of case: phone keyboards
    // capitalize the start of a sentence. The rest doesn't: it's base64.
    if (!t.toLowerCase().startsWith('crocuta:')) return null;
    try {
      final m = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(t.substring(8)))),
      );
      if (m is! Map || m['u'] is! String || m['s'] is! String) return null;
      return SyncConfig(m['u'] as String, m['s'] as String);
    } catch (_) {
      return null;
    }
  }
}
