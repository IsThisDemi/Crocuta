import 'dart:async';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';

/// Crocuta per il desktop Linux: MPRIS, la voce con cui i lettori musicali
/// parlano al sistema su D-Bus.
///
/// Con questo il brano compare nei controlli multimediali di GNOME e KDE,
/// i tasti multimediali della tastiera e delle cuffie lo comandano, e lo
/// vede anche `playerctl`. Il gemello di NowPlayingController.swift, che
/// su Mac e iPhone fa lo stesso con il Centro di Controllo.
///
/// Senza un bus di sessione (un container, un server) non fa niente.
class Mpris {
  /// Un comando dal desktop: `play`, `pause`, `toggle`, `next`, `previous`,
  /// `seek` (con la posizione in secondi), come sugli altri sistemi.
  final void Function(String command, double? position) onCommand;

  Mpris(this.onCommand);

  static const busName = 'org.mpris.MediaPlayer2.crocuta';

  DBusClient? _client;
  _MprisObject? _object;
  Future<void>? _starting;

  /// Si presenta sul bus. Si puo' chiamare piu' volte.
  Future<void> start() => _starting ??= _start();

  Future<void> _start() async {
    try {
      final client = DBusClient.session();
      final object = _MprisObject(this);
      await client.registerObject(object);
      final reply = await client.requestName(
        busName,
        flags: {DBusRequestNameFlag.doNotQueue},
      );
      if (reply != DBusRequestNameReply.primaryOwner &&
          reply != DBusRequestNameReply.alreadyOwner) {
        // Un'altra Crocuta aperta: il desktop parla con lei.
        await client.close();
        return;
      }
      _client = client;
      _object = object;
    } catch (e) {
      debugPrint('mpris: niente bus di sessione ($e)');
    }
  }

  /// Lo stato di adesso, come lo manda il player.
  void update(MprisState state) => _object?.update(state);

  /// Niente in riproduzione.
  void clear() => _object?.update(const MprisState.stopped());

  Future<void> dispose() async {
    final client = _client;
    _client = null;
    _object = null;
    _starting = null;
    await client?.close();
  }
}

/// Quello che il desktop mostra del brano.
@immutable
class MprisState {
  final String? trackId;
  final String title;
  final String artist;
  final String? artworkUrl;
  final bool playing;
  final Duration position;
  final Duration duration;
  final bool hasNext;
  final bool hasPrevious;

  const MprisState({
    required this.trackId,
    required this.title,
    required this.artist,
    required this.artworkUrl,
    required this.playing,
    required this.position,
    required this.duration,
    required this.hasNext,
    required this.hasPrevious,
  });

  const MprisState.stopped()
    : trackId = null,
      title = '',
      artist = '',
      artworkUrl = null,
      playing = false,
      position = Duration.zero,
      duration = Duration.zero,
      hasNext = false,
      hasPrevious = false;

  String get status => trackId == null
      ? 'Stopped'
      : playing
      ? 'Playing'
      : 'Paused';
}

