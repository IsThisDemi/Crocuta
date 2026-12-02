import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io' show File;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart' as mk;

import '../models/lyrics.dart';
import '../models/track.dart';
import '../providers.dart';
import 'automix.dart';
import 'beat_analysis.dart' show BeatGrid, beatGridVersion;
import 'beat_pulse.dart';
import 'mix_sync.dart';
import 'track_analyzer.dart';
import 'waveform.dart';
import 'karaoke.dart';
import 'mini_player_window.dart';
import 'mix_choice.dart';
import 'mix_info.dart';
import 'radio_seeds.dart';
import 'shuffle_order.dart';
import 'smart_reorder.dart';
import 'player_state.dart';
import 'stem_service.dart';
import 'stream_proxy.dart';

/// Riverpod notifier that drives playback through media_kit (libmpv).
///
/// libmpv (the engine behind Yattee and Spotube) natively handles the
/// fragmented MP4 / opus streams that YouTube serves, which AVPlayer
/// cannot play.
class PlayerController extends Notifier<PlayerState> {
  // Two alternating players: during the crossfade one plays the tail of the
  // current track while the other has already opened the next one at zero
  // volume and is fading in. With a single player there is no overlap, only
  // a fade-out followed by a fade-in.
  late final mk.Player _a;
  late final mk.Player _b;

  /// The third player: plays the outgoing section rebuilt with separate
  /// vocals and backing, in place of the outgoing track, for the mix.
  late final mk.Player _stem;

  /// The fourth: the incoming section with the vocals waiting for their
  /// turn, for the vocal handover. At the end of the mix it gives the slot
  /// back to the real incoming track, which meanwhile played muted and in time.
  late final mk.Player _stemIn;
  bool _useA = true;

  /// The player that is playing and dictates the state.
  mk.Player get _player => _useA ? _a : _b;

  /// The free one, where the next track is prepared.
  mk.Player get _idle => _useA ? _b : _a;
  final List<StreamSubscription<dynamic>> _subs = [];
  bool _advancing = false;

  /// True while a media is being opened/loaded. The media_kit `completed`
  /// event can fire spuriously around track switches; ignoring it while
  /// loading prevents skipping two songs at once.
  bool _loading = false;

  /// Prevents multiple crossfade triggers for the same track.
  bool _crossfading = false;

  /// Changes on every crossfade started or interrupted.
  ///
  /// Needed because preparing the next track is asynchronous: if you press
  /// another track in the meantime, that preparation arrives anyway and
  /// would swap the players under your choice.
  int _crossfadeGen = 0;

  /// Invalidates the crossfades in progress when a new one starts: without
  /// it, the delayed callbacks of the previous one keep arriving and bring
  /// the volume back to an old value.
  int _fadeToken = 0;

  Timer? _fadeTimer;

  /// The three bands of each player during a mix, in dB (bass, mids,
  /// treble) and the two filters: where the mix curve wants them. Neutral
  /// outside mixes.
  final Map<mk.Player, MixStage> _bands = {};

  /// How AutoMix's filters really are in each player's chain: what the
  /// chain or the last `af-command` told them. It is only reset when the
  /// chain is rebuilt, because that is where libmpv really changes (see
  /// mixFilterCommands).
  final Map<mk.Player, MixFilterState> _applied = {};

  /// By how many semitones each player's track is shifted (see
  /// keyShiftFor): the incoming track of a mix between clashing keys, and
  /// the players that play along with it (its separated sections, the
  /// karaoke backing). It is decided when the track loads and stays until
  /// it ends; a track picked by hand starts without a shift.
  ///
  /// With the shift, mpv's speed is no longer the track's tempo: the chain
  /// label already speeds it up by its ratio. That is why all speeds go
  /// through [_setTempo] and are read with [_tempoOf].
  final Map<mk.Player, int> _keyShift = {};

  /// Makes [p] play at [tempo] seconds of track per second, pitch shift
  /// included.
  Future<void> _setTempo(mk.Player p, double tempo) =>
      p.setRate(mpvSpeedFor(tempo, _keyShift[p] ?? 0));

  /// How many seconds of track [p] plays in one second: its mpv speed over
  /// the shift ratio.
  double _tempoOf(mk.Player p) =>
      p.state.rate * keyShiftRatio(_keyShift[p] ?? 0);

  /// Gives [to] the shift of [from], before its chain is built: a player
  /// that plays next to another must have the same pitch.
  void _copyKeyShift({required mk.Player from, required mk.Player to}) {
    final k = _keyShift[from] ?? 0;
    if (k == 0) {
      _keyShift.remove(to);
    } else {
      _keyShift[to] = k;
    }
  }

  /// The incoming track's level correction: the difference between the two
  /// overlapping sections. It slowly returns to zero after the mix.
  final Map<mk.Player, double> _trimDb = {};
  int _trimToken = 0;

  /// The rhythm analysis of the tracks, for the beat-matched mix.
  late final TrackAnalyzer _analyzer = TrackAnalyzer(
    storage: ref.read(storageServiceProvider),
    fileFor: ref.read(songPreloaderProvider).fileFor,
  );

  /// The music of the track being played, for the blobs, which move with
  /// it like a visualizer (see [beatPulse]). Null until the track has been
  /// analysed.
  BeatPulse? _pulse;
  String? _pulseFor;
  String? _pulseAskedFor;

  /// True when [_pulse] is already the best possible for the track: the
  /// latest version's grid, with its envelope if there is one.
  bool _pulseFinal = false;
  DateTime _pulseLookedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// How the blobs move at this instant.
  ///
  /// The blobs' clock asks for it on every frame, so no work: the position
  /// of the last update plus the time elapsed since then, at the speed the
  /// track plays. Still while paused, while loading, and when the position
  /// has been still for a second (it is buffering even if it says it is
  /// playing): a blob beating on silence is jarring.
  SpotBeat beatPulse() {
    final s = state;
    final p = _pulse;
    if (p == null || !s.isPlaying || s.isLoading) return noSpotBeat;
    if (_pulseFor != s.current?.id) return noSpotBeat;
    final since = DateTime.now().difference(_posAt).inMicroseconds / 1e6;
    if (since > 1) return noSpotBeat;
    return p.at(s.position.inMicroseconds / 1e6 + since * _tempoOf(_player));
  }

  /// Changes [_pulse] and passes it to the Mac mini player, which has its
  /// own blob and moves it by itself: it is sent the whole track, read at
  /// thirty values per second, once only.
  void _setPulse(BeatPulse? p) {
    _pulse = p;
    if (!MiniPlayerWindow.isSupported) return;
    if (p == null) {
      unawaited(MiniPlayerWindow.clearMusic());
      return;
    }
    const rate = 30.0;
    final n = ((p.grid.musicEnd + 1) * rate).ceil();
    final pulse = Float32List(n),
        snap = Float32List(n),
        energy = Float32List(n);
    for (var i = 0; i < n; i++) {
      final m = p.at(i / rate);
      pulse[i] = m.pulse;
      snap[i] = m.snap;
      energy[i] = m.energy;
    }
    unawaited(
      MiniPlayerWindow.setMusic(
        rate: rate,
        pulse: pulse,
        snap: snap,
        energy: energy,
      ),
    );
  }

  /// Keeps [_pulse] on the track being played. Runs on every position
  /// update, so it returns right away when there is nothing to do.
  ///
  /// The analysis is AutoMix's. With AutoMix off the track is not analysed
  /// on its own: it is done here, after the first seconds so as not to steal
  /// bandwidth from the stream start. It costs a download of the track if
  /// it was streaming, once only: the analysis stays saved. A grid from an
  /// older version, without an envelope, will do in the meantime: the blobs
  /// beat on the grid until the new analysis is ready.
  void _watchPulse() {
    final cur = state.current;
    if (cur == null || ref.read(spotsMusicProvider) <= 0) return;
    final now = DateTime.now();
    if (_pulseFor != cur.id) {
      _pulseFor = cur.id;
      _setPulse(null);
      _pulseFinal = false;
      _pulseLookedAt = DateTime.fromMillisecondsSinceEpoch(0);
    }
    if (_pulseFinal) return;
    if (now.difference(_pulseLookedAt) < const Duration(seconds: 3)) return;
    _pulseLookedAt = now;
    final service = ref.read(youtubeServiceProvider);
    final audioId = service.knownAudioId(cur.id);
    final grid = _analyzer.known(audioId, minVersion: 4);
    if (grid != null && _pulse?.grid != grid) _setPulse(BeatPulse(grid));
    if (grid != null && grid.version >= beatGridVersion) {
      _pulseFinal = true;
      final id = cur.id;
      unawaited(
        _analyzer.envelopeFor(audioId).then((env) {
          if (env != null && _pulseFor == id) {
            _setPulse(BeatPulse(grid, envelope: env));
          }
        }),
      );
      return;
    }
    if (_pulseAskedFor == cur.id ||
        state.position < const Duration(seconds: 3)) {
      return;
    }
    _pulseAskedFor = cur.id;
    unawaited(_ensureAnalyzed(cur));
  }

  String? _waveFor;
  bool _waveFinal = false;
  DateTime _waveLookedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Keeps [waveformProvider] on the track being played: the seek bar's
  /// wave.
  ///
  /// It comes from the analysis, which AutoMix or the music-timed blobs
  /// run; if it is not there yet it is requested, after the first seconds,
  /// as [_watchPulse] does. Until it arrives the bar shows a flat wave.
  void _watchWave() {
    final cur = state.current;
    if (cur == null) return;
    final now = DateTime.now();
    if (_waveFor != cur.id) {
      _waveFor = cur.id;
      _waveFinal = false;
      _waveLookedAt = DateTime.fromMillisecondsSinceEpoch(0);
      final shown = ref.read(waveformProvider);
      if (shown != null && shown.trackId != cur.id) {
        ref.read(waveformProvider.notifier).state = null;
      }
    }
    if (_waveFinal) return;
    if (now.difference(_waveLookedAt) < const Duration(seconds: 2)) return;
    _waveLookedAt = now;
    final service = ref.read(youtubeServiceProvider);
    final grid = _analyzer.known(service.knownAudioId(cur.id), minVersion: 4);
    if (grid != null) {
      _waveFinal = true;
      final levels = waveformOf(grid);
      if (levels.isNotEmpty) {
        ref.read(waveformProvider.notifier).state = (
          trackId: cur.id,
          levels: levels,
        );
      }
      // Then the hits, from the envelope, which lives in a file of its own.
      final id = cur.id;
      unawaited(
        _analyzer.envelopeFor(service.knownAudioId(id)).then((env) {
          if (env == null || _waveFor != id) return;
          final full = waveformOf(grid, envelope: env);
          if (full.isEmpty) return;
          ref.read(waveformProvider.notifier).state = (
            trackId: id,
            levels: full,
          );
        }),
      );
      return;
    }
    if (_pulseAskedFor == cur.id ||
        state.position < const Duration(seconds: 3)) {
      return;
    }
    _pulseAskedFor = cur.id;
    unawaited(_ensureAnalyzed(cur));
  }

  /// Separates vocals and backing of the section the outgoing track will
  /// play in the mix.
  late final StemService _stemService = StemService(
    fileFor: ref.read(songPreloaderProvider).fileFor,
  );

  /// Karaoke: the separated backings of the tracks, and the fifth player
  /// that plays the current track's backing alongside it.
  ///
  /// Alongside, not instead: the vocals are adjusted by mixing the two. The
  /// track at volume a, the backing at 1 - a: the sum is the backing plus a
  /// times the vocals, so a = 1 is the track as it is and a = 0 the backing
  /// alone. The volume goes through _vol like any other, so crossfades,
  /// preamp and aligned volume apply to the backing too.
  late final KaraokeBases _bases = KaraokeBases(_stemService);
  late final mk.Player _base;
  bool _karaokeOn = false;

  /// The vocals at this instant: it follows the chosen level, but entering
  /// and leaving karaoke it gets there in a ramp instead of all at once.
  double _voiceNow = 1;
  Timer? _voiceRamp;
  DateTime _karaokeCheck = DateTime.fromMillisecondsSinceEpoch(0);

  /// The last level requested for each player, before gains and karaoke:
  /// it is needed to redistribute it when the vocals change.
  final Map<mk.Player, double> _level = {};

  /// The separated section ready for the paced mix, and whether it is
  /// loaded on the third player. One separation at a time: the queue lines
  /// them up.
  File? _stemFile;
  bool _stemLoaded = false;

  /// The same for the incoming track, when there is a vocal handover.
  File? _stemInFile;
  bool _stemInLoaded = false;
  Future<void> _stemQueue = Future.value();

  /// The tracks added by the radio: even with shuffle they stay at the
  /// end, after the collection, in their own order.
  final Set<String> _radioIds = {};

  /// The radio of the seed track in use, still to be consumed: YouTube
  /// sends about fifty per track, and before only five were taken and the
  /// rest thrown away.
  final List<Track> _radioPool = [];

  /// The tracks already used as a seed, and those of the radio listened
  /// to the end, which can become one (see radio_seeds).
  final Set<String> _radioSeedsUsed = {};
  final Set<String> _radioLiked = {};

  /// The collection in the order it had before shuffle, to restore it
  /// that way when it is turned off. Null if it is not known (a session
  /// resumed after a restart).
  Map<String, int>? _unshuffled;

  /// How many tracks still have to play before the end of the queue.
  int _remaining() => state.queue.length - state.currentIndex - 1;

  /// The index of the next track, the same for whoever prepares the mix and
  /// whoever then advances: the next in the queue, or the start again with
  /// repeat. Past the queue there is none in the queue: the radio adds it.
  int _upcomingIndex() {
    final s = state;
    final q = s.queue;
    final i = s.currentIndex + 1;
    if (i >= q.length && s.repeat == RepeatMode.all && q.isNotEmpty) return 0;
    return i;
  }

  /// The queue with what comes after the current track shuffled.
  List<Track> _shuffled(List<Track> queue, int current) {
    final upcoming = shuffleUpcoming(
      queue.sublist(current + 1),
      isRadio: (t) => _radioIds.contains(t.id),
    );
    return [...queue.sublist(0, current + 1), ...upcoming];
  }

  /// The planned beat-matched mix between the playing track and the next,
  /// and how far along it is: incoming track loaded and paused, start armed.
  BeatMixPlan? _beatPlan;
  String? _beatPlanKey;
  bool _beatLoading = false;
  bool _beatReady = false;
  Timer? _beatStartTimer;

  /// The last position of each player and when it arrived: to start the
  /// incoming track on the beat we need to know where the outgoing one is
  /// to the millisecond, not as of the last update.
  final Map<mk.Player, Duration> _posOf = {};
  DateTime _posAt = DateTime.now();

  /// When the last position of each player arrived: the tempo check during
  /// the mix compares two players, and their positions arrive in jumps and
  /// at different times. Without counting the time elapsed since each, the
  /// jump itself looked like a drift.
  final Map<mk.Player, DateTime> _posStampOf = {};

