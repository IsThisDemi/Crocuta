import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:bonsoir/bonsoir.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/track.dart';
import '../providers.dart';
import 'sync_service.dart';

/// Crocuta Connect: your Crocutas on the home network see each other, and
/// from one you control the other — or hand over the music.
///
/// Every open Crocuta keeps a small WebSocket server and announces itself
/// with Bonjour, like printers and AirPlay speakers do; the others find it
/// on their own, with no addresses to type. No external servers:
/// everything stays between your devices.
///
/// They recognize each other by the sync secret, the one written in
/// Settings: only someone with the same secret can control. A stranger on
/// the same Wi-Fi sees that a Crocuta is there, but can't touch it. Without
/// sync the secret is empty, and only Crocutas that haven't configured it
/// recognize each other.
const _serviceType = '_crocuta._tcp';

/// Proof of knowing the secret, without sending it in clear over the network.
/// Read at every handshake, so a changed secret takes effect right away.
String _token() => sha256
    .convert(utf8.encode('crocuta-connect:${SyncService.secret}'))
    .toString();

/// Another Crocuta on the network.
class ConnectDevice {
  final String id;
  final String name;

  /// "macos", "ios", "windows": for the icon.
  final String platform;

  /// The addresses to try, most likely first. A Mac with an iPhone cable, a
  /// Thunderbolt bridge or a VPN also announces addresses that other devices
  /// can't reach (169.254...): taking the first one in the list made
  /// connecting fail at random.
  final List<String> hosts;
  final int port;

  const ConnectDevice({
    required this.id,
    required this.name,
    required this.platform,
    required this.hosts,
    required this.port,
  });

  String get host => hosts.first;
}

/// How a connection to another Crocuta went.
enum ConnectResult {
  ok,

  /// No address answered.
  unreachable,

  /// It answered, but with a different secret: it's not your device, or
  /// sync is configured differently.
  notYours,
}

/// The addresses in order of hope: home-network ones first, then the rest,
/// with link-local ones and the .local name last, which the system
/// resolves by itself.
List<String> connectHosts(Iterable<String> addresses, String? hostname) {
  int rank(String a) {
    if (a.contains(':')) return 4; // IPv6: without a zone it often fails
    if (a.startsWith('127.')) return 9;
    if (a.startsWith('169.254.')) return 3;
    if (a.startsWith('192.168.') || a.startsWith('10.')) return 0;
    final m = RegExp(r'^172\.(\d+)\.').firstMatch(a);
    if (m != null) {
      final b = int.parse(m.group(1)!);
      if (b >= 16 && b <= 31) return 0;
    }
    return 1;
  }

  final list = addresses.toSet().where((a) => rank(a) < 9).toList()
    ..sort((a, b) => rank(a).compareTo(rank(b)));
  if (hostname != null && hostname.isNotEmpty) list.add(hostname);
  return list;
}

/// What is playing on another device, as seen from the remote.
class RemoteState {
  final String device;
  final Track? track;
  final bool playing;
  final Duration position;
  final Duration duration;
  final double volume;
  final List<Track> upcoming;

  /// When it arrived: the position advances by itself between one update and
  /// the next, and the bar estimates it instead of jumping every second.
  final DateTime at;

  const RemoteState({
    required this.device,
    this.track,
    this.playing = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.volume = 100,
    this.upcoming = const [],
    required this.at,
  });

  Duration get livePosition {
    if (!playing) return position;
    final p = position + DateTime.now().difference(at);
    return p > duration && duration > Duration.zero ? duration : p;
  }

  static RemoteState fromJson(Map m) => RemoteState(
    device: m['device'] as String? ?? '',
    track: m['track'] == null
        ? null
        : Track.fromJson(Map<String, dynamic>.from(m['track'] as Map)),
    playing: m['playing'] == true,
    position: Duration(milliseconds: (m['position'] as num?)?.toInt() ?? 0),
    duration: Duration(milliseconds: (m['duration'] as num?)?.toInt() ?? 0),
    volume: (m['volume'] as num?)?.toDouble() ?? 100,
    upcoming: [
      for (final t in (m['upcoming'] as List? ?? const []))
        Track.fromJson(Map<String, dynamic>.from(t as Map)),
    ],
    at: DateTime.now(),
  );
}

/// The name chosen in Settings, if any.
String? _customName;

