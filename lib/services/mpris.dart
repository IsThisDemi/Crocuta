import 'dart:async';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';

/// Crocuta for the Linux desktop: MPRIS, the voice with which music players
/// talk to the system over D-Bus.
///
/// With this the track shows up in GNOME and KDE's media controls,
/// the keyboard and headphone media keys control it, and
/// `playerctl` sees it too. The twin of NowPlayingController.swift, which
/// on Mac and iPhone does the same with Control Center.
///
/// Without a session bus (a container, a server) it does nothing.
class Mpris {
  /// A command from the desktop: `play`, `pause`, `toggle`, `next`, `previous`,
  /// `seek` (with the position in seconds), as on the other systems.
  final void Function(String command, double? position) onCommand;

  Mpris(this.onCommand);

  static const busName = 'org.mpris.MediaPlayer2.crocuta';

  DBusClient? _client;
  _MprisObject? _object;
  Future<void>? _starting;

  /// Introduces itself on the bus. It can be called several times.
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
        // Another open Crocuta: the desktop talks to that one.
        await client.close();
        return;
      }
      _client = client;
      _object = object;
    } catch (e) {
      debugPrint('mpris: no session bus ($e)');
    }
  }

  /// The current state, as the player sends it.
  void update(MprisState state) => _object?.update(state);

  /// Nothing playing.
  void clear() => _object?.update(const MprisState.stopped());

  Future<void> dispose() async {
    final client = _client;
    _client = null;
    _object = null;
    _starting = null;
    await client?.close();
  }
}

/// What the desktop shows of the track.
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

/// The track id as MPRIS wants it: a D-Bus path, so only
/// letters, digits and underscores.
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

/// The MPRIS metadata of [s]: title, artist, duration in microseconds and
/// cover.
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

  /// Where the track is now: the last position received, plus the time
  /// elapsed if it's playing. The desktop asks when it wants, not when it arrives.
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
    // A jump in the track (not time flowing): the desktop moves its
    // bar only if told.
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
          // Valid only for the current track: a command that arrives late,
          // for the previous one, doesn't move the new one.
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
    // Volume, speed, repeat: they can't be changed from the desktop.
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