  /// Where [p] is now, in seconds of its file: the last position that
  /// arrived plus the time elapsed since then, at the speed it plays.
  /// Null if no position has arrived yet after [after] (the earlier one is
  /// from when it was stopped) or if the last one is more than a quarter of
  /// a second old: a player that does not update cannot be guessed.
  double? _posNow(mk.Player p, {required DateTime after}) {
    final pos = _posOf[p];
    final at = _posStampOf[p];
    if (pos == null || at == null || at.isBefore(after)) return null;
    final since = DateTime.now().difference(at).inMicroseconds / 1e6;
    if (since > 0.25) return null;
    return pos.inMicroseconds / 1e6 + since * _tempoOf(p);
  }

  /// How long before the beat the incoming track must be played: a paused
  /// player takes a moment to bring the sound out, measured over 200 ms.
  /// It is refined on every mix with the offset found at the first check.
  double _playLead = 0.2;

  /// The gradual return to normal speed after a beat-matched mix.
  int _rateToken = 0;

  /// For which track the next one has already been prepared at track end.
  String? _lateWarmFor;

  /// Where the vocals end in the track being played, from the synced lyrics.
  /// It guides the point where AutoMix starts.
  Duration? _vocalsEnd;
  String? _vocalsFor;

  /// The starts of the lines of the playing track's lyrics, in seconds.
  List<double> _vocalLines = const [];

  /// For which track the lyrics search has finished, found or not. The
  /// beat-matched mix waits for it: planned earlier, it started over the
  /// vocals ("Girl Like Me" was mixed at 2:08, twelve seconds before the
  /// last verse).
  String? _vocalsDoneFor;

  /// Where the next track starts singing, to end the mix earlier: two
  /// voices together are the worst mix, even on this verse.
  final Map<String, Duration?> _vocalsStartOf = {};

  /// Set by [restoreSession]; consumed by the first play. While it is set
  /// the state describes a track that is not actually open yet.
  Duration? _pendingResume;

  /// Throttle for the position listener, the only high-frequency writer.
  DateTime _lastPersist = DateTime.fromMillisecondsSinceEpoch(0);

  /// True once a restore has run, so persisting can't write an empty state
  /// over a saved session before it has been read back.
  bool _restored = false;

  /// How many times the current track has been reloaded after a premature
  /// stream end (YouTube truncates streams to ~1 MiB when it flags the
  /// client; a fresh URL / different format often serves the full song).
  int _retryCount = 0;

  /// Timestamp when the current track started playing (for stats).
  DateTime? _playStartedAt;

  /// How long the track has really played, pauses excluded. Before, the
  /// listening was the clock time between start and end: a track left
  /// paused overnight counted tens of hours.
  Duration _listened = Duration.zero;
  DateTime? _playingSince;

  /// The last track id for which we recorded stats (avoid double-counting).
  String? _lastStatsTrackId;

  /// Whether we're currently fetching radio tracks (to avoid duplicates).
  bool _radioFetching = false;

  /// The underlying media_kit player (used e.g. by the EQ controller
  /// to set libmpv properties).
  mk.Player get rawPlayer => _player;

  // Now Playing sync (iOS lock screen / Control Center).
  String? _npTrackId;
  bool _npPlaying = false;
  DateTime _npLastSync = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  PlayerState build() {
    _a = mk.Player();
    _b = mk.Player();
    _stem = mk.Player();
    _stemIn = mk.Player();
    _base = mk.Player();
    for (final p in [_stem, _stemIn, _base]) {
      _subs.add(
        p.stream.position.listen((pos) {
          _posOf[p] = pos;
          _posStampOf[p] = DateTime.now();
        }),
      );
    }

    final nowPlaying = ref.read(nowPlayingProvider);
    nowPlaying.listen();
    nowPlaying.onRemoteCommand = (command, position) {
      switch (command) {
        // System play and pause state the wanted state, not "toggle": the
        // Android notification or headphones can repeat a play.
        case 'play':
          if (!state.isPlaying) toggle();
        case 'toggle':
          toggle();
        case 'pause':
          _player.pause();
        case 'next':
          next();
        case 'previous':
          previous();
        case 'seek':
          if (position != null) {
            seek(Duration(milliseconds: (position * 1000).round()));
          }
      }
    };

    _attachListeners(_a);
    _attachListeners(_b);

    // Turning the radio on must fill the queue right away: without this the
    // Queue page stayed empty until the next track change.
    ref.listen<bool>(radioProvider, (_, on) {
      if (on) _topUpRadio();
    });

    ref.onDispose(() {
      _fadeTimer?.cancel();
      nowPlaying.onRemoteCommand = null;
      for (final s in _subs) {
        s.cancel();
      }
      _a.dispose();
      _b.dispose();
      _stem.dispose();
      _stemIn.dispose();
      _voiceRamp?.cancel();
      _base.dispose();
    });

    return const PlayerState();
  }

  /// Pushes the current state to the OS Now Playing widget, throttled to
  /// ~2s (position ticks fire often) and always on track/play-state change.
  void _syncNowPlaying() {
    final s = state;
    final track = s.current;
    if (track == null) return;
    final now = DateTime.now();
    final trackChanged = _npTrackId != track.id;
    final playingChanged = _npPlaying != s.isPlaying;
    if (!trackChanged &&
        !playingChanged &&
        now.difference(_npLastSync) < const Duration(seconds: 2)) {
      return;
    }
    _npTrackId = track.id;
    _npPlaying = s.isPlaying;
    _npLastSync = now;
    ref
        .read(nowPlayingProvider)
        .update(
          track: track,
          isPlaying: s.isPlaying,
          position: s.position,
          duration: s.duration,
          hasNext:
              s.currentIndex < s.queue.length - 1 ||
              s.repeat == RepeatMode.all ||
              ref.read(radioProvider),
        );
  }

  /// Plays a single track, optionally replacing the whole queue.
  ///
  /// The current index is set to the position of [track] inside the queue so
  /// the Now Playing info (mini player / full player) shows the tapped song
  /// and not always the first one.
  Future<void> playTrack(
    Track track, {
    List<Track>? queue,
    Duration? startAt,
  }) async {
    _dropPreview();
    _abortCrossfade();
    _retryCount = 0;
    var q = queue ?? [track];
    var index = q.indexWhere((t) => t.id == track.id);
    // A new queue starts from zero: no radio. With shuffle on, the tapped
    // track plays and then all the others of the collection, shuffled
    // (even those that were before it in the list). The same queue
    // reopened (a retry, a resume) stays as it is.
    if (!identical(q, state.queue)) {
      _radioIds.clear();
      _radioPool.clear();
      _radioSeedsUsed.clear();
      _radioLiked.clear();
      _unshuffled = {for (var i = 0; i < q.length; i++) q[i].id: i};
      if (state.shuffle && index >= 0) {
        q = [
          q[index],
          ...shuffleUpcoming([
            ...q.sublist(0, index),
            ...q.sublist(index + 1),
          ], isRadio: (_) => false),
        ];
        index = 0;
      }
    }
    // copyWith, not a fresh PlayerState: building one from scratch reset
    // shuffle, repeat and crossfade to their defaults on every play. It also
    // meant the crossfade fade-in below could never fire, because it reads
    // state.crossfadeDuration a few lines after wiping it.
    state = state.copyWith(
      queue: q,
      currentIndex: index >= 0 ? index : 0,
      isLoading: true,
      isPlaying: false,
      position: Duration.zero,
      duration: Duration.zero,
      clearError: true,
    );
    await _loadAndPlay(track, startAt: startAt);
    // Record play start time for stats.
    _playStartedAt = DateTime.now();
    _lastStatsTrackId = track.id;
  }

  /// An artist's station: their best tracks shuffled, and then endless
  /// similar tracks.
  ///
  /// Without their page (the id is missing, or the network) it starts from
  /// [seed], one of their tracks: the radio does the rest, and the station
  /// plays anyway.
  Future<void> playStation({required Track seed, String? artistId}) async {
    var songs = <Track>[];
    if (artistId != null) {
      try {
        final page = await ref
            .read(youtubeServiceProvider)
            .getArtistPage(artistId);
        songs = [...page.topSongs]..shuffle(math.Random());
      } catch (_) {}
    }
    if (songs.isEmpty) songs = [seed];
    // The track first, then the radio: turned on first, it started looking
    // for the similar tracks of the previous track.
    await playTrack(songs.first, queue: songs);
    ref.read(radioProvider.notifier).set(true);
  }

  /// A radio from a track: it plays alone, and then come the similar
  /// tracks, which the radio adds as it goes. Tapped among the favorites it
  /// does not queue the favorites: that is the point.
  Future<void> startRadio(Track track) async {
    await playTrack(track, queue: [track]);
    ref.read(radioProvider.notifier).set(true);
    // Already on from before, the turn-on does not fire: the similar tracks
    // are requested here, now that the track is the right one.
    _topUpRadio();
  }

  /// Smoothly transitions volume from [from] to [to] over [duration].
  /// Constant-power fade.
  ///
  /// Two differences from the previous version, both audible:
  ///
  /// * A single ~16ms timer instead of eleven `Future.delayed` in 40ms
  ///   steps. The steps were the "choppy" noise.
  /// * Cosine/sine curve instead of linear. A linear fade loses about 6 dB
  ///   halfway through the transition, because power and amplitude are in a
  ///   quadratic ratio: it sounds like a volume hole even when the numbers
  ///   run smoothly.
  void _fadeVolume(double from, double to, Duration duration) {
    final token = ++_fadeToken;
    _fadeTimer?.cancel();

    final total = duration.inMilliseconds;
    if (total <= 0) {
      _vol(_player, to);
      return;
    }

    final started = DateTime.now();
    const tick = Duration(milliseconds: 16);

    _fadeTimer = Timer.periodic(tick, (timer) {
      if (token != _fadeToken) {
        timer.cancel();
        return;
      }
      final elapsed = DateTime.now().difference(started).inMilliseconds;
      final t = (elapsed / total).clamp(0.0, 1.0);

      // Sine on the way up, cosine on the way down: the sum of the powers
      // stays constant throughout the transition.
      final shaped = to > from
          ? math.sin(t * math.pi / 2)
          : math.cos(t * math.pi / 2);
      final v = to > from
          ? from + (to - from) * shaped
          : to + (from - to) * shaped;

      _vol(_player, v.clamp(0.0, 100.0));

      if (t >= 1.0) {
        timer.cancel();
        _vol(_player, to);
      }
    });
  }

  /// Brings the volume back to the level chosen by the user, cancelling any
  /// fade in progress. A safety net against permanent silence.
  void _restoreVolume() {
    _fadeToken++;
    _fadeTimer?.cancel();
    _vol(_player, state.volume);
  }

  /// Plays the track at [index] of the current queue.
  Future<void> playAt(int index) async {
    _abortCrossfade();
    // Record stats for the previous track before switching.
    _recordStats();
    _retryCount = 0;
    final q = state.queue;
    if (index < 0 || index >= q.length) return;
    state = state.copyWith(currentIndex: index, isLoading: true);
    await _loadAndPlay(q[index]);
    _playStartedAt = DateTime.now();
    _lastStatsTrackId = q[index].id;
  }

  /// Moves the queue to track [index] without playing it: it will start
  /// from the beginning at the next play. For music videos, which advance
  /// in the queue while the music is stopped: once the video is closed, it
  /// resumes from the track whose video was being watched.
  void cueAt(int index) {
    final q = state.queue;
    if (index < 0 || index >= q.length || index == state.currentIndex) return;
    _abortCrossfade();
    unawaited(_player.pause());
    state = state.copyWith(
      currentIndex: index,
      position: Duration.zero,
      duration: q[index].duration ?? Duration.zero,
      isPlaying: false,
      isLoading: false,
    );
    _pendingResume = Duration.zero;
    _syncNowPlaying();
  }

  /// Adds [track] to the end of the current queue.
  void addToQueue(Track track) {
    state = state.copyWith(queue: [...state.queue, track]);
    _persist(now: true);
  }

  /// Hooks the streams up to a player.
  ///
  /// It registers on both, but every callback returns right away if the
  /// player is not the active one: during the crossfade they play together
  /// and only the outgoing one must dictate position, duration and state
  /// until the swap happens.
  void _attachListeners(mk.Player p) {
    _subs.add(
      p.stream.playing.listen((playing) {
        if (p != _player) return;
        if (_karaokeOn) unawaited(playing ? _base.play() : _base.pause());
        final now = DateTime.now();
        if (playing) {
          _playingSince ??= now;
        } else if (_playingSince != null) {
          _listened += now.difference(_playingSince!);
          _playingSince = null;
        }
        state = state.copyWith(isPlaying: playing);
        _syncNowPlaying();
        _persist(now: true);
      }),
    );
    _subs.add(
      p.stream.buffering.listen((buffering) {
        if (p != _player) return;
        state = state.copyWith(isLoading: buffering);
      }),
    );
    _subs.add(
      p.stream.position.listen((pos) {
        _posOf[p] = pos;
        _posStampOf[p] = DateTime.now();
        if (p != _player) return;
        _posAt = DateTime.now();
        _logClock(p, pos);
        state = state.copyWith(position: pos);
        _syncKaraoke(pos);
        _persist();
        _watchPulse();
        _watchWave();
        // The beat-matched mix, if there is a plan: it handles the transition.
        if (_handleBeatMix(pos)) {
          _syncNowPlaying();
          return;
        }
        _syncNowPlaying();
      }),
    );
    _subs.add(
      p.stream.duration.listen((dur) {
        if (p != _player) return;
        _adoptDuration(dur);
      }),
    );
    _subs.add(
      p.stream.completed.listen((completed) {
        if (p != _player) return;
        // Without !_crossfading, the natural end of the outgoing track made
        // the normal advance start while the other player was already
        // playing the same track: it was heard twice, out of phase.
        if (completed && !_loading && !_crossfading) _onCompleted();
      }),
    );
    _subs.add(
      p.stream.error.listen((e) {
        if (p != _player) return;
        debugPrint('PLAYER ERROR: $e');
        state = state.copyWith(error: 'Player error: $e');
      }),
    );
  }

  /// Every fifteen seconds: where the track is, how long it lasts, at what
  /// speed it goes and how much real time has passed. To understand when a
  /// track lasts longer than the bar says.
  DateTime? _clockAt;
  Duration? _clockPos;
  String? _clockTrack;
  void _logClock(mk.Player p, Duration pos) {
    final now = DateTime.now();
    final id = state.current?.id;
    if (id != _clockTrack) {
      _clockTrack = id;
      _clockAt = now;
      _clockPos = pos;
      return;
    }
    final at = _clockAt;
    if (at == null || now.difference(at) < const Duration(seconds: 15)) {
      return;
    }
    final wall = now.difference(at).inMilliseconds / 1000;
    final moved = (pos - (_clockPos ?? pos)).inMilliseconds / 1000;
    debugPrint(
      'clock: ${state.current?.title} at ${pos.inMilliseconds / 1000} s of '
      '${state.duration.inMilliseconds / 1000}, speed '
      '${_tempoOf(p).toStringAsFixed(3)} (mpv ${p.state.rate}, '
      'shift ${_keyShift[p] ?? 0}), '
      'in ${wall.toStringAsFixed(1)} real s advanced by '
      '${moved.toStringAsFixed(1)}, playing ${state.isPlaying}',
    );
    _clockAt = now;
    _clockPos = pos;
  }