/// The name this device shows to the others: the chosen one, or the
/// computer's name. On iPhone the system name can't be read and "localhost"
/// came back: so "iPhone" is used.
String _deviceName() {
  final custom = _customName?.trim();
  if (custom != null && custom.isNotEmpty) return custom;
  var host = Platform.localHostname.replaceAll(RegExp(r'\.local$'), '');
  host = host.replaceAll('-', ' ');
  if (host.isEmpty || host == 'localhost') {
    host = Platform.isIOS
        ? 'iPhone'
        : Platform.isAndroid
        ? 'Android'
        : 'Crocuta';
  }
  return host;
}

String get _platform => Platform.isIOS
    ? 'ios'
    : Platform.isMacOS
    ? 'macos'
    : Platform.isWindows
    ? 'windows'
    : Platform.isAndroid
    ? 'android'
    : 'other';

/// The server side: this Crocuta, controllable by the others.
class ConnectService {
  final Ref _ref;
  ConnectService(this._ref);

  HttpServer? _server;
  BonsoirBroadcast? _broadcast;
  BonsoirDiscovery? _discovery;
  final _clients = <WebSocket>{};
  Timer? _push;
  ProviderSubscription<Object?>? _playerSub;
  late final String _id = _selfId();

  /// The devices found, by id. Whoever shows them listens to [devices].
  final _found = <String, ConnectDevice>{};
  final devices = ValueNotifier<List<ConnectDevice>>(const []);

