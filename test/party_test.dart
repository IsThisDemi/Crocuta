import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/providers.dart';
import 'package:crocuta/services/party.dart';
import 'package:crocuta/services/player_state.dart';
import 'package:crocuta/services/youtube_service.dart';

import 'support/fake_player.dart';

Track _song(String id) =>
    Track(id: id, title: 'Song $id', author: 'Band', thumbnailUrl: '');

/// A search that returns three songs and never touches the network.
class _FakeYouTube extends YouTubeService {
  @override
  Future<SearchSections> search(String query) async =>
      SearchSections(songs: [_song('s1'), _song('s2'), _song('s3')]);
}

void main() {
  group('guests take turns', () {
    test('the first guest song plays next', () {
      expect(partyInsertOffset([null, null], 'a'), 0);
      expect(partyInsertOffset([], 'a'), 0);
    });

    test('a newcomer waits at most one round', () {
      // a, a, a queued: b's first song goes right after a's first.
      expect(partyInsertOffset(['a', 'a', 'a', null], 'b'), 1);
    });

    test('everyone first, then everyone second', () {
      final queue = <String?>[null, null];
      void add(String g) => queue.insert(partyInsertOffset(queue, g), g);
      for (final g in ['a', 'a', 'b', 'a', 'c', 'b']) {
        add(g);
      }
      expect(queue, ['a', 'b', 'c', 'a', 'b', 'a', null, null]);
    });
  });

  test('guest names: trimmed, short, never empty', () {
    expect(partyGuestName('  Anna  '), 'Anna');
    expect(partyGuestName(''), 'Guest');
    expect(partyGuestName(null), 'Guest');
    expect(partyGuestName('a\u0000b\nc'), 'abc');
    expect(partyGuestName('x' * 40).length, 24);
  });

  group('the server', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late ProviderContainer container;
    late Uri base;
    late HttpClient client;

    setUp(() async {
      // The test binding answers every request with a 400: the party wants
      // real ones, over loopback.
      HttpOverrides.global = null;
      client = HttpClient();
      container = ProviderContainer(
        overrides: [
          playerProvider.overrideWith(
            () => FakePlayer(
              PlayerState(
                queue: [_song('now'), _song('host1')],
                currentIndex: 0,
              ),
            ),
          ),
          youtubeServiceProvider.overrideWithValue(_FakeYouTube()),
        ],
      );
      await container.read(partyProvider.notifier).start();
      final url = container.read(partyProvider).url;
      expect(url, isNotNull, reason: container.read(partyProvider).error);
      // The same server, over loopback.
      base = Uri.parse(url!).replace(host: '127.0.0.1');
    });

    tearDown(() async {
      await container.read(partyProvider.notifier).stop();
      container.dispose();
    });

    Future<(int, dynamic)> get(String path) async {
      final req = await client.getUrl(base.resolve(path));
      final res = await req.close();
      final body = await utf8.decodeStream(res);
      return (
        res.statusCode,
        res.headers.contentType?.mimeType == 'application/json'
            ? jsonDecode(body)
            : body,
      );
    }

    Future<Map> add(String id, String guest, String name) async {
      final req = await client.postUrl(base.resolve('add'));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'id': id, 'guest': guest, 'name': name}));
      final res = await req.close();
      return jsonDecode(await utf8.decodeStream(res)) as Map;
    }

    test('serves the page only with the key', () async {
      final (status, page) = await get('');
      expect(status, 200);
      expect(page as String, contains('Crocuta Party'));
      final req = await client.getUrl(base.replace(path: '/p/wrong/'));
      expect((await req.close()).statusCode, 404);
    });

    test('a guest searches, adds, and takes turns', () async {
      final (_, found) = await get('search?q=song&guest=g1');
      expect((found['songs'] as List).length, 3);

      expect((await add('s1', 'g1', 'Anna'))['ok'], isTrue);
      // Only songs the page's search returned.
      expect((await add('made-up', 'g1', 'Anna'))['ok'], isNot(true));
      // Already in the queue.
      expect((await add('s1', 'g2', 'Bo'))['ok'], isFalse);
      expect((await add('s2', 'g1', 'Anna'))['ok'], isTrue);
      expect((await add('s3', 'g2', 'Bo'))['ok'], isTrue);

      final queue = container.read(playerProvider).queue.map((t) => t.id);
      // Anna's first, Bo's first, Anna's second, then the host's.
      expect(queue, ['now', 's1', 's3', 's2', 'host1']);

      final (_, state) = await get('state?guest=g1');
      expect(state['now']['id'], 'now');
      expect(
        [for (final s in state['next']) s['guest']],
        ['Anna', 'Bo', 'Anna', null],
      );
      expect(state['mine'], 2);
      expect(container.read(partyProvider).guests.values.toSet(), {
        'Anna',
        'Bo',
      });
    });

    test('at most three songs waiting per guest', () async {
      await get('search?q=song&guest=g1');
      for (final id in ['s1', 's2', 's3']) {
        expect((await add(id, 'g1', 'Anna'))['ok'], isTrue);
      }
      container.read(playerProvider.notifier).removeFromQueue(1);
      // One of hers left the queue: a slot is free again, but s1 is gone
      // from the queue and can come back.
      expect((await add('s1', 'g1', 'Anna'))['ok'], isTrue);
      final r = await add('s1', 'g9', 'Cy');
      expect(r['ok'], isFalse);
    });
  });

  test('the QR address: the Wi-Fi before VPNs and virtual bridges', () {
    expect(
      partyHosts([
        ('bridge100', '192.168.139.3'),
        ('utun4', '192.168.255.22'),
        ('bridge101', '192.168.215.0'),
        ('en0', '192.168.0.20'),
        ('lo0', '127.0.0.1'),
      ]),
      ['192.168.0.20', '192.168.139.3', '192.168.255.22'],
    );
    expect(
      partyHosts([
        ('vEthernet (WSL)', '172.20.0.1'),
        ('Wi-Fi', '192.168.0.30'),
        ('Ethernet 2', '169.254.3.4'),
      ]),
      ['192.168.0.30', '172.20.0.1'],
    );
    expect(partyHosts([('lo0', '127.0.0.1')]), isEmpty);
  });
}
