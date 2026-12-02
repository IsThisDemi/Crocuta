import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/services/youtube_service.dart';

void main() {
  // The real results of the "Songs" search for "PinkPantheress Romeo".
  const romeo = <SongCandidate>[
    (id: 'yyJNQ5zcZuI', title: 'Romeo', artists: 'PinkPantheress'),
    (
      id: 'a9GKynNFdX4',
      title: 'Romeo + Rachel Chinouriri (feat. Rachel Chinouriri)',
      artists: 'PinkPantheress',
    ),
    (
      id: 'sKRu1gJTshs',
      title: 'Romeo + Ravyn Lenae (feat. Ravyn Lenae)',
      artists: 'PinkPantheress',
    ),
  ];

  test('the Romeo music video finds the song, not a remix', () {
    expect(
      YouTubeService.pickSongVersion(
        'Romeo (Official Video)',
        'PinkPantheress',
        romeo,
      ),
      'yyJNQ5zcZuI',
    );
  });

  test("strips what describes the video, and the leading artist", () {
    for (final t in [
      'Romeo (Official Video)',
      'Romeo [Official Music Video]',
      'Romeo (Lyric Video)',
      'Romeo (Visualizer)',
      'PinkPantheress - Romeo (Official 4K Video)',
      'Romeo',
    ]) {
      expect(
        YouTubeService.songTitleKey(t, artist: 'PinkPantheress'),
        'romeo',
        reason: t,
      );
    }
  });

  test('leaves alone the parentheses that are part of the title', () {
    expect(
      YouTubeService.songTitleKey('Pain (feat. Someone)'),
      isNot(YouTubeService.songTitleKey('Pain')),
    );
  });

  test(
    "if the identical one is missing, the radio edit by the same artist will do",
    () {
      const mina = <SongCandidate>[
        (id: 'radio', title: 'Vento di passione (Radio edit)', artists: 'Mina'),
        (
          id: 'pino',
          title: 'Vento di passione',
          artists: 'Pino Daniele & Giorgia',
        ),
        (id: 'live', title: 'Vento Di Passione (Live)', artists: 'Lina Sastri'),
      ];
      expect(
        YouTubeService.pickSongVersion(
          'Mina - Vento di passione (Official Video)',
          'Mina',
          mina,
        ),
        'radio',
      );
      // Where the identical one exists, it wins.
      expect(
        YouTubeService.pickSongVersion(
          'Romeo (Official Video)',
          'PinkPantheress',
          [
            (
              id: 'edit',
              title: 'Romeo (Radio Edit)',
              artists: 'PinkPantheress',
            ),
            ...romeo,
          ],
        ),
        'yyJNQ5zcZuI',
      );
      // A live version remains something else.
      expect(
        YouTubeService.pickSongVersion(
          'Romeo (Official Video)',
          'PinkPantheress',
          [(id: 'live', title: 'Romeo (Live)', artists: 'PinkPantheress')],
        ),
        isNull,
      );
    },
  );

  test('a different artist doesn\'t count, even with the same title', () {
    expect(
      YouTubeService.pickSongVersion(
        'Romeo (Official Video)',
        'Petey Pablo',
        romeo,
      ),
      isNull,
    );
  });

  test('no matching song: the video stays', () {
    expect(
      YouTubeService.pickSongVersion(
        'Romeo (Live at Glastonbury)',
        'PinkPantheress',
        romeo,
      ),
      isNull,
    );
  });

  group('with the real YouTube responses', () {
    // Recorded from music.youtube.com: the "next" queue of the Romeo
    // music video and the "Songs" search that follows it.
    final next = File('test/fixtures/next_romeo_video.json').readAsStringSync();
    final songs = File(
      'test/fixtures/search_songs_romeo.json',
    ).readAsStringSync();

    Future<(String, List<String>)> resolve(String id) {
      final asked = <String>[];
      final client = MockClient((req) async {
        asked.add(req.url.path.split('/').last);
        return http.Response(
          req.url.path.endsWith('/next') ? next : songs,
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      return http.runWithClient(() async {
        final saved = <String, String>{};
        final s = YouTubeService(
          onAudioIdResolved: (id, audio, _) async => saved[id] = audio,
        );
        final audio = await s.audioIdFor(id);
        expect(saved[id], audio, reason: 'a certain answer is remembered');
        return (audio, asked);
      }, () => client);
    }

    test('the music video plays the song', () async {
      final (audio, asked) = await resolve('X18av7mN7Rw');
      expect(audio, 'yyJNQ5zcZuI');
      expect(asked, ['next', 'search']);
    });

    test('the video presents itself as the song', () async {
      final seen = <Track>[];
      final client = MockClient(
        (req) async => http.Response(
          req.url.path.endsWith('/next') ? next : songs,
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      );
      final s = YouTubeService(onTracksSeen: (t) async => seen.addAll(t));
      const video = Track(
        id: 'X18av7mN7Rw',
        title: 'Romeo (Official Video)',
        author: 'PinkPantheress',
        thumbnailUrl: 'https://i.ytimg.com/vi/X18av7mN7Rw/hq720.jpg',
        duration: Duration(minutes: 3, seconds: 10),
      );
      final song = await http.runWithClient(
        () => s.songVersionFor(video),
        () => client,
      );
      expect(song, isNotNull);
      expect(song!.id, video.id, reason: "the track's identity stays");
      expect(song.title, 'Romeo');
      expect(song.albumName, 'Fancy That');
      expect(song.duration, const Duration(minutes: 2, seconds: 35));
      expect(song.thumbnailUrl, isNot(contains('i.ytimg.com/vi/')));
      // The saved copies are re-skinned right away.
      expect(seen.map((t) => t.title), contains('Romeo'));
    });

    test("once known, nothing is asked again", () async {
      final s = YouTubeService(initialAudioIds: {'X18av7mN7Rw': 'yyJNQ5zcZuI'});
      final client = MockClient((_) async => fail('nessuna richiesta'));
      final audio = await http.runWithClient(
        () => s.audioIdFor('X18av7mN7Rw'),
        () => client,
      );
      expect(audio, 'yyJNQ5zcZuI');
    });

    test('if the network doesn\'t answer, it plays what is there', () async {
      final saved = <String, String>{};
      final client = MockClient((_) async => http.Response('', 500));
      final s = YouTubeService(
        onAudioIdResolved: (id, audio, _) async => saved[id] = audio,
      );
      final audio = await http.runWithClient(
        () => s.audioIdFor('X18av7mN7Rw'),
        () => client,
      );
      expect(audio, 'X18av7mN7Rw');
      expect(saved, isEmpty, reason: 'an error is not remembered');
    });
  });
}