  /// The duration of the playing track, from its player.
  void _adoptDuration(Duration dur) {
    final s = state;
    var updated = s.copyWith(duration: dur);
    // The stream knows the real length even when the track arrived from
    // search with duration == null: write it back into the queue (and
    // persist it) so lists show real times after a song has played once.
    final t = s.current;
    if (t != null && dur > Duration.zero && t.duration != dur) {
      final q = [...s.queue];
      q[s.currentIndex] = t.copyWith(duration: dur);
      updated = updated.copyWith(queue: q);
      final storage = ref.read(storageServiceProvider);
      storage.updateFavoriteDuration(t.id, dur);
      storage.saveDuration(t.id, dur);
    }
    state = updated;
    _syncNowPlaying();
  }

  /// A player's filter chain: AutoMix, then the equalizer.
  ///
  /// One chain per player, built here: before, the equalizer wrote it by
  /// itself, and only on the active player, so during a crossfade the
  /// incoming track played without the equalizer and at the end the sound
  /// changed abruptly.
  ///
  /// It needs the libmpv recompiled with the audio filters (see
  /// tool/build_libmpv.sh): media_kit's has only `equalizer`, and with
  /// `highpass` or `ebur128` the chain was rejected and the track did not
  /// play.
  ///
  /// With AutoMix, the three bands for the staged handover and the two
  /// sweep filters, neutral until needed. Always present, so the mix moves
  /// them with a command without rebuilding the chain, which, rebuilt,
  /// makes a click. At the head, if the track is pitch-shifted, the two
  /// `format`s of the shift (see keyShiftChain).
  String _chainFor(mk.Player p) => playerFilterChain(
    automix: state.automix,
    stage: _bands[p] ?? MixStage.flat,
    keyShift: _keyShift[p] ?? 0,
    eq: ref.read(eqProvider).filterChain,
  );

  Future<void> _applyChain(mk.Player p) async {
    try {
      final native = p.platform;
      if (native is! mk.NativePlayer) return;
      _applied[p] = MixFilterState.of(_bands[p] ?? MixStage.flat);
      await native.setProperty('af', _chainFor(p));
    } catch (e) {
      developer.log('filters not applied: $e');
    }
  }

  /// A player's gain, in dB: the equalizer's preamp plus, with AutoMix,
  /// the alignment between the two sections of the mix.
  ///
  /// No more normalisation with the volume declared by YouTube: it removed
  /// up to twelve decibels from loud tracks and left others full, and the
  /// volume jumped more than it evened out.
  ///
  /// They go through the player's volume and not through a filter: they
  /// change on every track and every preamp touch, and a filter would have
  /// to be rebuilt every time, with the click that follows.
  double _gainDb(mk.Player p) {
    final eq = ref.read(eqProvider);
    return (eq.enabled ? eq.preamp : 0) +
        (state.automix ? (_trimDb[p] ?? 0) : 0);
  }

  /// Sets a player's volume, with its gain. All fades go through here: so
  /// preamp and aligned volume also apply halfway through a transition.
  Future<void> _vol(mk.Player p, double v) {
    _level[p] = v;
    final g = math.pow(10, _gainDb(p) / 20);
    if (p == _player && _karaokeOn) {
      // The level is split between track and backing: see _bases.
      final a = _voiceNow;
      unawaited(_base.setVolume((v * (1 - a) * g).clamp(0.0, _volumeMax)));
      return p.setVolume((v * a * g).clamp(0.0, _volumeMax));
    }
    return p.setVolume((v * g).clamp(0.0, _volumeMax));
  }

  /// mpv's volume ceiling: 100 is the file's volume, above it amplifies.
  /// Raised so that a positive preamp can exist.
  static const double _volumeMax = 400;

  /// Reapplies filters and gains to both players: the equalizer or
  /// AutoMix changed.
  Future<void> refreshFilters() async {
    for (final p in [_a, _b, _stem, _stemIn, _base]) {
      try {
        final native = p.platform;
        if (native is mk.NativePlayer) {
          await native.setProperty('volume-max', '$_volumeMax');
        }
      } catch (_) {}
      await _applyChain(p);
    }
    // The volume of the playing player, with the new gain. Not during a
    // mix: there the transition is moving the volumes.
    if (!_crossfading) await _vol(_player, state.volume);
  }

  static const _flat = MixStage.flat;

  /// Moves a player's bands and filters while it plays: only what has
  /// moved enough to be heard, compared with what the player really has
  /// (see mixFilterCommands).
  Future<void> _setBands(mk.Player p, MixStage stage) async {
    _bands[p] = stage;
    if (!state.automix) return;
    final native = p.platform;
    if (native is! mk.NativePlayer) return;
    final step = mixFilterCommands(
      _applied[p] ?? MixFilterState.of(_flat),
      stage,
    );
    _applied[p] = step.applied;
    for (final cmd in step.commands) {
      try {
        await native.command(cmd);
      } catch (_) {}
    }
  }