/// L'id del brano come lo vuole MPRIS: un percorso D-Bus, quindi solo
/// lettere, cifre e trattini bassi.
@visibleForTesting
DBusObjectPath mprisTrackPath(String? id) {
  if (id == null) {
    return DBusObjectPath('/org/mpris/MediaPlayer2/TrackList/NoTrack');
  }
  final safe = id.codeUnits.map((c) {
    final ok =
        (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
    return ok ? String.fromCharCode(c) : '_${c.toRadixString(16)}';
  }).join();
  return DBusObjectPath('/dev/riccardo/crocuta/track/t$safe');
}

/// I metadati MPRIS di [s]: titolo, artista, durata in microsecondi e
/// copertina.
@visibleForTesting
Map<String, DBusValue> mprisMetadata(MprisState s) {
  if (s.trackId == null) {
    return {'mpris:trackid': mprisTrackPath(null)};
  }
  return {
    'mpris:trackid': mprisTrackPath(s.trackId),
    'xesam:title': DBusString(s.title),
    'xesam:artist': DBusArray.string([s.artist]),
    if (s.duration > Duration.zero)
      'mpris:length': DBusInt64(s.duration.inMicroseconds),
    if (s.artworkUrl != null && s.artworkUrl!.isNotEmpty)
      'mpris:artUrl': DBusString(s.artworkUrl!),
  };
}

const _root = 'org.mpris.MediaPlayer2';
const _player = 'org.mpris.MediaPlayer2.Player';

class _MprisObject extends DBusObject {
  final Mpris owner;
  MprisState _state = const MprisState.stopped();
  DateTime _stamp = DateTime.now();

  _MprisObject(this.owner) : super(DBusObjectPath('/org/mpris/MediaPlayer2'));

  /// Dove e' il brano adesso: l'ultima posizione ricevuta, piu' il tempo
  /// passato se suona. Il desktop la chiede quando vuole, non quando arriva.
  Duration get _position {
    final s = _state;
    if (!s.playing) return s.position;
    final p = s.position + DateTime.now().difference(_stamp);
    return s.duration > Duration.zero && p > s.duration ? s.duration : p;
  }

  void update(MprisState next) {
    final before = _state;
    final expected = _position;
    _state = next;
    _stamp = DateTime.now();
    final changed = <String, DBusValue>{};
    if (next.trackId != before.trackId ||
        next.title != before.title ||
        next.artist != before.artist ||
        next.artworkUrl != before.artworkUrl ||
        next.duration != before.duration) {
      changed['Metadata'] = DBusDict.stringVariant(mprisMetadata(next));
    }
    if (next.status != before.status) {
      changed['PlaybackStatus'] = DBusString(next.status);
    }
    if (next.hasNext != before.hasNext) {
      changed['CanGoNext'] = DBusBoolean(next.hasNext);
    }
    if (next.hasPrevious != before.hasPrevious) {
      changed['CanGoPrevious'] = DBusBoolean(next.hasPrevious);
    }
    final canPlay = next.trackId != null;
    if (canPlay != (before.trackId != null)) {
      changed['CanPlay'] = DBusBoolean(canPlay);
      changed['CanPause'] = DBusBoolean(canPlay);
      changed['CanSeek'] = DBusBoolean(canPlay);
    }
    if (changed.isNotEmpty && client != null) {
      unawaited(emitPropertiesChanged(_player, changedProperties: changed));
    }
    // Un salto nel brano (non il tempo che scorre): il desktop sposta la
    // sua barra solo se glielo si dice.
    if (next.trackId == before.trackId &&
        next.trackId != null &&
        (next.position - expected).abs() > const Duration(milliseconds: 1500) &&
        client != null) {
      unawaited(
        emitSignal(_player, 'Seeked', [
          DBusInt64(next.position.inMicroseconds),
        ]),
      );
    }
  }

  Map<String, DBusValue> _rootProperties() => {
    'CanQuit': const DBusBoolean(false),
    'CanRaise': const DBusBoolean(false),
    'HasTrackList': const DBusBoolean(false),
    'Identity': const DBusString('Crocuta'),
    'DesktopEntry': const DBusString('dev.riccardo.crocuta'),
    'SupportedUriSchemes': DBusArray.string(const []),
    'SupportedMimeTypes': DBusArray.string(const []),
  };

  Map<String, DBusValue> _playerProperties() {
    final s = _state;
    final some = s.trackId != null;
    return {
      'PlaybackStatus': DBusString(s.status),
      'Rate': const DBusDouble(1),
      'MinimumRate': const DBusDouble(1),
      'MaximumRate': const DBusDouble(1),
      'Metadata': DBusDict.stringVariant(mprisMetadata(s)),
      'Volume': const DBusDouble(1),
      'Position': DBusInt64(_position.inMicroseconds),
      'CanGoNext': DBusBoolean(s.hasNext),
      'CanGoPrevious': DBusBoolean(s.hasPrevious),
      'CanPlay': DBusBoolean(some),
      'CanPause': DBusBoolean(some),
      'CanSeek': DBusBoolean(some),
      'CanControl': const DBusBoolean(true),
    };
  }

  void _seekTo(Duration to) {
    final d = _state.duration;
    var t = to < Duration.zero ? Duration.zero : to;
    if (d > Duration.zero && t > d) t = d;
    owner.onCommand('seek', t.inMilliseconds / 1000);
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface == _root) {
      switch (call.name) {
        case 'Raise':
        case 'Quit':
          return DBusMethodSuccessResponse();
      }
    } else if (call.interface == _player) {
      switch (call.name) {
        case 'Play':
          if (!_state.playing) owner.onCommand('toggle', null);
          return DBusMethodSuccessResponse();
        case 'Pause':
        case 'Stop':
          if (_state.playing) owner.onCommand('pause', null);
          return DBusMethodSuccessResponse();
        case 'PlayPause':
          owner.onCommand('toggle', null);
          return DBusMethodSuccessResponse();
        case 'Next':
          owner.onCommand('next', null);
          return DBusMethodSuccessResponse();
        case 'Previous':
          owner.onCommand('previous', null);
          return DBusMethodSuccessResponse();
        case 'Seek':
          final offset = call.values.firstOrNull;
          if (offset is DBusInt64) {
            _seekTo(_position + Duration(microseconds: offset.value));
          }
          return DBusMethodSuccessResponse();
        case 'SetPosition':
          // Vale solo per il brano di adesso: un comando arrivato tardi,
          // per quello di prima, non sposta quello nuovo.
          if (call.values.length == 2 &&
              call.values[0] == mprisTrackPath(_state.trackId) &&
              call.values[1] is DBusInt64) {
            _seekTo(
              Duration(microseconds: (call.values[1] as DBusInt64).value),
            );
          }
          return DBusMethodSuccessResponse();
        case 'OpenUri':
          return DBusMethodErrorResponse.notSupported();
      }
    }
    return DBusMethodErrorResponse.unknownMethod();
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    final props = interface == _root
        ? _rootProperties()
        : interface == _player
        ? _playerProperties()
        : null;
    final value = props?[name];
    if (value == null) return DBusMethodErrorResponse.unknownProperty();
    return DBusGetPropertyResponse(value);
  }

  @override
  Future<DBusMethodResponse> setProperty(
    String interface,
    String name,
    DBusValue value,
  ) async {
    // Volume, velocita', ripetizione: dal desktop non si cambiano.
    return DBusMethodErrorResponse.propertyReadOnly();
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async {
    if (interface == _root) {
      return DBusGetAllPropertiesResponse(_rootProperties());
    }
    if (interface == _player) {
      return DBusGetAllPropertiesResponse(_playerProperties());
    }
    return DBusGetAllPropertiesResponse({});
  }

  @override
  List<DBusIntrospectInterface> introspect() {
    DBusIntrospectMethod method(
      String name, [
      List<(String, String)> args = const [],
    ]) => DBusIntrospectMethod(
      name,
      args: [
        for (final (sig, n) in args)
          DBusIntrospectArgument(
            DBusSignature(sig),
            DBusArgumentDirection.in_,
            name: n,
          ),
      ],
    );
    DBusIntrospectProperty prop(String name, String sig) =>
        DBusIntrospectProperty(
          name,
          DBusSignature(sig),
          access: DBusPropertyAccess.read,
        );
    return [
      DBusIntrospectInterface(
        _root,
        methods: [method('Raise'), method('Quit')],
        properties: [
          prop('CanQuit', 'b'),
          prop('CanRaise', 'b'),
          prop('HasTrackList', 'b'),
          prop('Identity', 's'),
          prop('DesktopEntry', 's'),
          prop('SupportedUriSchemes', 'as'),
          prop('SupportedMimeTypes', 'as'),
        ],
      ),
      DBusIntrospectInterface(
        _player,
        methods: [
          method('Next'),
          method('Previous'),
          method('Pause'),
          method('PlayPause'),
          method('Stop'),
          method('Play'),
          method('Seek', [('x', 'Offset')]),
          method('SetPosition', [('o', 'TrackId'), ('x', 'Position')]),
          method('OpenUri', [('s', 'Uri')]),
        ],
        signals: [
          DBusIntrospectSignal(
            'Seeked',
            args: [
              DBusIntrospectArgument(
                DBusSignature('x'),
                DBusArgumentDirection.out,
                name: 'Position',
              ),
            ],
          ),
        ],
        properties: [
          prop('PlaybackStatus', 's'),
          prop('Rate', 'd'),
          prop('MinimumRate', 'd'),
          prop('MaximumRate', 'd'),
          prop('Metadata', 'a{sv}'),
          prop('Volume', 'd'),
          prop('Position', 'x'),
          prop('CanGoNext', 'b'),
          prop('CanGoPrevious', 'b'),
          prop('CanPlay', 'b'),
          prop('CanPause', 'b'),
          prop('CanSeek', 'b'),
          prop('CanControl', 'b'),
        ],
      ),
    ];
  }
}
