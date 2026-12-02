import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/painting.dart' show Color;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/accent.dart' show toneMapAccent;
import '../models/track.dart';
import '../providers.dart';
import 'artwork.dart';
import 'dominant_color.dart';

/// How many songs a guest can have waiting in the queue at once.
const partyMaxPending = 3;

/// A song a guest added.
@immutable
class PartyRequest {
  final Track track;
  final String guestId;
  final String guestName;

  const PartyRequest({
    required this.track,
    required this.guestId,
    required this.guestName,
  });
}

/// Where a guest's new song goes among the songs up next, as an offset
/// after the playing one.
///
/// [upcoming] has, for each song up next, the guest who added it, or null
/// for the host's own. Guests take turns: everyone's first song, then
/// everyone's second, and so on, in the order they arrived; the host's
/// songs come after. So one guest with ten songs can't hold the floor, and
/// someone who just walked in waits at most one round.
int partyInsertOffset(List<String?> upcoming, String guest) {
  final seen = <String, int>{};
  final round = upcoming.where((g) => g == guest).length;
  var at = 0;
  for (var i = 0; i < upcoming.length; i++) {
    final g = upcoming[i];
    if (g == null) continue;
    final r = seen[g] ?? 0;
    seen[g] = r + 1;
    if (r <= round) at = i + 1;
  }
  return at;
}

/// The addresses phones on the same Wi-Fi can open, best first, from
/// (interface name, IPv4 address) pairs.
///
/// A Mac or a PC often has more than one network: VPNs, the bridges of
/// virtual machines and containers, all with private addresses just like
/// the Wi-Fi's. The interface name tells them apart: Wi-Fi and Ethernet
/// first, the virtual ones last, loopback and link-local never.
List<String> partyHosts(List<(String, String)> interfaces) {
  const virtual = [
    'bridge',
    'utun',
    'vmnet',
    'vbox',
    'docker',
    'veth',
    'virbr',
    'br-',
    'tun',
    'tap',
    'awdl',
    'llw',
    'ppp',
    'ipsec',
    'zt',
    'tailscale',
    'wg',
    'vethernet',
    'virtual',
    'hyper-v',
    'vpn',
    'loopback',
  ];
  int rank(String name, String address) {
    final parts = address.split('.');
    if (parts.length != 4 ||
        address.startsWith('127.') ||
        address.startsWith('169.254.') ||
        parts.last == '0' ||
        parts.last == '255') {
      return 99;
    }
    final a = int.tryParse(parts[0]) ?? 0;
    final b = int.tryParse(parts[1]) ?? 0;
    final private =
        a == 10 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31);
    final n = name.toLowerCase();
    final isVirtual = virtual.any(n.contains);
    return (isVirtual ? 10 : 0) + (private ? 0 : 5);
  }

  final ranked = [
    for (final (i, (name, address)) in interfaces.indexed)
      (rank: rank(name, address), order: i, address: address),
  ]..removeWhere((e) => e.rank >= 99);
  ranked.sort(
    (x, y) => x.rank != y.rank
        ? x.rank.compareTo(y.rank)
        : x.order.compareTo(y.order),
  );
  return <String>{for (final e in ranked) e.address}.toList();
}

