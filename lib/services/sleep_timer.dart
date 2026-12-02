import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';

/// The active sleep timer, if any.
class SleepTimer {
  /// When it fires. Null if it stops at the end of the song.
  final DateTime? endsAt;

  /// Stops at the end of the current song instead of at a precise time.
  final bool endOfTrack;

  const SleepTimer.at(DateTime this.endsAt) : endOfTrack = false;
  const SleepTimer.endOfTrack() : endsAt = null, endOfTrack = true;

  /// How much is left, rounded up to the minute: "1 min" until
  /// the last second, never "0 min" with the music still on.
  int? minutesLeft(DateTime now) {
    final end = endsAt;
    if (end == null) return null;
    final secs = end.difference(now).inSeconds;
    return secs <= 0 ? 0 : (secs + 59) ~/ 60;
  }
}

/// The sleep timer.
///
/// Two modes, as in the apps that have one: in N minutes, or at the end
/// of the song. The first lowers the volume slowly before stopping; the
/// second is done by the player, because it's the only one that knows
/// when a song really ends before the next one starts.
class SleepTimerController extends Notifier<SleepTimer?> {
  Timer? _timer;

  @override
  SleepTimer? build() {
    ref.onDispose(() => _timer?.cancel());
    return null;
  }

  void setMinutes(int minutes) {
    _clear();
    final end = DateTime.now().add(Duration(minutes: minutes));
    _timer = Timer(Duration(minutes: minutes), _fire);
    state = SleepTimer.at(end);
  }

  void setEndOfTrack() {
    _clear();
    final player = ref.read(playerProvider.notifier);
    player.pauseAtEndOfTrack = true;
    player.onPausedAtEndOfTrack = () => state = null;
    state = const SleepTimer.endOfTrack();
  }

  void cancel() {
    _clear();
    state = null;
  }

  void _clear() {
    _timer?.cancel();
    _timer = null;
    final player = ref.read(playerProvider.notifier);
    player.pauseAtEndOfTrack = false;
    player.onPausedAtEndOfTrack = null;
  }

  Future<void> _fire() async {
    _timer = null;
    state = null;
    await ref.read(playerProvider.notifier).fadeOutAndPause();
  }
}

final sleepTimerProvider = NotifierProvider<SleepTimerController, SleepTimer?>(
  SleepTimerController.new,
);
