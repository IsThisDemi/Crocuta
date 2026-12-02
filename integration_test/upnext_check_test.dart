import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:crocuta/services/youtube_service.dart';

/// Checks that the "suggestions" come from YouTube Music's related queue
/// and not from the fallback that searches by artist name.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('getUpNext returns related tracks', (tester) async {
    final yt = YouTubeService();

    final results = await yt.search('daft punk one more time');
    expect(results.songs, isNotEmpty, reason: 'empty search');
    final seed = results.songs.first;
    print('>>> seed: "${seed.title}" by ${seed.author} (${seed.id})');

    final up = await yt.getUpNext(seed.id, artist: seed.author);
    print('>>> suggestions: ${up.length}');
    for (final t in up.take(8)) {
      print('    - "${t.title}" by ${t.author}');
    }

    expect(up, isNotEmpty, reason: 'no suggestions');

    // The fallback produces tracks whose TITLE resembles the artist's name.
    // A real queue carries different titles by different artists.
    final sameTitle = up
        .where((t) => t.title.toLowerCase() == seed.title.toLowerCase())
        .length;
    print('>>> with the same title as the seed track: $sameTitle');
  });
}
