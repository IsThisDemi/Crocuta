// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';

import 'package:crocuta/providers.dart';
import 'package:crocuta/services/automix.dart';
import 'package:crocuta/services/mix_choice.dart';
import 'package:crocuta/services/storage_service.dart';

/// The mix editor on the real engine: two real songs analysed, a style set
/// by hand, and the preview played and then undone.
///
/// Run it hidden and muted next to an open Crocuta:
/// `CROCUTA_HIDDEN_WINDOW=1 flutter test integration_test/mix_preview_test.dart -d macos`.
/// Its library lives in a temporary folder, not in the app's.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  testWidgets('mix editor: inspect, preview, restore', (tester) async {
    final dir = await Directory.systemTemp.createTemp('crocuta_mix_preview');
    final storage = StorageService();
    await storage.init(path: dir.path);
    final container = ProviderContainer(
      overrides: [storageServiceProvider.overrideWithValue(storage)],
    );
    addTearDown(() {
      container.dispose();
      dir.deleteSync(recursive: true);
    });
    final player = container.read(playerProvider.notifier);
    player.debugStopPersisting();
    await player.debugMuteAll();
    final yt = container.read(youtubeServiceProvider);

    Future<dynamic> first(String q) async => (await yt.search(q)).songs.first;
    final out = await first('avicii levels');
    final incoming = await first('swedish house mafia dont you worry child');
    final before = await first('daft punk around the world');
    print(
      '>>> pair: ${out.title} > ${incoming.title}; before: ${before.title}',
    );

    final sw = Stopwatch()..start();
    final pair = await player.inspectMix(out, incoming);
    print('>>> inspected in ${sw.elapsed.inSeconds} s');
    expect(pair, isNotNull, reason: 'pair not analysed');
    print(
      '>>> out ${pair!.outGrid.bpm.toStringAsFixed(1)} BPM, wave '
      '${pair.outWave.length}; in ${pair.inGrid.bpm.toStringAsFixed(1)} BPM, '
      'wave ${pair.inWave.length}; vocals end ${pair.outVocalsEnd}, '
      'start ${pair.inVocalsStart}',
    );
    final auto = pair.plan(MixChoice.auto)!;
    print('>>> auto: ${auto.kind.name} ${auto.bars} bars at ${auto.outStart}');

    const choice = MixChoice(kind: MixKind.filterBuild, bars: 8);
    await container
        .read(mixChoicesProvider.notifier)
        .set(out.id, incoming.id, choice);
    final plan = pair.plan(choice)!;
    print(
      '>>> chosen: ${plan.kind.name} ${plan.bars} bars at ${plan.outStart} '
      '(${plan.reason})',
    );
    expect(plan.kind, MixKind.filterBuild);
    expect(plan.bars, 8);

    // Something playing before the preview, 40 s in.
    await player.playTrack(before);
    for (var i = 0; i < 60 && !container.read(playerProvider).isPlaying; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    await player.seek(const Duration(seconds: 40));
    await Future<void>.delayed(const Duration(seconds: 2));
    final was = container.read(playerProvider);
    print('>>> before preview: ${was.current?.title} at ${was.position}');
    expect(was.isPlaying, isTrue, reason: 'the song before never started');

    var mixed = false;
    var reachedIncoming = false;
    final watch = Timer.periodic(const Duration(milliseconds: 200), (_) {
      final s = container.read(playerProvider);
      if (s.mixing) mixed = true;
      if (s.currentIndex == 1 && s.current?.id == incoming.id) {
        reachedIncoming = true;
      }
    });
    sw.reset();
    await player.previewMix(out, incoming, plan);
    watch.cancel();
    print(
      '>>> preview over in ${sw.elapsed.inSeconds} s: mixed $mixed, '
      'incoming $reachedIncoming',
    );
    expect(mixed, isTrue, reason: 'the preview never mixed');
    expect(reachedIncoming, isTrue);

    await Future<void>.delayed(const Duration(seconds: 3));
    final after = container.read(playerProvider);
    print(
      '>>> after: ${after.current?.title} at ${after.position}, playing '
      '${after.isPlaying}, queue ${after.queue.length}',
    );
    expect(after.current?.id, before.id);
    expect(after.queue.length, was.queue.length);
    expect(after.isPlaying, isTrue);
    expect(
      after.position.inSeconds,
      inInclusiveRange(was.position.inSeconds, was.position.inSeconds + 8),
    );
    expect(player.previewingMix.value, isNull);
    // The preview isn't in the recents.
    final recent = container.read(recentlyPlayedProvider);
    expect(recent.any((t) => t.id == out.id), isFalse);
  }, timeout: const Timeout(Duration(minutes: 8)));
}
