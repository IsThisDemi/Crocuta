import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/providers.dart';
import 'package:crocuta/services/player_controller.dart';
import 'package:crocuta/services/player_state.dart';
import 'package:crocuta/services/sleep_timer.dart';

class RecordingPlayer extends PlayerController {
  int fades = 0;

  @override
  PlayerState build() => const PlayerState();

  @override
  Future<void> fadeOutAndPause({
    Duration fade = const Duration(seconds: 8),
  }) async => fades++;
}

void main() {
  test('remaining minutes round up', () {
    final now = DateTime(2026, 9, 23, 22);
    int? left(Duration d) => SleepTimer.at(now.add(d)).minutesLeft(now);

    expect(left(const Duration(minutes: 15)), 15);
    // "1 min" until the last second, never "0 min" with music playing.
    expect(left(const Duration(seconds: 59)), 1);
    expect(left(const Duration(seconds: 1)), 1);
    expect(left(Duration.zero), 0);
  });

  testWidgets('when the minutes run out, it fades and pauses', (tester) async {
    final player = RecordingPlayer();
    final c = ProviderContainer(
      overrides: [playerProvider.overrideWith(() => player)],
    );
    addTearDown(c.dispose);

    c.read(sleepTimerProvider.notifier).setMinutes(5);
    expect(c.read(sleepTimerProvider)?.endsAt, isNotNull);

    await tester.pump(const Duration(minutes: 4, seconds: 59));
    expect(player.fades, 0);

    await tester.pump(const Duration(seconds: 2));
    expect(player.fades, 1);
    // Once fired, the timer is gone.
    expect(c.read(sleepTimerProvider), isNull);
  });

  testWidgets('end of song: asks the player, which knows when it ends', (
    tester,
  ) async {
    final player = RecordingPlayer();
    final c = ProviderContainer(
      overrides: [playerProvider.overrideWith(() => player)],
    );
    addTearDown(c.dispose);
    c.read(playerProvider);

    c.read(sleepTimerProvider.notifier).setEndOfTrack();
    expect(player.pauseAtEndOfTrack, isTrue);
    expect(c.read(sleepTimerProvider)?.endOfTrack, isTrue);

    // When the player stops, the timer turns itself off.
    player.onPausedAtEndOfTrack?.call();
    expect(c.read(sleepTimerProvider), isNull);
  });

  testWidgets('cancelling turns everything off, even end of song', (
    tester,
  ) async {
    final player = RecordingPlayer();
    final c = ProviderContainer(
      overrides: [playerProvider.overrideWith(() => player)],
    );
    addTearDown(c.dispose);
    c.read(playerProvider);

    final timer = c.read(sleepTimerProvider.notifier);
    timer.setEndOfTrack();
    timer.cancel();
    expect(player.pauseAtEndOfTrack, isFalse);

    timer.setMinutes(1);
    timer.cancel();
    await tester.pump(const Duration(minutes: 2));
    expect(player.fades, 0, reason: 'a cancelled timer must not fire');
  });

  testWidgets('changing mode replaces the previous one', (tester) async {
    final player = RecordingPlayer();
    final c = ProviderContainer(
      overrides: [playerProvider.overrideWith(() => player)],
    );
    addTearDown(c.dispose);
    c.read(playerProvider);

    final timer = c.read(sleepTimerProvider.notifier);
    timer.setMinutes(1);
    timer.setEndOfTrack();
    await tester.pump(const Duration(minutes: 2));

    // The minutes timer no longer fires: now the end of the song counts.
    expect(player.fades, 0);
    expect(player.pauseAtEndOfTrack, isTrue);
  });
}