  String _selfId() {
    final storage = _ref.read(storageServiceProvider);
    final known = storage.connectId;
    if (known != null) return known;
    final r = Random.secure();
    final id = List.generate(
      8,
      (_) => r.nextInt(256),
    ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    unawaited(storage.setConnectId(id));
    return id;
  }

  /// The name under which the others see this device.
  String get name => _deviceName();

  bool get running => _server != null;

  Future<void> start() async {
    if (_server != null) return;
    final storage = _ref.read(storageServiceProvider);
    if (!storage.connectEnabled) return;
    _customName = storage.connectName;
    try {
      final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      _server = server;
      server.listen(_onRequest, onError: (_) {});
      final broadcast = BonsoirBroadcast(
        service: BonsoirService(
          name: _deviceName(),
          type: _serviceType,
          port: server.port,
          attributes: {'id': _id, 'platform': _platform},
        ),
      );
      _broadcast = broadcast;
      await broadcast.initialize();
      await broadcast.start();
      debugPrint('connect: announced on ${server.port} as ${_deviceName()}');
      await _discover();
      // The state to whoever is controlling: at every player change, and every
      // second while playing, for the position.
      _playerSub = _ref.listen(
        playerProvider,
        (_, _) => _schedulePush(),
        fireImmediately: false,
      );
      _push = Timer.periodic(const Duration(seconds: 1), (_) {
        if (_clients.isNotEmpty) _sendState();
      });
    } catch (e) {
      debugPrint('connect: not started ($e)');
    }
  }

  Future<void> _discover() async {
    final discovery = BonsoirDiscovery(type: _serviceType);
    _discovery = discovery;
    await discovery.initialize();
    discovery.eventStream?.listen((event) {
      switch (event) {
        case BonsoirDiscoveryServiceFoundEvent():
          event.service.resolve(discovery.serviceResolver);
        case BonsoirDiscoveryServiceResolvedEvent():
          final s = event.service;
          final id = s.attributes['id'];
          final hosts = connectHosts([
            ...s.hostAddresses,
            ?s.hostAddress,
          ], s.hostname);
          if (id == null || id == _id || hosts.isEmpty) return;
          _found[id] = ConnectDevice(
            id: id,
            name: s.name,
            platform: s.attributes['platform'] ?? 'other',
            hosts: hosts,
            port: s.port,
          );
          devices.value = _found.values.toList();
        case BonsoirDiscoveryServiceLostEvent():
          final id = event.service.attributes['id'];
          if (id != null && _found.remove(id) != null) {
            devices.value = _found.values.toList();
          }
        default:
      }
    });
    await discovery.start();
  }

  Timer? _debounce;
  void _schedulePush() {
    if (_clients.isEmpty) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 150), _sendState);
  }

  Map<String, Object?> _state() {
    final s = _ref.read(playerProvider);
    final start = s.currentIndex + 1;
    return {
      't': 'state',
      'device': _deviceName(),
      'track': s.current?.toJson(),
      'playing': s.isPlaying,
      'position': s.position.inMilliseconds,
      'duration': s.duration.inMilliseconds,
      'volume': s.volume,
      'upcoming': [
        if (start < s.queue.length)
          for (final t in s.queue.skip(start).take(30)) t.toJson(),
      ],
    };
  }

  void _sendState() {
    final msg = jsonEncode(_state());
    for (final c in _clients.toList()) {
      try {
        c.add(msg);
      } catch (_) {}
    }
  }

  Future<void> _onRequest(HttpRequest req) async {
    if (!WebSocketTransformer.isUpgradeRequest(req)) {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
      return;
    }
    final ws = await WebSocketTransformer.upgrade(req);
    var trusted = false;
    ws.listen(
      (raw) async {
        final m = jsonDecode(raw as String) as Map;
        if (!trusted) {
          // The first message is the handshake: without the right secret the
          // connection is closed, and that's it.
          if (m['t'] == 'hello' && m['token'] == _token()) {
            trusted = true;
            _clients.add(ws);
            ws.add(jsonEncode(_state()));
          } else {
            await ws.close(4001, 'unauthorized');
          }
          return;
        }
        await _command(ws, m);
      },
      onDone: () => _clients.remove(ws),
      onError: (_) => _clients.remove(ws),
    );
  }

  Future<void> _command(WebSocket ws, Map m) async {
    final player = _ref.read(playerProvider.notifier);
    switch (m['do']) {
      case 'toggle':
        await player.toggle();
      case 'next':
        await player.next();
      case 'previous':
        await player.previous();
      case 'seek':
        await player.seek(Duration(milliseconds: (m['ms'] as num).toInt()));
      case 'volume':
        await player.setVolume((m['v'] as num).toDouble());
      case 'playAt':
        final s = _ref.read(playerProvider);
        final i = s.currentIndex + 1 + (m['i'] as num).toInt();
        if (i < s.queue.length) await player.playAt(i);
      // "Play here", requested by the other: send it the queue and the
      // position, and stop. It will play.
      case 'take':
        final s = _ref.read(playerProvider);
        ws.add(
          jsonEncode({
            't': 'handoff',
            'queue': [for (final t in s.queue) t.toJson()],
            'index': s.currentIndex,
            'position': s.position.inMilliseconds,
          }),
        );
        if (s.isPlaying) await player.toggle();
      // "Play on this one": the other hands us its music.
      case 'play':
        await _playHandoff(m);
    }
  }

  /// Starts a queue received from another device here, from the point where
  /// it was.
  Future<void> _playHandoff(Map m) async {
    final queue = [
      for (final t in (m['queue'] as List? ?? const []))
        Track.fromJson(Map<String, dynamic>.from(t as Map)),
    ];
    final index = (m['index'] as num?)?.toInt() ?? 0;
    if (index < 0 || index >= queue.length) return;
    await _ref
        .read(playerProvider.notifier)
        .playTrack(
          queue[index],
          queue: queue,
          startAt: Duration(
            milliseconds: (m['position'] as num?)?.toInt() ?? 0,
          ),
        );
  }

  /// Changes the name this device shows: it is saved, and the announcement
  /// restarts with the new name.
  Future<void> rename(String name) async {
    await _ref.read(storageServiceProvider).setConnectName(name);
    _customName = name;
    if (_server == null) return;
    await stop();
    await start();
  }

  /// Hands the music over from here to [device]: sends it, and stops here.
  Future<ConnectResult> giveTo(ConnectDevice device) async {
    final s = _ref.read(playerProvider);
    if (s.current == null) return ConnectResult.unreachable;
    final remote = ConnectRemote(device);
    try {
      final r = await remote.connect();
      if (r != ConnectResult.ok) return r;
      remote.send({
        't': 'cmd',
        'do': 'play',
        'queue': [for (final t in s.queue) t.toJson()],
        'index': s.currentIndex,
        'position': s.position.inMilliseconds,
      });
      if (s.isPlaying) await _ref.read(playerProvider.notifier).toggle();
      return ConnectResult.ok;
    } catch (e) {
      debugPrint('connect: handover failed ($e)');
      return ConnectResult.unreachable;
    } finally {
      unawaited(Future.delayed(const Duration(seconds: 2), remote.close));
    }
  }

  /// Takes [device]'s music here: it stops, and here it resumes from the
  /// point where it was.
  Future<ConnectResult> takeFrom(ConnectDevice device) async {
    final remote = ConnectRemote(device);
    try {
      final r = await remote.connect();
      if (r != ConnectResult.ok) return r;
      final handoff = remote.handoffs.first.timeout(const Duration(seconds: 8));
      remote.send({'t': 'cmd', 'do': 'take'});
      await _playHandoff(await handoff);
      return ConnectResult.ok;
    } catch (e) {
      debugPrint('connect: takeover failed ($e)');
      return ConnectResult.unreachable;
    } finally {
      unawaited(remote.close());
    }
  }

  /// Turned off from settings: it disappears from the network, whoever was
  /// controlling it is disconnected, and it no longer looks for the others.
  Future<void> stop() async {
    _playerSub?.close();
    _playerSub = null;
    _push?.cancel();
    _push = null;
    _debounce?.cancel();
    for (final c in _clients.toList()) {
      unawaited(c.close());
    }
    _clients.clear();
    await _broadcast?.stop();
    _broadcast = null;
    await _discovery?.stop();
    _discovery = null;
    await _server?.close(force: true);
    _server = null;
    _found.clear();
    devices.value = const [];
  }

  void dispose() {
    _push?.cancel();
    _debounce?.cancel();
    unawaited(_broadcast?.stop() ?? Future.value());
    unawaited(_discovery?.stop() ?? Future.value());
    unawaited(_server?.close(force: true) ?? Future.value());
    devices.dispose();
  }
}

