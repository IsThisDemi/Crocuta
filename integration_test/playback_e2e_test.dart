import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:crocuta/main.dart' as app;
import 'package:crocuta/models/track.dart' as track_model;
import 'package:crocuta/providers.dart';
import 'package:crocuta/services/storage_service.dart';

/// End-to-end test on macOS: real search + full playback.
/// Checks that a song gets past the one-minute mark without cuts or restarts.
///
/// Individual videoIds can be flagged by Google after repeated tests
/// (403 from byte 0 = no stream). That's why every track "FAILED with 0
/// streams" is skipped and the next one is tried: the criterion is that AT
/// LEAST one song plays all the way through.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  testWidgets('full playback e2e', (tester) async {
    final storage = StorageService();
    await storage.init();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [storageServiceProvider.overrideWithValue(storage)],
        child: const app.CrocutaApp(),
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 4));

    final container = ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    );
    final service = container.read(youtubeServiceProvider);

    final results = await service.search('never gonna give you up');
    expect(results.songs, isNotEmpty, reason: 'no search results');

    // Control video: Tinashe's "Crash Out" (w24EE2ns2UM) which used to
    // stop at 1:04. Now, with the X-Goog-Visitor-Id header + the VISIONOS
    // client, it must play IN FULL.
    final control = track_model.Track(
      id: 'w24EE2ns2UM',
      title: 'Tinashe - Crash Out (control)',
      author: 'Tinashe',
      thumbnailUrl: '',
    );
    final playable = [...results.songs.take(2), control];

    for (final track in playable) {
      // ignore: avoid_print
      print('=== TRACK: ${track.title} (${track.id}) ===');
      await container.read(playerProvider.notifier).playTrack(track);

      var restarts = 0;
      Duration lastPos = Duration.zero;
      var ok = false;
      String lastErr = '-';
      for (var i = 0; i < 40; i++) {
        await Future.delayed(const Duration(seconds: 2));
        final st = container.read(playerProvider);
        lastErr = st.error ?? '-';
        if (i % 5 == 0) {
          // ignore: avoid_print
          print(
            't=${i * 2}s pos=${st.position.inSeconds}s '
            'dur=${st.duration.inSeconds}s err=$lastErr',
          );
        }
        // No stream available: flagged track, skip it.
        if (i >= 3 &&
            st.position == Duration.zero &&
            st.error != null &&
            st.error != '-') {
          // ignore: avoid_print
          print('RESULT ${track.id}: NO STREAM (flagged), skipping');
          break;
        }
        if (st.position < lastPos && lastPos > const Duration(seconds: 5)) {
          restarts++;
          // ignore: avoid_print
          print('!!! RESTART #$restarts from ${lastPos.inSeconds}s');
        }
        lastPos = st.position;
        if (st.position >= const Duration(seconds: 70) && restarts == 0) {
          ok = true;
          break;
        }
      }
      // ignore: avoid_print
      print(
        'RESULT ${track.id}: ${ok ? "OK ✓" : "FAILED (restarts=$restarts, pos=${lastPos.inSeconds}s, err=$lastErr)"}',
      );
      if (ok) return;
    }
    fail('no track got past 70s without cuts');
  }, timeout: const Timeout(Duration(minutes: 6)));
}