/// A guest's name, as shown: trimmed, without control characters, at most
/// 24 characters. Empty becomes "Guest".
String partyGuestName(Object? raw) {
  final s = '${raw ?? ''}'
      .replaceAll(RegExp(r'[\u0000-\u001f\u007f]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (s.isEmpty) return 'Guest';
  return s.length <= 24 ? s : s.substring(0, 24).trimRight();
}

@immutable
class PartyState {
  /// The address guests open, with its key, null when the party is off.
  final String? url;

  /// The guests' songs still to play, by track id.
  final Map<String, PartyRequest> requests;

  /// Who has opened the page, by guest id.
  final Map<String, String> guests;

  /// Why it couldn't start: no network, for example.
  final String? error;

  /// The device has more than one network: the QR can switch address.
  final bool otherAddresses;

  const PartyState({
    this.url,
    this.otherAddresses = false,
    this.requests = const {},
    this.guests = const {},
    this.error,
  });

  bool get running => url != null;

  PartyState copyWith({
    String? Function()? url,
    Map<String, PartyRequest>? requests,
    Map<String, String>? guests,
    String? Function()? error,
  }) => PartyState(
    url: url == null ? this.url : url(),
    requests: requests ?? this.requests,
    guests: guests ?? this.guests,
    error: error == null ? this.error : error(),
    otherAddresses: otherAddresses,
  );
}

final partyProvider = NotifierProvider<PartyController, PartyState>(
  PartyController.new,
);

/// The party: a shared queue on the local network.
///
/// Crocuta opens a small web server on the home Wi-Fi, and the QR on the
/// party screen points to it. Guests open the page on their phone, with
/// nothing to install, search for a song and add it to the queue; AutoMix
/// blends it in like any other. No accounts and no external servers:
/// everything stays between the phones in the room and this device.
///
/// Only who has the QR can add: the address carries a random key, new at
/// every party, and a request without it gets nothing. Guests can only add
/// songs they found through the page's search, at most [partyMaxPending]
/// waiting each; the host can remove any of them from the queue as usual.
class PartyController extends Notifier<PartyState> {
  HttpServer? _server;
  String _key = '';
  String? _page;
  Uint8List? _font;
  Uint8List? _textFont;

  /// The colours of each cover, as the app computes them, for the page:
  /// the accent, the backdrop and the satellites' swatches.
  final _colors = <String, Map<String, Object?>>{};
  final _colorsPending = <String>{};

  /// The songs the page's searches returned, by id: only these can be
  /// added, so a guest can't push anything else into the queue.
  final _found = <String, Track>{};

  /// When each guest last searched, to keep a lid on it.
  final _lastSearch = <String, DateTime>{};

  ProviderSubscription<Object?>? _queueSub;

  @override
  PartyState build() {
    ref.onDispose(() => unawaited(_close()));
    return const PartyState();
  }

  Future<void> start() async {
    if (_server != null) return;
    try {
      _page ??= await rootBundle.loadString('assets/party/index.html');
      _font ??= (await rootBundle.load(
        'assets/fonts/Outfit-Variable.ttf',
      )).buffer.asUint8List();
      _textFont ??= (await rootBundle.load(
        'assets/fonts/Inter-Variable.ttf',
      )).buffer.asUint8List();
      final hosts = await _lanAddresses();
      if (hosts.isEmpty) {
        state = state.copyWith(
          error: () => 'Connect to a Wi-Fi network to start a party.',
        );
        return;
      }
      HttpServer server;
      try {
        // A fixed port when free: the same QR works across restarts of
        // the party only with the same key, but a stable address helps
        // whoever types it by hand.
        server = await HttpServer.bind(InternetAddress.anyIPv4, 8788);
      } on SocketException {
        server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      }
      _server = server;
      final r = Random.secure();
      _key = List.generate(
        6,
        (_) => r.nextInt(256),
      ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      server.listen(
        (req) => unawaited(_handle(req)),
        onError: (Object e) => debugPrint('party: request error ($e)'),
      );
      // A guest's song leaves the list when it's no longer up next: played,
      // or removed by the host.
      _queueSub = ref.listen(playerProvider, (_, _) => _prune());
      _hosts = hosts;
      _hostIndex = 0;
      state = PartyState(url: _url(), otherAddresses: hosts.length > 1);
      debugPrint('party: addresses $hosts');
      debugPrint('party: open on port ${server.port}');
    } catch (e) {
      debugPrint('party: not started ($e)');
      await _server?.close(force: true);
      _server = null;
      state = state.copyWith(
        url: () => null,
        error: () => 'The party could not start.',
      );
    }
  }

  Future<void> stop() async {
    await _close();
    state = const PartyState();
  }

  Future<void> _close() async {
    _queueSub?.close();
    _queueSub = null;
    final server = _server;
    _server = null;
    _found.clear();
    _lastSearch.clear();
    if (server != null) {
      await server.close(force: true);
      debugPrint('party: closed');
    }
  }

  /// The guest who added [trackId], if a guest did.
  String? guestOf(String trackId) => state.requests[trackId]?.guestName;

  /// The addresses this device can be reached at, best first, and the
  /// one in the QR.
  List<String> _hosts = const [];
  int _hostIndex = 0;

  String _url() => 'http://${_hosts[_hostIndex]}:${_server!.port}/p/$_key/';

  /// The next address in the QR: on a device with more than one network
  /// (a VPN, a virtual machine's bridge) the first guess can be one the
  /// phones can't reach.
  void nextAddress() {
    if (_server == null || _hosts.length < 2) return;
    _hostIndex = (_hostIndex + 1) % _hosts.length;
    debugPrint('party: now on ${_hosts[_hostIndex]}');
    state = state.copyWith(url: _url);
  }

  Future<List<String>> _lanAddresses() async {
    final all = await NetworkInterface.list(type: InternetAddressType.IPv4);
    return partyHosts([
      for (final i in all)
        for (final a in i.addresses) (i.name, a.address),
    ]);
  }

  void _prune() {
    final p = ref.read(playerProvider);
    final start = p.currentIndex + 1;
    final upcoming = {
      for (var i = start; i < p.queue.length; i++) p.queue[i].id,
    };
    final kept = {
      for (final e in state.requests.entries)
        if (upcoming.contains(e.key)) e.key: e.value,
    };
    if (kept.length != state.requests.length) {
      state = state.copyWith(requests: kept);
    }
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    res.headers
      ..set('Cache-Control', 'no-store')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('Referrer-Policy', 'no-referrer');
    try {
      final parts = req.uri.pathSegments;
      if (parts.length < 2 || parts[0] != 'p' || parts[1] != _key) {
        res.statusCode = HttpStatus.notFound;
        return;
      }
      final route = parts.length > 2 ? parts[2] : '';
      switch ((req.method, route)) {
        case ('GET', ''):
          res.headers.contentType = ContentType.html;
          res.headers.set(
            'Content-Security-Policy',
            "default-src 'self'; img-src https: data:; "
                "style-src 'self' 'unsafe-inline'; "
                "script-src 'self' 'unsafe-inline'; font-src 'self'",
          );
          res.write(_page);
        case ('GET', 'font.ttf' || 'text.ttf'):
          res.headers.contentType = ContentType('font', 'ttf');
          res.headers.set('Cache-Control', 'max-age=86400');
          res.add(route == 'font.ttf' ? _font! : _textFont!);
        case ('GET', 'state'):
          _json(res, _publicState(req.uri.queryParameters['guest']));
        case ('GET', 'search'):
          await _search(req, res);
        case ('POST', 'add'):
          await _add(req, res);
        default:
          res.statusCode = HttpStatus.notFound;
      }
    } catch (e) {
      debugPrint('party: ${req.uri.path} failed ($e)');
      res.statusCode = HttpStatus.internalServerError;
    } finally {
      await res.close();
    }
  }

  void _json(HttpResponse res, Object body) {
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
  }

  Map<String, Object?> _song(Track t, {String? guest}) => {
    'id': t.id,
    'title': t.title,
    'author': t.author,
    'cover': t.thumbnailUrl,
    // The blob's shape comes from the cover's address, as in the app.
    'seed': t.thumbnailUrl,
    'duration': t.duration?.inSeconds,
    'guest': ?guest,
  };

  Map<String, Object?> _publicState(String? guestId) {
    final p = ref.read(playerProvider);
    final now = p.current;
    final start = p.currentIndex + 1;
    final next = [
      for (var i = start; i < p.queue.length && i < start + 20; i++)
        _song(p.queue[i], guest: state.requests[p.queue[i].id]?.guestName),
    ];
    final mine = guestId == null
        ? 0
        : state.requests.values.where((r) => r.guestId == guestId).length;
    return {
      'now': now == null
          ? null
          : {
              ..._song(now),
              'cover': hiResArtwork(now.thumbnailUrl) ?? now.thumbnailUrl,
              'guest': state.requests[now.id]?.guestName,
              'colors': _colorsOf(now.thumbnailUrl),
            },
      'playing': p.isPlaying,
      'next': next,
      'mine': mine,
      'max': partyMaxPending,
    };
  }

  /// The colours of [url], or null while they're being computed: the page
  /// keeps the previous ones and gets these at its next refresh.
  Map<String, Object?>? _colorsOf(String url) {
    if (url.isEmpty) return null;
    final hit = _colors[url];
    if (hit != null || !_colorsPending.add(url)) return hit;
    String hex(Color c) =>
        '#${(c.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';
    unawaited(
      paletteOf(url)
          .then((p) {
            if (_colors.length > 200) _colors.clear();
            _colors[url] = {
              'accent': hex(toneMapAccent(p.vivid ?? p.backdrop)),
              if (p.backdrop case final b?) 'backdrop': hex(b),
              'swatches': [for (final c in p.swatches.take(4)) hex(c)],
            };
          })
          .catchError((Object e) => debugPrint('party: colours of $url ($e)'))
          .whenComplete(() => _colorsPending.remove(url)),
    );
    return null;
  }

  Future<void> _search(HttpRequest req, HttpResponse res) async {
    final q = (req.uri.queryParameters['q'] ?? '').trim();
    final guest = req.uri.queryParameters['guest'] ?? '';
    if (q.isEmpty || q.length > 100) {
      _json(res, {'songs': <Object>[]});
      return;
    }
    final last = _lastSearch[guest];
    final now = DateTime.now();
    if (last != null && now.difference(last) < const Duration(seconds: 1)) {
      res.statusCode = HttpStatus.tooManyRequests;
      _json(res, {'error': 'Slow down a little.'});
      return;
    }
    _lastSearch[guest] = now;
    final results = await ref.read(youtubeServiceProvider).search(q);
    final songs = results.songs.where((t) => !t.isLive).take(15).toList();
    if (_found.length > 2000) _found.clear();
    for (final t in songs) {
      _found[t.id] = t;
    }
    _json(res, {
      'songs': [for (final t in songs) _song(t)],
    });
  }

  Future<void> _add(HttpRequest req, HttpResponse res) async {
    final bytes = <int>[];
    await for (final chunk in req) {
      bytes.addAll(chunk);
      if (bytes.length > 4096) {
        res.statusCode = HttpStatus.requestEntityTooLarge;
        return;
      }
    }
    final body = jsonDecode(utf8.decode(bytes));
    if (body is! Map) {
      res.statusCode = HttpStatus.badRequest;
      return;
    }
    final guestId = '${body['guest'] ?? ''}';
    final name = partyGuestName(body['name']);
    final track = _found[body['id']];
    if (guestId.isEmpty || guestId.length > 64 || track == null) {
      res.statusCode = HttpStatus.badRequest;
      _json(res, {'error': 'Search for the song again and retry.'});
      return;
    }
    state = state.copyWith(guests: {...state.guests, guestId: name});
    final player = ref.read(playerProvider.notifier);
    final p = ref.read(playerProvider);
    final start = p.currentIndex + 1;
    final upcoming = p.currentIndex < 0
        ? const <Track>[]
        : p.queue.sublist(start.clamp(0, p.queue.length));
    if (p.current?.id == track.id || upcoming.any((t) => t.id == track.id)) {
      _json(res, {'ok': false, 'error': 'It is already in the queue.'});
      return;
    }
    final mine = state.requests.values.where((r) => r.guestId == guestId);
    if (mine.length >= partyMaxPending) {
      _json(res, {
        'ok': false,
        'error':
            'You have $partyMaxPending songs waiting: add more when one '
            'of them plays.',
      });
      return;
    }
    final request = PartyRequest(
      track: track,
      guestId: guestId,
      guestName: name,
    );
    state = state.copyWith(requests: {...state.requests, track.id: request});
    int position;
    if (p.current == null) {
      position = 0;
      unawaited(player.playTrack(track));
    } else {
      final offset = partyInsertOffset([
        for (final t in upcoming) state.requests[t.id]?.guestId,
      ], guestId);
      player.insertUpcoming(track, offset);
      position = offset + 1;
    }
    debugPrint('party: $name added ${track.title} at +$position');
    _json(res, {'ok': true, 'position': position});
  }
}
