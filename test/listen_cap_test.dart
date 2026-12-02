import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/services/storage_service.dart';
import 'package:crocuta/services/sync_service.dart';

void main() {
  // The real case: a 39-hour listen of a 3-minute song, counted by the
  // clock with a night of pause in the middle.
  const yFiDat = 'yfidat';
  const song = 3 * 60;
  const bogus = 39 * 3600 + 60;

  test('already saved data comes back under the song duration', () async {
    final dir = await Directory.systemTemp.createTemp('listens');
    addTearDown(() => dir.deleteSync(recursive: true));

    // What the archive looked like before the fix.
    Hive.init(dir.path);
    final log = await Hive.openBox('play_log');
    await log.addAll([
      [yFiDat, 1000, bogus],
      ['altro', 2000, 150],
    ]);
    final stats = await Hive.openBox('stats');
    await stats.put('plays', {
      yFiDat: {'count': 1, 'totalSeconds': bogus, 'lastPlayed': 1},
      'altro': {'count': 1, 'totalSeconds': 150, 'lastPlayed': 1},
    });
    final durations = await Hive.openBox('durations');
    await durations.put(yFiDat, song);
    await Hive.close();

    final storage = StorageService();
    await storage.init(path: dir.path);

    final fixed = storage.getPlayStats(yFiDat);
    expect(fixed['totalSeconds'], song + 30);
    expect(fixed['count'], 1);
    // The correct song stays as it was.
    expect(storage.getPlayStats('altro')['totalSeconds'], 150);
    expect(storage.playLog.firstWhere((r) => r.$1 == yFiDat).$3, song + 30);

    // And a new listen, even if it arrived wrong, does not pass the cap.
    await storage.recordPlay(
      yFiDat,
      listenDuration: const Duration(hours: 5),
      track: const Track(
        id: yFiDat,
        title: 'Y FI DAT',
        author: 'Central Cee',
        thumbnailUrl: '',
        duration: Duration(seconds: song),
      ),
    );
    expect(storage.getPlayStats(yFiDat)['totalSeconds'], 2 * (song + 30));
  });

  test('sync does not bring the wrong listen back', () {
    // The Mac already fixed it, the other device did not: the merge takes
    // the highest value, so the cap must apply there too.
    final track = {'id': yFiDat, 'duration': song};
    final out = SyncService.mergeForTest(
      local: {
        'stats': {
          yFiDat: {'count': 1, 'totalSeconds': song + 30, 'lastPlayed': 5},
        },
        'log': {
          yFiDat: [
            [1000, song + 30],
          ],
        },
        'statTracks': {yFiDat: track},
      },
      remote: {
        'stats': {
          yFiDat: {'count': 1, 'totalSeconds': bogus, 'lastPlayed': 5},
        },
        'log': {
          yFiDat: [
            [1000, bogus],
          ],
        },
        'statTracks': {yFiDat: track},
      },
    );
    expect((out['stats'] as Map)[yFiDat]['totalSeconds'], song + 30);
    expect((out['log'] as Map)[yFiDat], [
      [1000, song + 30],
    ]);
  });
}