/// The remote: a connection to another Crocuta.
class ConnectRemote {
  final ConnectDevice device;
  ConnectRemote(this.device);

  WebSocket? _ws;
  final state = ValueNotifier<RemoteState?>(null);
  final _handoffs = StreamController<Map>.broadcast();
  Stream<Map> get handoffs => _handoffs.stream;

  /// Connects to the first address that answers and waits for confirmation:
  /// the first state arrives only if the secret is right. Before, it was
  /// taken for granted as soon as the connection opened, even when the other
  /// side closed it right away because of a different secret.
  Future<ConnectResult> connect() async {
    WebSocket? ws;
    for (final host in device.hosts) {
      try {
        ws = await WebSocket.connect(
          'ws://${host.contains(':') ? '[$host]' : host}:${device.port}/',
        ).timeout(const Duration(milliseconds: 2500));
        debugPrint('connect: connected to ${device.name} on $host');
        break;
      } catch (e) {
        debugPrint('connect: ${device.name} not answering on $host ($e)');
      }
    }
    if (ws == null) return ConnectResult.unreachable;
    final socket = ws;
    _ws = socket;
    final confirmed = Completer<ConnectResult>();
    socket.add(jsonEncode({'t': 'hello', 'token': _token()}));
    socket.listen(
      (raw) {
        final m = jsonDecode(raw as String) as Map;
        switch (m['t']) {
          case 'state':
            state.value = RemoteState.fromJson(m);
            if (!confirmed.isCompleted) confirmed.complete(ConnectResult.ok);
          case 'handoff':
            _handoffs.add(m);
        }
      },
      onDone: () {
        state.value = null;
        if (!confirmed.isCompleted) {
          confirmed.complete(
            socket.closeCode == 4001
                ? ConnectResult.notYours
                : ConnectResult.unreachable,
          );
        }
      },
      onError: (_) {
        state.value = null;
        if (!confirmed.isCompleted) {
          confirmed.complete(ConnectResult.unreachable);
        }
      },
    );
    return confirmed.future.timeout(
      const Duration(seconds: 4),
      onTimeout: () => ConnectResult.unreachable,
    );
  }

  void send(Map<String, Object?> m) {
    try {
      _ws?.add(jsonEncode(m));
    } catch (_) {}
  }

  void command(String what, [Map<String, Object?> extra = const {}]) =>
      send({'t': 'cmd', 'do': what, ...extra});

  Future<void> close() async {
    await _ws?.close();
    await _handoffs.close();
  }
}

final connectServiceProvider = Provider<ConnectService>((ref) {
  final service = ConnectService(ref);
  ref.onDispose(service.dispose);
  return service;
});
