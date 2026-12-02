import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/services/storage_service.dart';

const _queue = [
  Track(id: 'a', title: 'Primo', author: 'Tizio', thumbnailUrl: ''),
  Track(id: 'b', title: 'Secondo', author: 'Caio', thumbnailUrl: ''),
];

void main() {
  late Directory dir;
  late StorageService storage;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('crocuta_test');
    storage = StorageService();
    await storage.init(path: dir.path);
  });

  tearDown(() async {
    await Hive.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('the saved session comes back identical', () async {
    await storage.saveQueue(_queue);
    await storage.savePlaybackSession(
      index: 1,
      position: const Duration(seconds: 90),
      duration: const Duration(seconds: 210),
      shuffle: true,
      repeat: 'all',
      crossfade: const Duration(seconds: 5),
      radio: true,
    );

    expect(storage.savedQueue.map((t) => t.id), ['a', 'b']);

    final s = storage.playbackSession;
    expect(s['index'], 1);
    expect(s['positionMs'], 90000);
    expect(s['durationMs'], 210000);
    expect(s['shuffle'], true);
    expect(s['repeat'], 'all');
    expect(s['crossfadeMs'], 5000);
    expect(s['radio'], true);
  });

  test('with no saved session nothing is restored', () {
    // The first-launch case: it must stay empty, not blow up.
    expect(storage.savedQueue, isEmpty);
    expect(storage.playbackSession, isEmpty);
  });

  test('clearing the session also deletes the queue', () async {
    await storage.saveQueue(_queue);
    await storage.savePlaybackSession(
      index: 0,
      position: Duration.zero,
      duration: Duration.zero,
      shuffle: false,
      repeat: 'off',
      crossfade: Duration.zero,
      radio: false,
    );

    await storage.clearPlaybackSession();

    expect(storage.playbackSession, isEmpty);
    // An orphaned queue would bring the mini player back with a song the
    // user had just removed.
    expect(storage.savedQueue, isEmpty);
  });

  test('equalizer gains survive a restart', () async {
    await storage.saveEqGains([3, -2, 0, 1.5, 6]);
    expect(storage.eqGains, [3, -2, 0, 1.5, 6]);
  });
}