  /// After the mix the level correction returns to zero at half a decibel
  /// per second: slow enough not to be heard, as in kumone.
  Future<void> _glideTrim(mk.Player p) async {
    final token = ++_trimToken;
    while ((_trimDb[p] ?? 0).abs() > 0.05) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (token != _trimToken || p != _player) return;
      final v = _trimDb[p] ?? 0;
      _trimDb[p] = v > 0 ? math.max(0, v - 0.1) : math.min(0, v + 0.1);
      if (!_crossfading) await _vol(p, state.volume);
    }
    _trimDb.remove(p);
  }

  /// Before opening a track: its aligned volume and, if it does not enter
  /// a mix, the bass opened. The cut for the mix is decided by whoever
  /// prepares the mix, before calling the load.
  ///
  /// [keyShift] is the pitch shift the track will play with, always decided
  /// here, on every load: a player that had been the shifted incoming
  /// track of a mix does not pass it on to the next track.
  Future<void> _prepareFilters(
    mk.Player p,
    String audioId, {
    required bool silent,
    int keyShift = 0,
  }) async {
    if (!silent) {
      _bands.remove(p);
      _trimDb.remove(p);
      // A track picked by hand stops the speed ramp in progress.
      _rateToken++;
    }
    if (keyShift == 0) {
      _keyShift.remove(p);
    } else {
      _keyShift[p] = keyShift;
    }
    // Every track starts at its own speed: a player that had been the
    // incoming track of a beat-matched mix may have stayed sped up. The
    // beat-matched mix resets it after loading.
    await _setTempo(p, 1.0);
    await _applyChain(p);
  }

  /// Reads where the vocals end, from the lyrics, when AutoMix is on.
  Future<void> _loadVocalsEnd(Track track) async {
    if (!state.automix || _vocalsFor == track.id) return;
    _vocalsFor = track.id;
    _vocalsEnd = null;
    _vocalLines = const [];
    try {
      final lyrics = await lyricsFor(
        ref,
        title: track.title,
        artist: track.author,
      );
      if (_vocalsFor == track.id) {
        _vocalsEnd = vocalsEndOf(lyrics);
        // Where each line starts, that is, where the previous one ends:
        // that is where the vocals can pass to the incoming track without
        // cutting anything.
        _vocalLines = [
          for (final l in lyrics?.lines ?? const <LyricsLine>[])
            l.time.inMilliseconds / 1000,
        ];
      }
    } catch (_) {}
    if (_vocalsFor == track.id) _vocalsDoneFor = track.id;
  }

  /// The offsets between where the incoming track should be and where it
  /// is, measured during the last beat-matched mix, in seconds. For checks.
  @visibleForTesting
  final List<double> debugDrift = [];

  /// The plan of the beat-matched mix in force, for checks.
  @visibleForTesting
  BeatMixPlan? get debugBeatPlan => _beatPlan;

  /// For which "playing track > next" pair the analysis has already been
  /// requested.
  String? _gridsKey;

  /// Requests the analysis of the playing track and the next, if on disk.
  void _requestGrids() {
    if (!state.automix) return;
    final s = state;
    final service = ref.read(youtubeServiceProvider);
    // The next track's lyrics: that tells when it starts singing.
    final ni = _upcomingIndex();
    _gridsKey = '${s.current?.id}>${ni < s.queue.length ? s.queue[ni].id : ''}';
    if (ni < s.queue.length) {
      final next = s.queue[ni];
      if (!_vocalsStartOf.containsKey(next.id)) {
        unawaited(() async {
          Duration? start;
          try {
            start = vocalsStartOf(
              await service.getLyrics(title: next.title, artist: next.author),
            );
          } catch (_) {}
          _vocalsStartOf[next.id] = start;
        }());
      }
    }
    for (final i in [s.currentIndex, ni]) {
      if (i < 0 || i >= s.queue.length) continue;
      unawaited(_ensureAnalyzed(s.queue[i]));
    }
  }

  /// Downloads the track, if not already there, and analyses it.
  ///
  /// With AutoMix on, also the track playing in streaming: analysis and
  /// vocal separation work on files, and without that the first track,
  /// picked by hand, would never have mixed with the second. It is the
  /// bandwidth price of an AutoMix that is always there, instead of only
  /// sometimes.
  Future<void> _ensureAnalyzed(Track track) async {
    try {
      final service = ref.read(youtubeServiceProvider);
      final id = await service.audioIdFor(track.id);
      await ref.read(songPreloaderProvider).ensureDownloaded(id);
      await _analyzer.gridFor(id);
    } catch (_) {}
  }

  /// The plan of the beat-matched mix between the playing track and the
  /// next, if both are analysed and their tempos can be matched.
  BeatMixPlan? _beatPlanNow() {
    final s = state;
    final cur = s.current;
    if (!s.automix || cur == null) return null;
    final ni = _upcomingIndex();
    if (ni >= s.queue.length) return null;
    final next = s.queue[ni];
    // A transition set by hand in the mix editor (mix_choice.dart).
    final choice = ref.read(mixChoicesProvider.notifier).of(cur.id, next.id);
    // The next track of the same album is not mixed, unless you set the
    // transition yourself.
    if (cur.albumId != null && next.albumId == cur.albumId && choice.isAuto) {
      return null;
    }
    final late = _lateFor == cur.id ? _lateFrom : null;
    // The choice is part of the key: changed in the editor while the song
    // plays, the plan is made again before the mix starts.
    final key =
        '${cur.id}>${next.id}${late == null ? '' : '@$late'}'
        '${choice.isAuto ? '' : '#${choice.hashCode}'}';
    if (_beatPlanKey == key) return _beatPlan;
    if (_vocalsDoneFor != cur.id) return null;
    if (!_vocalsStartOf.containsKey(next.id)) return null;
    final service = ref.read(youtubeServiceProvider);
    final a = _analyzer.known(service.knownAudioId(cur.id));
    final b = _analyzer.known(service.knownAudioId(next.id));
    if (a == null || b == null) return null;
    _beatPlanKey = key;
    _beatLoading = false;
    _beatReady = false;
    final vocals = _vocalsFor == cur.id ? _vocalsEnd : null;
    final plan = planBeatMix(
      // The outgoing one is looked at from the end, the incoming from the
      // start: each with the grid of the section that plays in the mix.
      out: a.outro,
      incoming: b,
      vocalsEnd: vocals == null ? null : vocals.inMilliseconds / 1000,
      inVocalsStart: switch (_vocalsStartOf[next.id]) {
        final d? => d.inMilliseconds / 1000,
        null => null,
      },
      outLines: _vocalsFor == cur.id ? _vocalLines : const [],
      stems: true,
      notBefore: late,
      // The playing track may itself be shifted, by the mix that brought
      // it: its key is the one that is heard.
      outKeyShift: _keyShift[_player] ?? 0,
      choice: choice,
    );
    if (plan != null) {
      debugPrint(
        describeBeatMix(
          plan,
          from: cur.title,
          to: next.title,
          out: a.outro,
          incoming: b,
        ),
      );
      switch (plan.kind) {
        // The hard cut does not touch the vocals: nothing to separate, only
        // the exit echo to compute.
        case MixKind.cut:
          _startEchoJob(key, service.knownAudioId(cur.id), plan);
        // The fade plays the tracks as they are.
        case MixKind.fade:
          _dropStem();
        default:
          _startStemJob(
            key,
            service.knownAudioId(cur.id),
            service.knownAudioId(next.id),
            plan,
          );
      }
    }
    return _beatPlan = plan;
  }

  /// The mix redone late: for which track, and from which second on.
  String? _lateFor;
  double? _lateFrom;

  /// For which track it has already been written why the mix is missing.
  String? _noPlanLoggedFor;

  /// Writes what the mix lacks, once per track, near the end: without it,
  /// a track that ends without a mix does not say why.
  void _logWhyNoPlan() {
    final s = state;
    final cur = s.current;
    final ni = _upcomingIndex();
    final service = ref.read(youtubeServiceProvider);
    final next = ni < s.queue.length ? s.queue[ni] : null;
    debugPrint(
      'mix: no plan for ${cur?.title}: '
      'next ${next?.title ?? 'none'}, '
      'same album ${cur?.albumId != null && next?.albumId == cur?.albumId}, '
      'lyrics ${_vocalsDoneFor == cur?.id}, '
      'next lyrics ${next != null && _vocalsStartOf.containsKey(next.id)}, '
      'analysis ${cur != null && _analyzer.known(service.knownAudioId(cur.id)) != null}, '
      'next analysis '
      '${next != null && _analyzer.known(service.knownAudioId(next.id)) != null}',
    );
  }

  /// Separates vocals and backing of the outgoing section, in the
  /// background.
  ///
  /// It starts as soon as the mix is decided, usually minutes earlier: the
  /// separation has the whole track to finish. If the plan changes in the
  /// meantime, the result is thrown away.
  void _startStemJob(String key, String outId, String inId, BeatMixPlan plan) {
    _dropStem();
    _stemQueue = _stemQueue.then((_) async {
      if (_beatPlanKey != key) return;
      try {
        final out = await _stemService.renderOutgoing(outId, plan);
        if (out == null) return;
        if (_beatPlanKey != key) {
          unawaited(out.file.delete().then((_) {}, onError: (_) {}));
          return;
        }
        _stemFile = out.file;
        // The separated vocals told where the singer takes a breath: the
        // vocals' switch-off, or the handover to the incoming track, may
        // have moved to a pause. The plan in force becomes that one (same
        // key, same mix, only the vocals different) and the incoming
        // section is computed with it.
        final placed = out.plan;
        if (out.note.isNotEmpty) debugPrint('mix: ${out.note}');
        if (!identical(placed, plan)) _beatPlan = placed;
        // The incoming section only if there is a vocal handover: without
        // it, the incoming track already plays as it is.
        if (placed.stems?.exchangeAt == null) return;
        final inFile = await _stemService.renderIncoming(inId, placed);
        if (inFile == null) return;
        if (_beatPlanKey != key) {
          unawaited(inFile.delete().then((_) {}, onError: (_) {}));
          return;
        }
        _stemInFile = inFile;
      } catch (e) {
        debugPrint('stem: separation failed ($e)');
      }
    });
  }

  /// Prepares the hard cut's exit echo, in place of the separated
  /// section: same player, same inaudible swap with the outgoing track.
  void _startEchoJob(String key, String outId, BeatMixPlan plan) {
    _dropStem();
    _stemQueue = _stemQueue.then((_) async {
      if (_beatPlanKey != key) return;
      try {
        final file = await _stemService.renderEchoOut(outId, plan);
        if (file == null) return;
        if (_beatPlanKey != key) {
          unawaited(file.delete().then((_) {}, onError: (_) {}));
          return;
        }
        _stemFile = file;
      } catch (e) {
        debugPrint('echo: failed ($e)');
      }
    });
  }

  /// Removes the separated section: third player stopped and file deleted.
  void _dropStem() {
    if (_stemLoaded) unawaited(_stem.stop());
    if (_stemInLoaded) unawaited(_stemIn.stop());
    _stemLoaded = false;
    _stemInLoaded = false;
    for (final p in [_stem, _stemIn]) {
      _bands.remove(p);
      _trimDb.remove(p);
    }
    for (final f in [_stemFile, _stemInFile]) {
      if (f != null) unawaited(f.delete().then((_) {}, onError: (_) {}));
    }
    _stemFile = null;
    _stemInFile = null;
  }

  /// Loads the separated section on the third player, stopped at the start
  /// and muted, with the outgoing track's chain and level: it will play
  /// exactly like it, except the vocals.
  Future<void> _loadStem(double rate) async {
    final f = _stemFile;
    if (f == null) return;
    try {
      _bands[_stem] = _bands[_player] ?? _flat;
      // And with the same pitch shift, if the outgoing track has one.
      _copyKeyShift(from: _player, to: _stem);
      // The same level as the outgoing track, even if its correction from
      // the previous mix has not yet returned to zero: otherwise at the
      // player swap the volume would make a step.
      if (_trimDb[_player] case final t?) {
        _trimDb[_stem] = t;
      } else {
        _trimDb.remove(_stem);
      }
      await _applyChain(_stem);
      await _vol(_stem, 0);
      await _setTempo(_stem, rate);
      await _stem.open(mk.Media(f.path), play: false);
      _stemLoaded = true;
    } catch (e) {
      debugPrint('stem: section not loaded ($e)');
      _stemLoaded = false;
    }
  }

  /// Loads the incoming section on the fourth player, with the incoming
  /// track's chain, level and speed: it plays like it, but with the vocals
  /// waiting.
  Future<void> _loadStemIn(mk.Player incoming, double speed) async {
    final f = _stemInFile;
    if (f == null) return;
    try {
      _trimDb[_stemIn] = _trimDb[incoming] ?? 0;
      _bands[_stemIn] = _bands[incoming] ?? _flat;
      _copyKeyShift(from: incoming, to: _stemIn);
      await _applyChain(_stemIn);
      await _vol(_stemIn, 0);
      await _stemIn.open(mk.Media(f.path), play: false);
      await _setTempo(_stemIn, speed);
      _stemInLoaded = true;
    } catch (e) {
      debugPrint('stem: incoming section not loaded ($e)');
      _stemInLoaded = false;
    }
  }

  /// The beat-matched mix, driven by the position of the playing track.
  ///
  /// True if it is handling it: then the normal plan is not looked at. Six
  /// seconds before the point the next track is loaded, stopped on its
  /// first beat; at a second and a half a timer is armed that starts it on
  /// the outgoing track's exact beat. If something is not ready in time,
  /// it is left to the normal mix.
  BeatMixPlan? _shownPlan;

  /// Passes the mix plan to [mixPlanProvider], for the bar: only when it
  /// changes, not on every step.
  void _publishMixPlan(BeatMixPlan? plan) {
    if (identical(plan, _shownPlan)) return;
    _shownPlan = plan;
    final s = state;
    final cur = s.current;
    final ni = _upcomingIndex();
    final notifier = ref.read(mixPlanProvider.notifier);
    if (plan == null || cur == null || ni >= s.queue.length) {
      notifier.state = null;
      return;
    }
    final next = s.queue[ni];
    final service = ref.read(youtubeServiceProvider);
    final a = _analyzer.known(service.knownAudioId(cur.id), minVersion: 4);
    final b = _analyzer.known(service.knownAudioId(next.id), minVersion: 4);
    const samples = 64;
    final stems = plan.stems;
    double? frac(double? sec) =>
        sec == null || !sec.isFinite || plan.length <= 0
        ? null
        : (sec / plan.length).clamp(0.0, 1.0);
    MixBands? bands(BeatGrid? g) {
      final b = g == null ? null : bandsOf(g);
      return b == null ? null : (low: b.low, mid: b.mid, high: b.high);
    }

    notifier.state = MixPlanInfo(
      fromId: cur.id,
      to: next,
      outStart: plan.outStart,
      length: plan.length,
      inStart: plan.inStart,
      inPerOut: plan.speed / plan.outSpeed,
      toWave: b == null ? const [] : waveformOf(b),
      waveRate: waveformRate,
      fromBands: bands(a),
      toBands: bands(b),
      bandRate: BeatGrid.featureRate,
      outStages: [
        for (var i = 0; i <= samples; i++)
          plan.stage(i / samples, incoming: false),
      ],
      inStages: [
        for (var i = 0; i <= samples; i++)
          plan.stage(i / samples, incoming: true),
      ],
      voiceOff: frac(stems?.duckAt),
      voiceSwap: frac(stems?.exchangeAt),
    );
  }

  bool _handleBeatMix(Duration pos) {
    if (!_crossfading && (pauseAtEndOfTrack || !state.automix)) {
      _publishMixPlan(null);
    }
    if (_crossfading || pauseAtEndOfTrack || !state.automix) return false;
    final s = state;
    // Towards the end the next track may have appeared only now (the radio
    // adds it late): it is prepared and analysed now.
    final cur = s.current;
    if (cur != null &&
        _lateWarmFor != cur.id &&
        s.duration - pos < const Duration(seconds: 60)) {
      _lateWarmFor = cur.id;
      _warmNextTrack(cur);
      _requestGrids();
    }
    // The next track has changed (queued by hand, the queue reordered) or
    // AutoMix was turned on with the track already started: it is prepared
    // now, not in the last minute. Without this, the plan, and its mark on
    // the bar, only arrived near the end.
    final ni = _upcomingIndex();
    if (cur != null &&
        ni < s.queue.length &&
        _gridsKey != '${cur.id}>${s.queue[ni].id}' &&
        pos > const Duration(seconds: 3)) {
      _requestGrids();
    }
    final plan = _beatPlanNow();
    _publishMixPlan(plan);
    if (plan == null) {
      if (cur != null &&
          _noPlanLoggedFor != cur.id &&
          s.duration - pos < const Duration(seconds: 25)) {
        _noPlanLoggedFor = cur.id;
        _logWhyNoPlan();
      }
      return false;
    }
    final start = plan.outStart;
    final now = pos.inMilliseconds / 1000;
    if (now > start + 0.3) {
      // The point has passed (a jump forward, a slow load). Once only the
      // plan is redone from here on: letting it go meant ending the track
      // with its trailing silence and the other starting from its leading
      // silence.
      debugPrint(
        'mix: point passed (at ${now.toStringAsFixed(1)} s, ready '
        '$_beatReady, loading $_beatLoading)',
      );
      if (cur != null && _lateFor != cur.id) {
        // The outgoing track may already have been heading to the meeting
        // tempo: it goes back to its own, the new plan decides again.
        _rateToken++;
        _outRampKey = null;
        unawaited(_setTempo(_player, 1.0));
        _lateFor = cur.id;
        _lateFrom = double.parse((now + 2.5).toStringAsFixed(1));
        _beatPlanKey = null;
        _beatPlan = null;
        return true;
      }
      _beatPlan = null;
      return false;
    }
    // Distant tempos: the outgoing track heads to the meeting tempo in the
    // eight bars before the mix, in steps that cannot be heard.
    if (plan.outSpeed != 1 && _outRampKey != _beatPlanKey) {
      final bar = plan.bars > 0 ? plan.length / plan.bars : 2.0;
      final from = start - 8 * bar;
      if (now >= from) {
        _outRampKey = _beatPlanKey;
        unawaited(_rampOutgoing(from, start, plan.outSpeed));
      }
    }
    if (!_beatLoading && now >= start - 6) {
      _beatLoading = true;
      unawaited(_prepareBeatMix(plan));
    }
    if (_beatReady && _beatStartTimer == null && now >= start - 1.5) {
      // Where the outgoing track is now, counting the time since the last
      // position update, at the speed it is playing.
      final rate = _tempoOf(_player);
      final sinceUpdate =
          DateTime.now().difference(_posAt).inMicroseconds / 1e6;
      final delay = (start - (now + sinceUpdate * rate)) / rate - _playLead;
      _crossfading = true;
      _beatStartTimer = Timer(
        Duration(microseconds: (delay * 1e6).round().clamp(0, 5000000)),
        () => unawaited(_startBeatMix(plan)),
      );
    }
    return true;
  }

  /// For which plan the outgoing track has already started heading to the
  /// meeting tempo.
  String? _outRampKey;

  /// Takes the outgoing track from speed 1 to [target] between [from] and
  /// [to] seconds of the track, following its position: it reaches the
  /// meeting tempo exactly at the start of the mix.
  Future<void> _rampOutgoing(double from, double to, double target) async {
    final token = ++_rateToken;
    final p = _player;
    while (true) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (token != _rateToken || p != _player || !state.isPlaying) return;
      final at = (_posOf[p]?.inMilliseconds ?? 0) / 1000;
      final f = ((at - from) / (to - from)).clamp(0.0, 1.0);
      await _setTempo(p, 1 + (target - 1) * f);
      if (f >= 1) return;
    }
  }

  /// Loads the next track stopped on its first beat, already at the mix
  /// speed, without bass and at zero volume.
  Future<void> _prepareBeatMix(BeatMixPlan plan) async {
    // The mix plays whole tracks, vocals included: the vocals come back
    // slowly, a few seconds earlier, instead of suddenly on the beat.
    _karaokeLeave();
    final s = state;
    final ni = _upcomingIndex();
    if (ni >= s.queue.length) return;
    final key = _beatPlanKey;
    final incoming = _idle;
    try {
      await _vol(incoming, 0);
      // It enters already with the bands of the start of the mix: without
      // bass, mids low.
      _bands[incoming] = plan.stage(0, incoming: true);
      _trimDb[incoming] = levelTrimDb(
        outLevel: plan.outLevel ?? 0,
        inLevel: plan.inLevel ?? 0,
      );
      await _loadAndPlay(
        s.queue[ni],
        target: incoming,
        paused: true,
        startAt: Duration(milliseconds: (plan.inStart * 1000).round()),
        // The shift label enters the chain now, with the track stopped and
        // muted: by the time it is heard, it is already at its pitch.
        keyShift: plan.keyShift,
      ).timeout(const Duration(seconds: 5));
      await _setTempo(incoming, plan.speed);
      await _loadStem(plan.outSpeed).timeout(const Duration(seconds: 3));
      await _loadStemIn(
        incoming,
        plan.speed,
      ).timeout(const Duration(seconds: 3));
      debugPrint(
        'mix: ready (outgoing stem $_stemLoaded, incoming $_stemInLoaded)',
      );
      if (_beatPlanKey == key) _beatReady = true;
    } catch (e) {
      debugPrint('mix: incoming not ready ($e)');
      if (_beatPlanKey == key) _beatPlan = null;
    }
  }

  /// The beat-matched mix proper.
  Future<void> _startBeatMix(BeatMixPlan plan) async {
    _beatStartTimer = null;
    _karaokeStop();
    final s = state;
    final nextIdx = _upcomingIndex();
    if (!_crossfading || nextIdx >= s.queue.length) return;
    final nextTrack = s.queue[nextIdx];
    final outgoing = _player;
    final incoming = _idle;
    final vol = s.volume;
    final gen = ++_crossfadeGen;
    final outCut = outgoingCutDb(
      outLevel: plan.outLevel ?? 0,
      inLevel: plan.inLevel ?? 0,
    );

    // The play starts ahead by its latency: the beat, for the incoming
    // track, is in [_playLead] seconds.
    final started = DateTime.now().add(
      Duration(microseconds: (_playLead * 1e6).round()),
    );
    // The separated section starts together with the incoming track: at
    // instant zero it is identical to the outgoing one, and in 40 ms it
    // takes its place.
    final useStem = _stemLoaded;
    final useStemIn = _stemInLoaded;
    debugPrint(
      'mix: starting (outgoing stem $useStem, incoming $useStemIn, vocals off at '
      '${plan.stems?.duckAt.toStringAsFixed(2)}, handover '
      '${plan.stems?.exchangeAt?.toStringAsFixed(2)})',
    );
    await Future.wait([
      incoming.play(),
      if (useStem) _stem.play(),
      if (useStemIn) _stemIn.play(),
    ]);
    debugDrift.clear();
    var firstCheck = true;
    state = state.copyWith(mixing: true);
    final mixFrom = s.current;
    if (mixFrom != null) {
      ref.read(mixInfoProvider.notifier).state = MixInfo(
        from: mixFrom,
        to: nextTrack,
        progress: 0,
      );
    }
    var lastMixShown = -1;
    // Past the end of the music: the last bar repeats, in time.
    if (plan.loops) {
      final native = outgoing.platform;
      if (native is mk.NativePlayer) {
        await native.setProperty(
          'ab-loop-a',
          plan.loopStart!.toStringAsFixed(3),
        );
        await native.setProperty('ab-loop-b', plan.loopEnd!.toStringAsFixed(3));
      }
    }

    // Real seconds: the outgoing track may play faster or slower.
    final total = plan.wallLength;
    var lastBands = -1000;
    var lastDrift = 0;

    // The tempo check (see mix_sync.dart): in beat-matched mixes the
    // incoming track's players (the real one and its separated section, if
    // there is one) are kept on the phase of what is heard of the outgoing
    // track, the separated section or the outgoing track itself. One
    // measurement every frame, one correction every check, on the median
    // of the measurements.
    // There is a phase to keep only in beat-matched mixes, with the two
    // grids: the others stay on the clock, as before.
    final phased =
        mixPhaseOffset(plan, outAt: plan.outStart, inAt: plan.inStart) != null;
    final outRef = useStem ? _stem : outgoing;
    final inSide = [incoming, if (useStemIn) _stemIn];
    final heard = useStemIn ? _stemIn : incoming;
    final phase = {for (final p in inSide) p: <double>[]};
    final nudgeOf = {for (final p in inSide) p: 0.0};
    final checked = <double>[];
    var corrections = 0;
    var maxNudge = 0.0;
    final token = ++_fadeToken;
    _fadeTimer?.cancel();
    _fadeTimer = Timer.periodic(const Duration(milliseconds: 16), (timer) {
      if (token != _fadeToken || gen != _crossfadeGen) {
        timer.cancel();
        return;
      }
      final ms = DateTime.now().difference(started).inMilliseconds;
      if (ms < 0) return; // the beat has not arrived yet
      final t = (ms / (total * 1000)).clamp(0.0, 1.0);
      // Thirty times a second is enough for the eye, and is half of the
      // redraws.
      if (mixFrom != null && ms - lastMixShown >= 33) {
        lastMixShown = ms;
        ref.read(mixInfoProvider.notifier).state = MixInfo(
          from: mixFrom,
          to: nextTrack,
          progress: t,
        );
      }
      final o = plan.stage(t, incoming: false);
      final i = plan.stage(t, incoming: true);
      final g = mixGains(
        o.volume,
        i.volume,
        outCutDb: outCut,
        outShape: o,
        inShape: i,
      );
      if (useStem) {
        final x = (ms / 40).clamp(0.0, 1.0);
        _vol(outgoing, vol * g.out * (1 - x));
        _vol(_stem, vol * g.out * x);
      } else {
        _vol(outgoing, vol * g.out);
      }
      if (useStemIn) {
        // The incoming section plays for the whole mix; in the last 50 ms
        // it gives the place back to the real incoming track, identical to
        // it at that point because the vocals have already come in.
        final back = ((ms - (total * 1000 - 60)) / 50).clamp(0.0, 1.0);
        _vol(_stemIn, vol * g.inc * (1 - back));
        _vol(incoming, vol * g.inc * back);
      } else {
        _vol(incoming, vol * g.inc);
      }
      if (ms - lastBands >= 40 || t >= 1.0) {
        lastBands = ms;
        unawaited(_setBands(useStem ? _stem : outgoing, o));
        unawaited(_setBands(incoming, i));
        if (useStemIn) unawaited(_setBands(_stemIn, i));
      }
      // The phase, on every frame: where the incoming track's beat falls
      // relative to the heard outgoing track's. Positions are counted now,
      // not at each one's last update.
      if (phased) {
        final o = _posNow(outRef, after: started);
        if (o != null) {
          final outAt = useStem ? plan.outStart + o : o;
          for (final p in inSide) {
            final x = _posNow(p, after: started);
            if (x == null) continue;
            final off = mixPhaseOffset(
              plan,
              outAt: outAt,
              inAt: p == _stemIn ? plan.inStart + x : x,
            );
            if (off != null) phase[p]!.add(off);
          }
        }
      }
      // The drift, every half second. It is corrected with a touch more or
      // less speed, never with a jump, which would be heard.
      if (ms - lastDrift >= 500) {
        lastDrift = ms;
        // Where the incoming track should be by now, and where it is: it
        // stays the measure of the start latency, and the reference of
        // mixes without shared beats.
        final actual = _posOf[incoming];
        if (actual != null) {
          final expected = plan.inStart + ms / 1000 * plan.speed;
          final err = expected - actual.inMilliseconds / 1000;
          debugDrift.add(err);
          if (firstCheck) {
            // The first offset is almost all start latency: next time we
            // start that much earlier. Not from an incoming track shifted
            // in pitch: mpv counts the sound still in the output buffer at
            // its speed, not the real one, and its position is ahead (or
            // behind) by 6% of that buffer, about ten fixed milliseconds
            // that are not latency.
            firstCheck = false;
            if (plan.keyShift == 0) {
              _playLead = (_playLead + err * 0.8).clamp(0.0, 0.5);
            }
          }
          // Under thirty milliseconds it is the pace at which positions
          // arrive, not a drift: measured, it oscillates by +-28 ms with
          // the same pattern in every mix. Chasing it only made the speed
          // shake.
          if (!phased) {
            final nudge = err.abs() < 0.03
                ? 0.0
                : (err * 0.6).clamp(-0.05, 0.05);
            unawaited(_setTempo(incoming, plan.speed * (1 + nudge)));
          }
        }
        // The outgoing track's separated section on the clock, at the
        // outgoing track's speed: it is the phase reference, when present.
        final stemAt = useStem ? _posOf[_stem] : null;
        if (stemAt != null) {
          final err = ms / 1000 * plan.outSpeed - stemAt.inMilliseconds / 1000;
          final nudge = err.abs() < 0.03 ? 0.0 : (err * 0.6).clamp(-0.05, 0.05);
          unawaited(_setTempo(_stem, plan.outSpeed * (1 + nudge)));
        }
        if (phased) {
          // In beat-matched mixes the incoming track no longer follows the
          // clock but the outgoing track's phase: the median of the
          // half-second's measurements removes the position jumps, and
          // above 25 ms it is corrected.
          for (final p in inSide) {
            final samples = phase[p]!;
            if (samples.length < syncMinSamples) continue;
            final off = medianOf(samples);
            samples.clear();
            final nudge = syncNudge(off);
            if (p == heard) checked.add(off);
            if (nudge != 0) corrections++;
            if (nudge.abs() > maxNudge.abs()) maxNudge = nudge;
            final was = nudgeOf[p]!;
            nudgeOf[p] = nudge;
            unawaited(_setTempo(p, plan.speed * (1 + nudge)));
            if (nudge != 0 || was != 0) {
              debugPrint(
                'mix: in time at ${(ms / 1000).toStringAsFixed(1)} s: '
                '${p == _stemIn ? 'incoming section' : 'incoming'} '
                '${_ms(off)} ms from the outgoing track\'s phase '
                '(${p == heard ? 'heard' : 'muted'}), speed '
                '${nudge >= 0 ? '+' : ''}${(nudge * 100).toStringAsFixed(1)}%',
              );
            }
          }
        } else {
          // Without shared beats the incoming section goes on the clock,
          // like the incoming track.
          final inAt = useStemIn ? _posOf[_stemIn] : null;
          if (inAt != null) {
            final err = ms / 1000 * plan.speed - inAt.inMilliseconds / 1000;
            final nudge = err.abs() < 0.03
                ? 0.0
                : (err * 0.6).clamp(-0.05, 0.05);
            unawaited(_setTempo(_stemIn, plan.speed * (1 + nudge)));
          }
        }
      }
      if (t < 1.0) return;
      timer.cancel();
      if (phased) {
        final worst = checked.fold(0.0, (m, x) => math.max(m, x.abs()));
        debugPrint(
          'mix: tempo check: ${checked.length} checks, median offset '
          '${_ms(medianOf(checked))} ms, maximum ${_ms(worst)} ms, '
          '$corrections corrections (at most '
          '${(maxNudge * 100).toStringAsFixed(1)}%)',
        );
      }
      _finishCrossfade(outgoing, incoming, nextIdx, nextTrack, vol);
      unawaited(_rampRate(incoming, from: plan.speed));
    });
  }

  /// A signed offset in milliseconds, for the log.
  static String _ms(double seconds) {
    final v = (seconds * 1000).round();
    return v > 0 ? '+$v' : '$v';
  }

  /// After a beat-matched mix the incoming track returns slowly to its
  /// speed: from eight to twenty seconds depending on how much it was
  /// shifted, in steps that cannot be heard.
  ///
  /// The tempo returns, not the pitch: the pitch shift stays until the end
  /// of the track (see keyShiftChain), and at the end of the ramp mpv plays
  /// at 1 divided by its ratio, with scaletempo2 removing the excess 5.9%.
  Future<void> _rampRate(mk.Player p, {required double from}) async {
    if ((from - 1).abs() < 0.001) {
      await _setTempo(p, 1.0);
      return;
    }
    final token = ++_rateToken;
    // Eight seconds for a 4%, more for bigger jumps: with the tempo blend
    // the incoming track can be shifted by 12%, and bringing it back in
    // eight seconds sounded like a track speeding up.
    final steps = (40 * (from - 1).abs() / 0.04).round().clamp(40, 100);
    for (var i = 1; i <= steps; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (token != _rateToken || p != _player) return;
      await _setTempo(p, from + (1 - from) * i / steps);
    }
  }

  Future<void> _clearLoop(mk.Player p) async {
    try {
      final native = p.platform;
      if (native is! mk.NativePlayer) return;
      await native.setProperty('ab-loop-a', 'no');
      await native.setProperty('ab-loop-b', 'no');
    } catch (_) {}
  }

  /// Swaps the roles once the fade is over.
  /// Interrupts a fade in progress.
  ///
  /// During a fade two players play. An explicit play loaded only one and
  /// the other stayed playing: two songs were heard together, and neither
  /// went away until it ended on its own. Here the incoming one is stopped
  /// and the volume brought back where it must be, because the fade had
  /// left it halfway.
  void _abortCrossfade() {
    _beatStartTimer?.cancel();
    _dropStem();
    _beatStartTimer = null;
    _beatPlanKey = null;
    _beatPlan = null;
    _beatLoading = false;
    _beatReady = false;
    if (!_crossfading) return;
    unawaited(_clearLoop(_player));
    state = state.copyWith(mixing: false);
    ref.read(mixInfoProvider.notifier).state = null;
    _crossfading = false;
    _crossfadeGen++;
    _fadeTimer?.cancel();
    _fadeTimer = null;
    _fadeToken++;
    final vol = state.volume;
    _idle.stop();
    _vol(_idle, vol);
    _vol(_player, vol);
    // Interrupted halfway through a swap, the track that remains may be
    // without bass.
    unawaited(_setBands(_player, _flat));
    _trimDb.remove(_player);
  }

  void _finishCrossfade(
    mk.Player outgoing,
    mk.Player incoming,
    int nextIdx,
    Track nextTrack,
    double vol,
  ) {
    _recordStats();
    outgoing.stop();
    _dropStem();
    _vol(outgoing, vol);
    _vol(incoming, vol);
    unawaited(_setBands(incoming, _flat));
    _bands.remove(outgoing);
    _trimDb.remove(outgoing);
    unawaited(_glideTrim(incoming));

    _useA = !_useA;
    state = state.copyWith(
      currentIndex: nextIdx,
      isPlaying: true,
      isLoading: false,
      clearError: true,
      position: _posOf[incoming] ?? Duration.zero,
    );
    // The incoming track's duration: its player had already announced it
    // while waiting, when it was not the one playing, and does not repeat
    // it. Without this, after every mix the bar kept the previous track's
    // duration, and AutoMix used it to know when to prepare the next.
    _adoptDuration(incoming.state.duration);

    _playStartedAt = DateTime.now();
    _lastStatsTrackId = nextTrack.id;
    _retryCount = 0;
    _crossfading = false;
    state = state.copyWith(mixing: false);
    ref.read(mixInfoProvider.notifier).state = null;
    _beatPlanKey = null;
    _beatPlan = null;
    _beatLoading = false;
    _beatReady = false;
    unawaited(_clearLoop(outgoing));
    _requestGrids();

    // The new track's lyrics, to know where its vocals will end.
    unawaited(_loadVocalsEnd(nextTrack));

    if (!_previewing) {
      ref.read(recentlyPlayedProvider.notifier).add(nextTrack);
    }
    _persist(now: true);
    _warmNextTrack(nextTrack);
    // Also after a mix: the radio only restocked on a normal track change,
    // and with AutoMix the queue ran out empty.
    _topUpRadio();
    unawaited(_karaokeStart(nextTrack));
    _syncNowPlaying();
  }

  /// What must be done once the track plays, whichever way it arrived:
  /// local file or network.
  ///
  /// It lives in a method because there are two entry paths: when there was
  /// only one this tail of operations sat at the end of `_loadAndPlay`, and
  /// duplicating it would be the quickest way to make them diverge.
  void _afterOpen(Track track, {Duration? startAt}) {
    unawaited(_karaokeStart(track));
    state = state.copyWith(clearError: true, isLoading: false, isPlaying: true);
    // The volume is handled HERE, not in playTrack: the queue advances
    // with next() -> playAt(), which does not go through playTrack. The
    // fade-in lived only there, so after a crossfade the volume stayed at
    // zero and the app played mute until restart.
    if (state.automix) {
      _fadeVolume(0, state.volume, const Duration(milliseconds: 600));
    } else {
      _restoreVolume();
    }
    // Registered here and not in playTrack, so that advancing in the queue
    // counts too: before, only the track picked by hand ended up in recents.
    if (!_previewing) ref.read(recentlyPlayedProvider.notifier).add(track);
    _persist(now: true);
    unawaited(_loadVocalsEnd(track));
    _warmNextTrack(track);
    _requestGrids();
    _topUpRadio();
    _enrichAlbumInfo(track);
  }

  Future<void> _loadAndPlay(
    Track track, {
    int attempt = 0,
    bool preferHls = false,
    Duration? startAt,
    // When set, it opens on that player and does not touch the state: it
    // is how the crossfade prepares the next track without duplicating the
    // whole stream resolution chain.
    mk.Player? target,
    // Opened and stopped, ready to start: AutoMix makes it play on the
    // exact beat of the outgoing track, and opening at that instant would
    // be too late.
    bool paused = false,
    // The pitch shift it will play with (see _prepareFilters): the plan's
    // for a mix's incoming track, zero for everything else.
    int keyShift = 0,
  }) async {
    final into = target ?? _player;
    final silent = target != null;
    if (!silent) {
      _loading = true;
      // The previous track's backing does not apply to this one.
      _karaokeStop();
    }
    try {
      // Local file first, then the network.
      //
      // This line was missing, and it was the biggest hole left: the
      // preloader downloaded whole tracks (up to two gigabytes) and nobody
      // ever reopened them. Bandwidth and disk were paid for nothing, and
      // the chosen downloads would have had no effect. With the local file
      // the track starts instantly and also works without a network.
      final service = ref.read(youtubeServiceProvider);
      // Where the sound comes from: for a music video, its song version.
      // The local file is also looked up with this id, otherwise a music
      // video already in stock would keep playing with its intro.
      final audioId = await service.audioIdFor(track.id);
      // And also how it presents itself: the song's title, cover and
      // duration, not the video's. In the queue the same entry is replaced
      // (same id), so the player, mini player and lock screen already show
      // it cleaned up.
      final dressed = service.dressed(track);
      if (!identical(dressed, track) && !silent) {
        final i = state.currentIndex;
        if (i >= 0 && i < state.queue.length && state.queue[i].id == track.id) {
          final q = [...state.queue]..[i] = dressed;
          state = state.copyWith(queue: q);
        }
        track = dressed;
      }
      final local = await ref.read(songPreloaderProvider).fileFor(audioId);
      if (local != null) {
        await _prepareFilters(
          into,
          audioId,
          silent: silent,
          keyShift: keyShift,
        );
        await into.open(mk.Media(local.path, start: startAt), play: !paused);
        if (!silent) {
          _afterOpen(track, startAt: startAt);
        }
        return;
      }

      // Immediate streaming through the validating proxy: no blocking to
      // download the whole file (it was the cause of the hourglass on slow
      // or flagged networks). Every candidate URL is probed with a ranged
      // GET (offset 0 and beyond the ~1 MiB anti-bot window): a flagged
      // source falls through to the next client here, instead of killing
      // playback after ~1:04.
      // NB: preferHls=true prefers HLS (segments immune to the progressive
      // 1 MiB cut) so songs last in full.
      var rs = await service
          .resolveAudio(audioId, attempt: attempt, preferHls: preferHls)
          .timeout(const Duration(seconds: 45));
      rs ??= await service
          .resolveAudio(audioId, attempt: attempt + 1, preferHls: !preferHls)
          .timeout(const Duration(seconds: 45));

      // No valid HLS/progressive? Last round forcing HLS: segments escape
      // the ~1 MiB cut on progressive URLs.
      if (rs == null) {
        rs = await service
            .resolveAudio(audioId, attempt: attempt + 2, preferHls: true)
            .timeout(const Duration(seconds: 45));
      }
      if (rs == null) {
        throw Exception(
          'No stream available: Google is blocking this session. '
          'Add your YouTube cookie in the settings to unblock it.',
        );
      }
      developer.log(
        'PLAYER url=${rs.url.length > 50 ? rs.url.substring(0, 50) : rs.url} '
        'client=${rs.clientName} hls=${rs.isHls} retry=$attempt',
      );

      // Route playback through the local proxy: it adds the headers the
      // stream requires, serves verified <=1 MiB chunks and — crucially —
      // swaps in a freshly-resolved URL mid-song when Google kills the
      // current one, so the player never sees the interruption.
      final proxy = ref.read(streamProxyProvider);
      if (!proxy.isRunning) {
        await proxy.start();
      }
      var nextAttempt = attempt + 2;
      final playable = proxy.proxiedUrl(
        rs.url,
        userAgent: rs.userAgent,
        hls: rs.isHls,
        refresh: () async {
          // Prefer HLS over refresh: segments are immune to the progressive
          // ~1 MiB cut that killed tracks at ~1:04.
          final r2 = await service
              .resolveAudio(audioId, attempt: nextAttempt++, preferHls: true)
              .timeout(const Duration(seconds: 60));
          if (r2 == null) return null;
          developer.log(
            'PROXY refresh -> client=${r2.clientName} '
            'hls=${r2.isHls}',
          );
          return ProxiedStreamSource(r2.url, userAgent: r2.userAgent);
        },
      );
      debugPrint('Proxy URL: $playable (hls=${rs.isHls})');

      await _prepareFilters(into, audioId, silent: silent, keyShift: keyShift);
      try {
        await into.open(mk.Media(playable, start: startAt), play: !paused);
      } catch (e) {
        // An HLS manifest the player refuses to open: fall back to a
        // progressive stream instead of surfacing an error.
        if (rs.isHls) {
          debugPrint('HLS cannot be opened ($e), falling back to progressive');
          final alt = await service
              .resolveAudio(audioId, attempt: nextAttempt++, preferHls: false)
              .timeout(const Duration(seconds: 60));
          if (alt != null) {
            final playable2 = proxy.proxiedUrl(
              alt.url,
              userAgent: alt.userAgent,
            );
            await into.open(mk.Media(playable2, start: startAt), play: !paused);
          } else {
            rethrow;
          }
        } else {
          rethrow;
        }
      }
      if (!silent) {
        state = state.copyWith(clearError: true, isLoading: false);
      }
      if (!paused) await into.play();
      // When preparing the track for the crossfade, volume, state and stats
      // are handled by whoever asked for the preparation: here it would
      // just open.
      if (silent) return;
      _afterOpen(track);
    } catch (e) {
      debugPrint('PLAYBACK ERROR ${track.id}: $e');
      developer.log('PLAYER errore: $e');
      final err = 'Error: \$e';
      // If loading fails after a fade-out, the volume would stay at zero
      // for the next track too.
      _restoreVolume();
      state = state.copyWith(error: err, isLoading: false, isPlaying: false);
      // Auto-clear after a while so a stale error doesn't linger forever
      // (the mini player showed it as a persistent yellow bar).
      Timer(const Duration(seconds: 10), () {
        if (state.error == err) {
          state = state.copyWith(clearError: true);
        }
      });
      // Do NOT auto-skip: keep the error visible so the user can report it.
    } finally {
      _loading = false;
    }
  }

  Future<void> toggle() async {
    if (state.current == null) return;
    // A restored session has a queue and a position but nothing open, so
    // playOrPause would be a no-op. The first press loads it for real.
    if (_pendingResume != null) return resumeSession();
    await _player.playOrPause();
  }

  Future<void> seek(Duration position) async {
    // Restored session not yet opened: there is nothing to move in the
    // engine, the point it will restart from at the first play is moved
    // (without it, the bar jumped back as soon as it was released).
    if (_pendingResume != null) {
      _pendingResume = position;
      state = state.copyWith(position: position);
      _syncNowPlaying();
      return;
    }
    if (_karaokeOn) unawaited(_base.seek(position));
    await _player.seek(position);
    // The next position update reaches the system immediately: its bar
    // jumps with the track, not two seconds later.
    _npLastSync = DateTime.fromMillisecondsSinceEpoch(0);
    unawaited(_checkSeek(position));
  }

  /// Sometimes, on a track that arrived through a mix, the bar did not move
  /// the track, and on its own it could not be made to happen again. Here
  /// we notice if the seek was not taken: the state of every player is
  /// written to the log, to find the cause, and it is retried once.
  Future<void> _checkSeek(Duration target, {bool retried = false}) async {
    final p = _player;
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (p != _player || _crossfading || _loading) return;
    final at = p.state.position;
    // While playing, in 0.8 s the track advances a little: only a large
    // offset counts.
    if ((at - target).abs() < const Duration(seconds: 3)) return;
    final other = _idle;
    debugPrint(
      'bar: seek not taken: asked for $target, the player is at $at '
      '(playing ${p.state.playing}, duration ${p.state.duration}), the other at '
      '${other.state.position} (playing ${other.state.playing}), mixing '
      '${state.mixing}, karaoke $_karaokeOn, '
      '${retried ? 'already retried' : 'retrying'}',
    );
    if (retried) return;
    await p.seek(target);
    unawaited(_checkSeek(target, retried: true));
  }

  /// For the sleep timer: at the end of the track it stops instead of
  /// moving on to the next.
  ///
  /// It lives here and not in whoever uses the timer: from outside the end
  /// would only be noticed when the next track has already started, and
  /// its attack would be heard before the pause. Here the crossfade is also
  /// avoided, which would start the next track seconds before the end.
  bool pauseAtEndOfTrack = false;

  /// Called when the end-of-track timer has done its job.
  VoidCallback? onPausedAtEndOfTrack;

  /// Lowers slowly and pauses: the sleep timer does not cut off abruptly,
  /// which would wake you from your drowsiness. The volume returns to what
  /// it was right after, so the next play does not start muted.
  Future<void> fadeOutAndPause({
    Duration fade = const Duration(seconds: 8),
  }) async {
    if (!state.isPlaying) return;
    _fadeVolume(state.volume, 0, fade);
    await Future<void>.delayed(fade);
    await _player.pause();
    _restoreVolume();
  }

  /// Sets the output volume (0-100).
  Future<void> setVolume(double value) async {
    final v = value.clamp(0.0, 100.0);
    state = state.copyWith(volume: v);
    await _vol(_player, v);
  }

  /// Nudges the volume, for the keyboard shortcuts.
  Future<void> adjustVolume(double delta) => setVolume(state.volume + delta);

  // --- Session persistence -------------------------------------------------

  /// Writes the queue and playback state to disk.
  ///
  /// [now] bypasses the throttle; discrete events (track change, queue edit,
  /// mode toggle, play/pause) use it. The position listener does not: it
  /// fires several times a second, and writing every tick would hammer Hive
  /// for no benefit.
  void _persist({bool now = false}) {
    if (!_restored || _previewing) return;
    if (!now) {
      final since = DateTime.now().difference(_lastPersist);
      if (since < const Duration(seconds: 5)) return;
    }
    _lastPersist = DateTime.now();

    final storage = ref.read(storageServiceProvider);
    final s = state;
    if (s.queue.isEmpty) {
      unawaited(storage.clearPlaybackSession());
      return;
    }
    unawaited(storage.saveQueue(s.queue));
    unawaited(
      storage.savePlaybackSession(
        index: s.currentIndex,
        position: s.position,
        duration: s.duration,
        shuffle: s.shuffle,
        repeat: s.repeat.name,
        crossfade: s.crossfadeDuration,
        radio: ref.read(radioProvider),
        automix: s.automix,
      ),
    );
  }

  /// Public hook for the app lifecycle (window close, backgrounding).
  void persistNow() => _persist(now: true);

  /// Rebuilds the last session's state *without* opening anything.
  ///
  /// No media, no network: the mini player simply reappears showing the
  /// track where you left it, paused. The stream is resolved only when the
  /// user presses play, because a saved URL would have expired anyway.
  Future<void> restoreSession() async {
    _restored = true;
    final storage = ref.read(storageServiceProvider);
    final queue = storage.savedQueue;
    if (queue.isEmpty) return;

    final saved = storage.playbackSession;
    final index = (saved['index'] as int? ?? 0).clamp(0, queue.length - 1);
    final position = Duration(milliseconds: saved['positionMs'] as int? ?? 0);

    state = state.copyWith(
      queue: queue,
      currentIndex: index,
      position: position,
      duration: Duration(milliseconds: saved['durationMs'] as int? ?? 0),
      isPlaying: false,
      isLoading: false,
      shuffle: saved['shuffle'] as bool? ?? false,
      repeat: RepeatMode.values.firstWhere(
        (r) => r.name == saved['repeat'],
        orElse: () => RepeatMode.off,
      ),
      crossfadeDuration: Duration(
        milliseconds: saved['crossfadeMs'] as int? ?? 0,
      ),
      // Whoever had a fixed crossfade, which no longer exists, had chosen
      // to have transitions: they now find AutoMix.
      automix:
          saved['automix'] as bool? ??
          ((saved['crossfadeMs'] as int? ?? 0) > 0),
      clearError: true,
    );
    ref.read(radioProvider.notifier).set(saved['radio'] as bool? ?? false);

    _pendingResume = position;
    _syncNowPlaying();
  }

  /// Only for the README photos: from here on the session is no longer
  /// saved, so what the photos do to the player stays in memory.
  void debugStopPersisting() {
    assert(kDebugMode);
    _restored = false;
  }

  /// Only for hidden tests: all players muted in mpv, whatever volume the
  /// mixes then ask for.
  Future<void> debugMuteAll() async {
    assert(kDebugMode);
    for (final p in [_a, _b, _stem, _stemIn, _base]) {
      final native = p.platform;
      if (native is mk.NativePlayer) await native.setProperty('mute', 'yes');
    }
  }

  /// Only for the README photos (lib/dev/readme_shots.dart): shows
  /// [track] as if it were the restored session, stopped at [at], followed
  /// by the current queue. It opens nothing, and from here on no longer
  /// saves the session: the real one, on disk, stays as it was.
  void debugStageForShots(Track track, Duration at) {
    debugStopPersisting();
    final rest = state.queue
        .skip(state.currentIndex + 1)
        .where((t) => t.id != track.id)
        .take(30);
    state = state.copyWith(
      queue: [track, ...rest],
      currentIndex: 0,
      position: at,
      duration: track.duration ?? state.duration,
      isPlaying: false,
      isLoading: false,
    );
    _pendingResume = at;
    _syncNowPlaying();
  }

  /// For the bar photos (lib/dev/readme_shots.dart): the waveform of the
  /// playing track right away, and a mix towards the next track (coming up,
  /// or in progress at [progress]) without playing anything. The waves are
  /// the real ones if the tracks are analysed.
  void debugMixForShots({double? progress}) {
    final s = state;
    final cur = s.current;
    if (cur == null || s.queue.length < 2) return;
    final next = s.queue[1];
    final service = ref.read(youtubeServiceProvider);
    final a = _analyzer.known(service.knownAudioId(cur.id), minVersion: 4);
    final b = _analyzer.known(service.knownAudioId(next.id), minVersion: 4);
    debugPrint('readme: analysis ${a != null} ${b != null}');
    // Without analysis (the photos' fake library) an invented analysis,
    // to see the bar: verses, choruses, an intro and an ending.
    BeatGrid fake(int seed, double seconds) {
      final r = math.Random(seed);
      final n = (seconds * BeatGrid.featureRate).round();
      final f = <double>[];
      for (var i = 0; i < n; i++) {
        final u = i / n;
        final edge = math.min(1.0, math.min(u * 14, (1 - u) * 10));
        final chorus = (u * 7).floor().isOdd;
        final drop = (u * 23).floor() % 9 == 4;
        f
          ..add(
            drop
                ? -40
                : -24 + 14 * edge * (chorus ? 1 : 0.7) + 2 * r.nextDouble(),
          )
          ..add(-30 + 12 * edge * (chorus ? 1 : 0.8) + 2 * r.nextDouble())
          ..add(-40 + 14 * edge * (chorus ? 1 : 0.6) + 2 * r.nextDouble())
          ..add(18);
      }
      return BeatGrid(
        bpm: 90,
        firstBeat: 0,
        downbeat: 0,
        musicStart: 0,
        musicEnd: seconds,
        confidence: 1,
        features: f,
      );
    }

    final end = s.duration.inMilliseconds / 1000;
    final ga = a ?? fake(1, end);
    final gb = b ?? fake(2, 180);
    ref.read(waveformProvider.notifier).state = (
      trackId: cur.id,
      levels: waveformOf(ga),
    );
    MixBands? bands(BeatGrid g) {
      final x = bandsOf(g);
      return x == null ? null : (low: x.low, mid: x.mid, high: x.high);
    }

    // A quick mix like the real ones: the incoming track without bass, then
    // the bass swaps over; the outgoing track's mids go down; the vocals
    // switch halfway.
    const samples = 64;
    MixStage outAt(double t) => MixStage(
      volume: t < 0.85 ? 1 : 1 - (t - 0.85) / 0.15,
      low: t < 0.5 ? 0 : -26 * ((t - 0.5) / 0.1).clamp(0.0, 1.0),
      mid: -10 * (t / 0.5).clamp(0.0, 1.0),
    );
    MixStage inAt(double t) => MixStage(
      volume: (t / 0.2).clamp(0.0, 1.0),
      low: t < 0.5 ? -26 : -26 + 26 * ((t - 0.5) / 0.1).clamp(0.0, 1.0),
      mid: -6 + 6 * t,
    );
    ref.read(mixPlanProvider.notifier).state = MixPlanInfo(
      fromId: cur.id,
      to: next,
      outStart: math.max(0, end - 34),
      length: 24,
      inStart: 4,
      inPerOut: 1,
      toWave: waveformOf(gb),
      waveRate: waveformRate,
      fromBands: bands(ga),
      toBands: bands(gb),
      bandRate: BeatGrid.featureRate,
      outStages: [for (var i = 0; i <= samples; i++) outAt(i / samples)],
      inStages: [for (var i = 0; i <= samples; i++) inAt(i / samples)],
      voiceOff: 0.55,
      voiceSwap: 0.5,
    );
    if (progress == null) {
      ref.read(mixInfoProvider.notifier).state = null;
      state = state.copyWith(mixing: false);
      return;
    }
    ref.read(mixInfoProvider.notifier).state = MixInfo(
      from: cur,
      to: next,
      progress: progress,
    );
    state = state.copyWith(mixing: true);
  }

  /// Opens the restored track and picks up at the saved position.
  Future<void> resumeSession() async {
    final at = _pendingResume;
    final track = state.current;
    _pendingResume = null;
    if (track == null) return;
    await playTrack(track, queue: state.queue, startAt: at);
  }

  Future<void> next() async {
    // Skipping forward by hand also interrupts a fade: otherwise the track
    // that was coming in keeps playing under the new one.
    _abortCrossfade();
    final q = state.queue;
    if (q.isEmpty) return;
    // Record stats for the current track before advancing.
    _recordStats();

    // The same track the mix had prepared, even by chance.
    var index = _upcomingIndex();

    if (index >= q.length) {
      if (state.repeat == RepeatMode.all) {
        index = 0;
      } else if (ref.read(radioProvider)) {
        // Radio mode: fetch related tracks and keep playing.
        await _fetchAndAppendRadioTracks();
        final newQ = state.queue;
        if (newQ.length > q.length) {
          index = q.length; // play the first newly added track
        } else {
          // Failed to fetch radio tracks — stop.
          await _player.stop();
          state = state.copyWith(position: Duration.zero, isPlaying: false);
          ref.read(nowPlayingProvider).clear();
          return;
        }
      } else {
        // End of queue: stop.
        await _player.stop();
        state = state.copyWith(position: Duration.zero, isPlaying: false);
        ref.read(nowPlayingProvider).clear();
        return;
      }
    }
    if (index < 0) return;

    await playAt(index);
  }

  Future<void> previous() async {
    _abortCrossfade();
    if (state.position > const Duration(seconds: 3)) {
      await _player.seek(Duration.zero);
      return;
    }
    final q = state.queue;
    if (q.isEmpty) return;
    final index = state.currentIndex - 1;
    if (index < 0) {
      await _player.seek(Duration.zero);
      return;
    }
    await playAt(index);
  }

  Future<void> _onCompleted() async {
    // Guard against premature stream ends (e.g. the proxy losing a range
    // request mid-song): only advance when the track really played to its
    // end. A song that "completed" way before its duration means the
    // stream was cut — retry with a fresh URL/format, and only surface an
    // error when every attempt fails.
    final s = state;
    if (s.duration > const Duration(seconds: 3) &&
        s.position < s.duration - const Duration(seconds: 3)) {
      debugPrint(
        'premature COMPLETED: pos=${s.position} dur=${s.duration} '
        'retry=$_retryCount',
      );
      developer.log(
        'PLAYER premature pos=${s.position.inSeconds}s '
        'dur=${s.duration.inSeconds}s retry=$_retryCount',
      );
      final track = s.current;
      if (track != null && _retryCount < 3) {
        _retryCount++;
        state = s.copyWith(isLoading: true, clearError: true, isPlaying: false);
        // Retries prefer the HLS playlist when available: segments are
        // small and are not cut by YouTube's 1 MiB stream truncation.
        await _loadAndPlay(
          track,
          attempt: _retryCount,
          preferHls: _retryCount >= 1,
          // The same track starting again: with the pitch it was playing at.
          keyShift: _keyShift[_player] ?? 0,
        );
        return;
      }
      _retryCount = 0;
      // Record partial listen stats before stopping.
      _recordStats();
      state = s.copyWith(
        isPlaying: false,
        error: 'Playback interrupted: the stream ended early.',
      );
      return;
    }
    _retryCount = 0;
    await _onTrackCompleted();
  }

  Future<void> _onTrackCompleted() async {
    if (_advancing) return;
    _advancing = true;
    try {
      // Record stats for the finished track.
      _recordStats();
      if (pauseAtEndOfTrack) {
        pauseAtEndOfTrack = false;
        state = state.copyWith(isPlaying: false);
        onPausedAtEndOfTrack?.call();
        return;
      }
      if (state.repeat == RepeatMode.one && state.currentIndex >= 0) {
        await _player.seek(Duration.zero);
        await _player.play();
        return;
      }
      await next();
    } finally {
      _advancing = false;
    }
  }

  /// Records play count and listen duration for stats.
  void _recordStats() {
    final trackId = _lastStatsTrackId ?? state.current?.id;
    if (trackId == null || _previewing) return;
    Duration? listenDuration;
    if (_playStartedAt != null) {
      listenDuration = _listened;
      if (_playingSince != null) {
        listenDuration += DateTime.now().difference(_playingSince!);
      }
    }
    Track? track;
    for (final t in state.queue) {
      if (t.id == trackId) track = t;
    }
    // A radio track listened to the end can drive the radio afterwards; a
    // skipped one cannot.
    if (_radioIds.contains(trackId) &&
        listenDuration != null &&
        listenedThrough(listenDuration, track?.duration ?? state.duration)) {
      _radioLiked.add(trackId);
    }
    ref
        .read(statsProvider.notifier)
        .recordPlay(trackId, listenDuration: listenDuration, track: track);
    _lastStatsTrackId = null;
    _playStartedAt = null;
    _listened = Duration.zero;
    // If it is still playing (a track ending and the next one starting
    // with no pause), the count restarts from now for the new one.
    if (_playingSince != null) _playingSince = DateTime.now();
  }

  /// Fills the queue in advance when the radio is active.
  ///
  /// Before, related tracks were only requested when the queue ran out,
  /// that is, when the track had ended: the Queue page stayed empty below
  /// the playing one and you could not tell what would come. By requesting
  /// them as soon as the margin drops, the queue is always populated and
  /// the fade finds the next track already ready instead of having to wait
  /// for it.
  void _topUpRadio() {
    if (!ref.read(radioProvider)) return;
    const margin = 3;
    // The tracks really missing are counted: with shuffle the position in
    // the queue says nothing, and the radio started halfway through the
    // collection.
    if (_remaining() >= margin) return;
    unawaited(_fetchAndAppendRadioTracks());
  }

  /// Fetches related tracks from YouTube and appends them to the queue.
  /// This is the "radio" / "smart shuffle" feature: when the queue ends
  /// and radio is enabled, the player keeps going with related music.
  Future<void> _fetchAndAppendRadioTracks() async {
    if (_radioFetching) return;
    _radioFetching = true;
    try {
      final current = state.current;
      if (current == null) return;
      final service = ref.read(youtubeServiceProvider);
      final recentlyHeard = _recentlyHeard();
      var fresh = <Track>[];
      // At most two seed tracks per round: if the first's radio has been
      // all heard already, it moves on to the next.
      for (var attempt = 0; attempt < 2 && fresh.isEmpty; attempt++) {
        if (_radioPool.isEmpty) {
          final seed =
              pickRadioSeed(
                queue: state.queue,
                current: state.currentIndex,
                radioIds: _radioIds,
                liked: _radioLiked,
                used: _radioSeedsUsed,
              ) ??
              // None left: as before, the playing track.
              current;
          _radioSeedsUsed.add(seed.id);
          final related = await service.getUpNext(seed.id, artist: seed.author);
          // The queue changed in the meantime (another collection): these
          // no longer apply.
          if (state.current?.id != current.id) return;
          debugPrint(
            'radio: ${related.length} similar to ${seed.title}'
            '${_radioIds.contains(seed.id) ? ' (from the radio)' : ''}',
          );
          _radioPool.addAll(related);
        }
        final available = freshRadio(
          _radioPool,
          inQueue: state.queue.map((t) => t.id).toSet(),
          recentlyHeard: recentlyHeard,
        );
        fresh = available.take(5).toList();
        // It is consumed in YouTube's order, which for a track's radio is
        // already designed to flow: out with those taken and those discarded.
        final taken = fresh.map((t) => t.id).toSet();
        final keep = available.skip(5).toList();
        _radioPool
          ..clear()
          ..addAll(keep);
        if (taken.isEmpty) _radioPool.clear();
      }
      if (fresh.isNotEmpty) {
        _radioIds.addAll(fresh.map((t) => t.id));
        state = state.copyWith(queue: [...state.queue, ...fresh]);
        _warmNextTrack(current);
      }
    } catch (e) {
      debugPrint('RADIO error: $e');
    } finally {
      _radioFetching = false;
    }
  }

  /// The tracks heard in the last six hours: the radio does not repeat them.
  Set<String> _recentlyHeard() {
    final since = DateTime.now().subtract(const Duration(hours: 6));
    try {
      return {
        for (final (id, at, _) in ref.read(storageServiceProvider).playLog)
          if (at.isAfter(since)) id,
      };
    } catch (_) {
      return const {};
    }
  }

  /// Best-effort background warmup of the NEXT queue track so advancing
  /// is instant: caches the full song locally for a fast, glitch-free
  /// subsequent play. Fire-and-forget, never blocks or errors.
  void _warmNextTrack(Track current) {
    final q = state.queue;
    if (q.length < 2) return;
    final nextIndex = _upcomingIndex();
    if (nextIndex >= q.length) return;
    final next = q[nextIndex];
    if (next.id == current.id) return;
    try {
      // Shared instance: a throwaway per track change would discard the
      // in-flight dedup map and leak an http.Client each time.
      // Only if you want it: it is one track at a time and it is now
      // really read back, but it is still bandwidth spent without you
      // having asked for it.
      // With AutoMix always: the mix needs the file.
      if (!ref.read(autoPreloadProvider) && !state.automix) return;
      final preloader = ref.read(songPreloaderProvider);
      final service = ref.read(youtubeServiceProvider);
      unawaited(() async {
        try {
          final id = await service.audioIdFor(next.id);
          await preloader.ensureDownloaded(id);
          // Downloaded, it is analysed: the beat-matched mix needs its
          // beats before its turn comes.
          if (state.automix) await _analyzer.gridFor(id);
        } catch (_) {}
      }());
    } catch (_) {}
  }

  /// Background enrichment: if the current track is missing album info,
  /// look it up from the artist's page and update the queue item so the
  /// player screen can show a tappable album link.
  void _enrichAlbumInfo(Track track) {
    // An artistId is no longer needed: the album is read from the track's
    // byline in the watch-next queue. Before, without it, it gave up (and
    // that is exactly the case of radio tracks, where the album never
    // appeared).
    if (track.albumId != null) return;
    final service = ref.read(youtubeServiceProvider);
    unawaited(
      (() async {
        try {
          final result = await service.getAlbumForSong(track.id);
          if (result == null) return;
          final q = [...state.queue];
          final idx = q.indexWhere((t) => t.id == track.id);
          if (idx < 0) return;
          q[idx] = q[idx].copyWith(albumId: result.$1, albumName: result.$2);
          state = state.copyWith(queue: q);
          // Also update favorites if this track is favorited.
          final favs = ref.read(favoritesProvider.notifier);
          if (favs.isFavorite(track.id)) {
            // The favorites storage will persist the enriched data on next save.
          }
        } catch (_) {}
      })(),
    );
  }

  /// Karaoke on or off. On, the current track's backing is prepared and,
  /// as soon as it is there, the vocals drop to the chosen level.
  void setKaraoke(bool on) {
    final k = ref.read(karaokeProvider);
    ref.read(karaokeProvider.notifier).state = k.copyWith(
      enabled: on,
      clearPreparing: !on,
    );
    if (on) {
      final t = state.current;
      if (t != null && _pendingResume == null) unawaited(_karaokeStart(t));
    } else {
      _karaokeLeave();
    }
  }

  /// How much vocal remains, from 0 to 1.
  void setKaraokeVoice(double voice) {
    final v = voice.clamp(0.0, 1.0);
    final k = ref.read(karaokeProvider);
    ref.read(karaokeProvider.notifier).state = k.copyWith(voice: v);
    if (!_karaokeOn) return;
    _voiceRamp?.cancel();
    _voiceNow = v;
    unawaited(_vol(_player, _level[_player] ?? state.volume));
  }

  void _publishKaraoke(KaraokeState Function(KaraokeState) change) {
    final n = ref.read(karaokeProvider.notifier);
    n.state = change(n.state);
  }

  /// Takes the vocals to [to] in [ms] milliseconds, then calls [then].
  void _rampVoice(double to, int ms, [VoidCallback? then]) {
    _voiceRamp?.cancel();
    final from = _voiceNow;
    final started = DateTime.now();
    _voiceRamp = Timer.periodic(const Duration(milliseconds: 30), (timer) {
      final t = (DateTime.now().difference(started).inMilliseconds / ms).clamp(
        0.0,
        1.0,
      );
      _voiceNow = from + (to - from) * t;
      if (_karaokeOn && !_crossfading) {
        unawaited(_vol(_player, _level[_player] ?? state.volume));
      }
      if (t >= 1) {
        timer.cancel();
        then?.call();
      }
    });
  }

  /// Prepares [track]'s backing and, if it is still the one playing, hooks it up.
  Future<void> _karaokeStart(Track track) async {
    if (!ref.read(karaokeProvider).enabled) return;
    try {
      final audioId = await ref
          .read(youtubeServiceProvider)
          .audioIdFor(track.id);
      bool stillHere() =>
          ref.read(karaokeProvider).enabled && state.current?.id == track.id;
      // The file is needed: the separation reads from disk, not from the stream.
      final preloader = ref.read(songPreloaderProvider);
      if (await preloader.fileFor(audioId) == null) {
        _publishKaraoke((k) => k.copyWith(preparing: 0));
        await preloader.ensureDownloaded(audioId);
      }
      if (!stillHere()) return;
      if (_bases.readyFor(audioId) == null) {
        _publishKaraoke((k) => k.copyWith(preparing: 0));
      }
      final file = await _bases.baseFor(
        audioId,
        onProgress: (p) {
          if (stillHere()) _publishKaraoke((k) => k.copyWith(preparing: p));
        },
      );
      if (state.current?.id == track.id) {
        _publishKaraoke((k) => k.copyWith(clearPreparing: true));
      }
      if (file == null || !stillHere() || _crossfading || _karaokeOn) return;

      // The backing with the track's pitch: if the track was shifted by a
      // mix, so is it.
      _copyKeyShift(from: _player, to: _base);
      await _applyChain(_base);
      await _setTempo(_base, _tempoOf(_player));
      await _base.open(mk.Media(file.path, start: state.position), play: false);
      if (!stillHere() || _crossfading) {
        await _base.stop();
        return;
      }
      _karaokeOn = true;
      _voiceNow = 1;
      await _vol(_player, _level[_player] ?? state.volume);
      if (state.isPlaying) await _base.play();
      _publishKaraoke((k) => k.copyWith(active: true));
      // It enters in a ramp: the vocals drop, they do not vanish.
      _rampVoice(ref.read(karaokeProvider).voice, 600);

      // The next track's backing, in advance and silently, if its file is
      // already there: so at the track change karaoke is not interrupted.
      final ni = _upcomingIndex();
      if (ni < state.queue.length) {
        final nextId = await ref
            .read(youtubeServiceProvider)
            .audioIdFor(state.queue[ni].id);
        if (await preloader.fileFor(nextId) != null) {
          unawaited(_bases.baseFor(nextId));
        }
      }
    } catch (e) {
      debugPrint('karaoke: not hooked up ($e)');
      _publishKaraoke((k) => k.copyWith(clearPreparing: true));
    }
  }

  /// Leaves karaoke with the vocals slowly returning.
  void _karaokeLeave() {
    if (!_karaokeOn) return;
    _rampVoice(1, 900, _karaokeStop);
  }

  /// Leaves karaoke at once: the track changes, or a mix starts.
  void _karaokeStop() {
    _voiceRamp?.cancel();
    if (!_karaokeOn) return;
    _karaokeOn = false;
    _voiceNow = 1;
    unawaited(_base.stop());
    unawaited(_vol(_player, _level[_player] ?? state.volume));
    _publishKaraoke((k) => k.copyWith(active: false));
  }

  /// Keeps the backing in step with the track: a jump if it got lost,
  /// otherwise a touch more or less speed, which cannot be heard.
  void _syncKaraoke(Duration pos) {
    if (!_karaokeOn) return;
    final now = DateTime.now();
    if (now.difference(_karaokeCheck).inMilliseconds < 500) return;
    _karaokeCheck = now;
    final at = _posOf[_base];
    if (at == null) return;
    final err = (pos - at).inMilliseconds / 1000;
    final rate = _tempoOf(_player);
    if (err.abs() > 0.25) {
      unawaited(_base.seek(pos + const Duration(milliseconds: 40)));
      return;
    }
    final nudge = err.abs() < 0.03 ? 0.0 : (err * 0.6).clamp(-0.05, 0.05);
    unawaited(_setTempo(_base, rate * (1 + nudge)));
  }

  /// What the mix editor shows for "[out] then [incoming]": it downloads
  /// and analyses both if needed, and reads their lyrics for the vocals.
  /// Null if one of them can't be analysed.
  Future<MixPair?> inspectMix(Track out, Track incoming) async {
    try {
      final service = ref.read(youtubeServiceProvider);
      final preloader = ref.read(songPreloaderProvider);
      Future<(BeatGrid?, List<double>?)> analyse(Track t) async {
        final id = await service.audioIdFor(t.id);
        if (await preloader.fileFor(id) == null) {
          await preloader
              .ensureDownloaded(id)
              .timeout(const Duration(seconds: 90));
        }
        final grid = await _analyzer.gridFor(id);
        return (grid, grid == null ? null : await _analyzer.envelopeFor(id));
      }

      Future<Lyrics?> lyrics(Track t) async {
        try {
          return await lyricsFor(ref, title: t.title, artist: t.author);
        } catch (_) {
          return null;
        }
      }

      final (a, aEnv) = await analyse(out);
      final (b, bEnv) = await analyse(incoming);
      if (a == null || b == null) return null;
      final outLyrics = await lyrics(out);
      final inLyrics = await lyrics(incoming);
      final end = vocalsEndOf(outLyrics);
      final start = vocalsStartOf(inLyrics);
      return MixPair(
        out: out,
        incoming: incoming,
        outGrid: a.outro,
        inGrid: b,
        outWave: waveformOf(a, envelope: aEnv),
        inWave: waveformOf(b, envelope: bEnv),
        outVocalsEnd: end == null ? null : end.inMilliseconds / 1000,
        inVocalsStart: start == null ? null : start.inMilliseconds / 1000,
        outLines: [
          for (final l in outLyrics?.lines ?? const <LyricsLine>[])
            l.time.inMilliseconds / 1000,
        ],
      );
    } catch (e) {
      debugPrint('mix editor: ${out.title} > ${incoming.title} not ready ($e)');
      return null;
    }
  }

  /// A mix editor preview is playing: the session isn't saved and the
  /// tracks don't count in stats or recents.
  bool _previewing = false;
  int _previewToken = 0;
  ({
    List<Track> queue,
    int index,
    Duration position,
    bool playing,
    bool automix,
    RepeatMode repeat,
    bool radio,
  })?
  _beforePreview;

  /// Which pair the preview is playing, null when none.
  final previewingMix = ValueNotifier<String?>(null);

  /// Plays the transition from [out] to [incoming] as it will sound, with
  /// the choice saved for the pair, through the real mix engine. It starts
  /// a few seconds before the mix, so the incoming track and the stems get
  /// ready as they do in a real one, and when the mix is over it puts back
  /// what was playing, where it was.
  Future<void> previewMix(Track out, Track incoming, BeatMixPlan plan) async {
    final token = ++_previewToken;
    if (!_previewing) {
      _recordStats();
      final s = state;
      _beforePreview = (
        queue: s.queue,
        index: s.currentIndex,
        position: s.position,
        playing: s.isPlaying,
        automix: s.automix,
        repeat: s.repeat,
        radio: ref.read(radioProvider),
      );
      _previewing = true;
    }
    previewingMix.value = mixPairKey(out.id, incoming.id);
    ref.read(radioProvider.notifier).set(false);
    _abortCrossfade();
    state = state.copyWith(
      queue: [out, incoming],
      currentIndex: 0,
      automix: true,
      repeat: RepeatMode.off,
      isLoading: true,
      isPlaying: false,
      position: Duration.zero,
      duration: Duration.zero,
      clearError: true,
    );
    const lead = 12.0;
    final from = math.max(0.0, plan.outStart - lead);
    await _loadAndPlay(
      out,
      startAt: Duration(milliseconds: (from * 1000).round()),
    );
    // Over when the incoming track has played the whole mix and a couple
    // of seconds more; never more than the time it should have taken.
    final limit = DateTime.now().add(
      Duration(seconds: (lead + plan.length / plan.speed + 20).round()),
    );
    final after = plan.inStart + plan.length * plan.speed + 2;
    var started = false;
    var paused = false;
    var stillFor = 0;
    while (token == _previewToken && _previewing) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final s = state;
      final done =
          s.currentIndex == 1 &&
          !s.mixing &&
          s.position.inMilliseconds / 1000 >= after;
      if (s.isPlaying) started = true;
      // Paused by hand: the preview is over, and what was playing comes
      // back paused too.
      // A brief stop while the players swap doesn't count.
      stillFor = started && !s.isPlaying && !s.isLoading ? stillFor + 1 : 0;
      paused = stillFor >= 4;
      if (done || paused || DateTime.now().isAfter(limit)) break;
    }
    if (token == _previewToken) await endMixPreview(resume: !paused);
  }

  /// Forgets the preview without putting anything back: something else was
  /// chosen to play meanwhile.
  void _dropPreview() {
    if (!_previewing) return;
    _previewToken++;
    _previewing = false;
    _beforePreview = null;
    previewingMix.value = null;
  }

  /// Stops the preview, if there's one, and puts back what was playing.
  Future<void> endMixPreview({bool resume = true}) async {
    final b = _beforePreview;
    if (!_previewing || b == null) return;
    _previewToken++;
    _abortCrossfade();
    _playStartedAt = null;
    _playingSince = null;
    _listened = Duration.zero;
    _lastStatsTrackId = null;
    ref.read(radioProvider.notifier).set(b.radio);
    final has = b.index >= 0 && b.index < b.queue.length;
    state = state.copyWith(
      queue: b.queue,
      currentIndex: b.index,
      automix: b.automix,
      repeat: b.repeat,
      position: b.position,
      isPlaying: false,
      isLoading: has && b.playing && resume,
    );
    if (has) {
      final play = b.playing && resume;
      await _loadAndPlay(b.queue[b.index], startAt: b.position, paused: !play);
      if (play) _playStartedAt = DateTime.now();
      _lastStatsTrackId = b.queue[b.index].id;
    } else {
      await _player.stop();
      state = const PlayerState().copyWith(
        automix: b.automix,
        repeat: b.repeat,
        shuffle: state.shuffle,
        volume: state.volume,
      );
    }
    _previewing = false;
    _beforePreview = null;
    previewingMix.value = null;
    _persist(now: true);
  }

  /// A track's tempo and key, for the reordering. It downloads it into the
  /// stock if it is not there: the analysis reads from disk. Null if it fails.
  Future<MixTraits?> mixTraitsOf(Track track) async {
    try {
      final audioId = await ref
          .read(youtubeServiceProvider)
          .audioIdFor(track.id);
      final preloader = ref.read(songPreloaderProvider);
      if (await preloader.fileFor(audioId) == null) {
        await preloader
            .ensureDownloaded(audioId)
            .timeout(const Duration(seconds: 90));
      }
      // Tempo and key are already in the version 3 analyses: no need to
      // redo them to reorder.
      final grid = await _analyzer.gridFor(audioId, minVersion: 3);
      if (grid == null || grid.bpm <= 0 || grid.musicEnd <= 0) return null;
      return MixTraits(grid.bpm, grid.key);
    } catch (e) {
      debugPrint('reorder: ${track.title} not analysed ($e)');
      return null;
    }
  }

  /// [tracks] in the order in which the transitions flow best, by tempo and
  /// key. The first stays first. [onProgress] receives how many tracks have
  /// been analysed; [cancelled], if it returns true, stops everything.
  Future<List<Track>?> smartOrderOf(
    List<Track> tracks, {
    void Function(int done, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    final traits = <MixTraits?>[];
    for (var i = 0; i < tracks.length; i++) {
      if (cancelled?.call() ?? false) return null;
      traits.add(await mixTraitsOf(tracks[i]));
      onProgress?.call(i + 1, tracks.length);
    }
    if (cancelled?.call() ?? false) return null;
    final order = smartOrder(traits);
    final before = pathCost(traits, [
      for (var i = 0; i < traits.length; i++) i,
    ]);
    debugPrint(
      'reorder: ${tracks.length} tracks, transitions from '
      '${before.toStringAsFixed(2)} to '
      '${pathCost(traits, order).toStringAsFixed(2)}, '
      '${traits.where((t) => t == null).length} without analysis',
    );
    return [for (final i in order) tracks[i]];
  }

  /// Reorders what comes after the playing track, starting from it.
  Future<bool> smartReorderUpcoming({
    void Function(int done, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    final s = state;
    final current = s.current;
    if (current == null || s.currentIndex + 2 >= s.queue.length) return false;
    final ordered = await smartOrderOf(
      s.queue.sublist(s.currentIndex),
      onProgress: onProgress,
      cancelled: cancelled,
    );
    if (ordered == null) return false;
    // The queue may have changed in the meantime: it is applied only if
    // the playing track is still the same and the tracks are the same.
    final now = state;
    if (now.current?.id != current.id || now.queue.length != s.queue.length) {
      return false;
    }
    if (!_crossfading) _abortCrossfade();
    state = now.copyWith(
      queue: [...now.queue.sublist(0, now.currentIndex), ...ordered],
    );
    _persist(now: true);
    _warmNextTrack(current);
    return true;
  }

  void setShuffle(bool value) {
    // The next track changes: the prepared mix no longer applies. One
    // already in progress finishes instead: interrupting it would cut the
    // incoming track in half.
    if (!_crossfading) _abortCrossfade();
    // The queue really changes order, as in Apple Music: "Playing Next"
    // thus shows the order in which the tracks will play. Off, it goes
    // back to the collection's.
    final s = state;
    var queue = s.queue;
    if (s.current != null && value != s.shuffle) {
      final head = queue.sublist(0, s.currentIndex + 1);
      final upcoming = queue.sublist(s.currentIndex + 1);
      final original = _unshuffled;
      if (value) {
        _unshuffled ??= {for (var i = 0; i < queue.length; i++) queue[i].id: i};
        queue = _shuffled(queue, s.currentIndex);
      } else if (original != null) {
        queue = [
          ...head,
          ...unshuffleUpcoming(upcoming, originalIndex: (t) => original[t.id]),
        ];
      }
    }
    state = state.copyWith(shuffle: value, queue: queue);
    if (s.current != null) _warmNextTrack(s.current!);
    _persist(now: true);
  }

  void toggleShuffle() => setShuffle(!state.shuffle);

  void setRepeat(RepeatMode mode) {
    state = state.copyWith(repeat: mode);
    _persist(now: true);
  }

  void toggleRepeat() {
    final next = switch (state.repeat) {
      RepeatMode.off => RepeatMode.all,
      RepeatMode.all => RepeatMode.one,
      RepeatMode.one => RepeatMode.off,
    };
    state = state.copyWith(repeat: next);
    // Like setRepeat: without it, the repeat chosen from the player
    // vanished on restart while Siri's stayed.
    _persist(now: true);
  }

  /// AutoMix on or off. Fixed-length crossfades no longer exist: AutoMix
  /// picks point and length by itself, and a length to pick by hand was
  /// just a worse way of doing the same thing.
  void toggleAutomix() {
    final on = !state.automix;
    state = state.copyWith(automix: on, crossfadeDuration: Duration.zero);
    _persist(now: true);
    // AutoMix adds or removes its filters, and without it the aligned
    // volume no longer applies.
    unawaited(refreshFilters());
    if (on && state.current != null) unawaited(_loadVocalsEnd(state.current!));
  }

  /// Inserts [track] among the songs up next, [offset] places after the
  /// playing one: 0 plays it next. For the party's guests (party.dart).
  void insertUpcoming(Track track, int offset) {
    final q = [...state.queue];
    final at = (state.currentIndex + 1 + offset).clamp(0, q.length);
    q.insert(at, track);
    state = state.copyWith(queue: q);
    _persist(now: true);
  }

  /// Inserts a track right after the currently playing one.
  void playNext(Track track) {
    final q = [...state.queue];
    final insertAt = state.currentIndex + 1;
    q.insert(insertAt.clamp(0, q.length), track);
    state = state.copyWith(queue: q);
    _persist(now: true);
  }

  /// Moves a track within the queue.
  ///
  /// The current index must be updated together with it, otherwise after a
  /// reorder the bar would show one track and play another: what is
  /// playing is the track, not the position, and the position is exactly
  /// what you are changing.
  void moveInQueue(int from, int rawTo) {
    final plan = resolveMove(
      length: state.queue.length,
      current: state.currentIndex,
      from: from,
      rawTo: rawTo,
    );
    if (plan == null) return;
    final q = [...state.queue];
    q.insert(plan.$1, q.removeAt(from));
    state = state.copyWith(queue: q, currentIndex: plan.$2);
    _persist(now: true);
  }

  /// Where the item goes and where the current index ends up, or null if
  /// the move changes nothing.
  ///
  /// It lives outside the method because it is the only part that can go
  /// wrong, and getting it wrong here means showing one track and playing
  /// another: what is playing is the track, not the position, and the
  /// position is exactly what you are changing.
  static (int, int)? resolveMove({
    required int length,
    required int current,
    required int from,
    required int rawTo,
  }) {
    if (from < 0 || from >= length) return null;
    // ReorderableListView refers to the destination as if the item were
    // still in its place: moving forward it must be scaled down by one.
    final to = rawTo > from ? rawTo - 1 : rawTo;
    if (to < 0 || to >= length || to == from) return null;

    var next = current;
    if (from == current) {
      next = to;
    } else if (from < current && to >= current) {
      next -= 1;
    } else if (from > current && to <= current) {
      next += 1;
    }
    return (to, next);
  }

  void removeFromQueue(int index) {
    // If removing the current track, record its stats first.
    if (index == state.currentIndex) _recordStats();
    final q = [...state.queue]..removeAt(index);
    var current = state.currentIndex;
    if (q.isEmpty) {
      _player.stop();
      _pendingResume = null;
      state = const PlayerState();
      ref.read(nowPlayingProvider).clear();
      _persist(now: true);
      return;
    }
    if (index < current) {
      current -= 1;
    } else if (index == current) {
      current = current.clamp(0, q.length - 1);
    }
    state = state.copyWith(queue: q, currentIndex: current);
    _persist(now: true);
  }

  void clearQueue() {
    _dropPreview();
    _recordStats();
    _player.stop();
    _pendingResume = null;
    state = const PlayerState();
    ref.read(nowPlayingProvider).clear();
    _persist(now: true);
  }
}
