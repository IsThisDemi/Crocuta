import 'package:flutter_test/flutter_test.dart';
import 'package:crocuta/services/sync_service.dart';

Map<String, dynamic> _track(String id, {String title = 't'}) => {
  'id': id,
  'title': title,
  'author': 'a',
  'thumbnailUrl': 'https://yt3.googleusercontent.com/$id',
};

Map<String, dynamic> _side({
  List<String> favs = const [],
  Map<String, int> favMarks = const {},
  Map<String, int> favGraves = const {},
  List<Map<String, dynamic>> playlists = const [],
  Map<String, int> plMarks = const {},
  Map<String, int> plGraves = const {},
  Map<String, dynamic> stats = const {},
  List<Map<String, dynamic>> followed = const [],
  Map<String, int> arMarks = const {},
  Map<String, int> arGraves = const {},
}) => {
  'favorites': [for (final id in favs) _track(id)],
  'recent': <dynamic>[],
  'playlists': playlists,
  'followed': followed,
  'stats': stats,
  'marks': {
    'fav': favMarks,
    'recent': <String, int>{},
    'pl': plMarks,
    'artist': arMarks,
  },
  'graves': {
    'fav': favGraves,
    'recent': <String, int>{},
    'pl': plGraves,
    'artist': arGraves,
  },
};

List<String> _ids(Map<String, dynamic> out, String key) => [
  for (final t in out[key] as List) (t as Map)['id'] as String,
];

void main() {
  test('the favorites of the two devices merge', () {
    final out = SyncService.mergeForTest(
      local: _side(favs: ['a'], favMarks: {'a': 100}),
      remote: _side(favs: ['b'], favMarks: {'b': 200}),
    );
    expect(_ids(out, 'favorites').toSet(), {'a', 'b'});
  });

  test('a more recent deletion beats the addition', () {
    // The case that breaks naive syncs: the device that fell behind still
    // has the favorite and would push it back up.
    final out = SyncService.mergeForTest(
      local: _side(favs: ['a'], favMarks: {'a': 100}),
      remote: _side(favGraves: {'a': 300}),
    );
    expect(_ids(out, 'favorites'), isEmpty);
  });

  test('a re-add after the deletion wins in turn', () {
    final out = SyncService.mergeForTest(
      local: _side(favs: ['a'], favMarks: {'a': 500}),
      remote: _side(favGraves: {'a': 300}),
    );
    expect(_ids(out, 'favorites'), ['a']);
  });

  test('the merge is stable: redoing it does not change the result', () {
    // Two devices syncing in turn must converge, not oscillate.
    final first = SyncService.mergeForTest(
      local: _side(favs: ['a'], favMarks: {'a': 100}),
      remote: _side(favs: ['b'], favMarks: {'b': 200}, favGraves: {'c': 50}),
    );
    final second = SyncService.mergeForTest(local: first, remote: first);
    expect(_ids(second, 'favorites').toSet(), _ids(first, 'favorites').toSet());
    expect(second['graves'], first['graves']);
  });

  test('for a playlist the most recent version wins, whole', () {
    final out = SyncService.mergeForTest(
      local: _side(
        playlists: [
          {
            'id': 'p1',
            'name': 'Vecchia',
            'tracks': [_track('a')],
          },
        ],
        plMarks: {'p1': 100},
      ),
      remote: _side(
        playlists: [
          {
            'id': 'p1',
            'name': 'Nuova',
            'tracks': [_track('a'), _track('b')],
          },
        ],
        plMarks: {'p1': 900},
      ),
    );
    final pls = out['playlists'] as List;
    expect(pls, hasLength(1));
    expect((pls.first as Map)['name'], 'Nuova');
    expect(((pls.first as Map)['tracks'] as List), hasLength(2));
  });

  test('a deleted playlist does not come back', () {
    final out = SyncService.mergeForTest(
      local: _side(
        playlists: [
          {'id': 'p1', 'name': 'x', 'tracks': <dynamic>[]},
        ],
        plMarks: {'p1': 100},
      ),
      remote: _side(plGraves: {'p1': 400}),
    );
    expect(out['playlists'], isEmpty);
  });

  test('stats take the maximum, not the sum', () {
    // Summing would count already-synced listens twice, and the number
    // would grow by itself on every pass.
    final out = SyncService.mergeForTest(
      local: _side(
        stats: {
          'a': {'count': 5, 'totalSeconds': 300, 'lastPlayed': 10},
        },
      ),
      remote: _side(
        stats: {
          'a': {'count': 3, 'totalSeconds': 900, 'lastPlayed': 99},
        },
      ),
    );
    final a = (out['stats'] as Map)['a'] as Map;
    expect(a['count'], 5);
    expect(a['totalSeconds'], 900);
    expect(a['lastPlayed'], 99);
  });

  test('without configuration it stays off', () {
    expect(SyncService.isConfigured, isFalse);
  });

  test('followed artists merge, and unfollowing wins', () {
    final out = SyncService.mergeForTest(
      local: _side(
        followed: [
          {'browseId': 'UC1', 'name': 'Uno'},
        ],
        arMarks: {'UC1': 100},
      ),
      remote: _side(
        followed: [
          {'browseId': 'UC2', 'name': 'Due'},
        ],
        arMarks: {'UC2': 200},
        arGraves: {'UC1': 300},
      ),
    );
    final ids = [
      for (final a in out['followed'] as List) (a as Map)['browseId'],
    ];
    expect(ids, ['UC2']);
  });

  test("the listens of the two devices merge, without counting them twice", () {
    final mac = {
      ..._side(),
      'log': {
        'a': [
          [100, 200],
          [300, 180],
        ],
      },
      'statTracks': {'a': _track('a', title: 'dal Mac')},
    };
    final phone = {
      ..._side(),
      'log': {
        // The same listen as the one at 300, already back from Drive, and a new one.
        'a': [
          [300, 180],
          [500, 60],
        ],
        'b': [
          [400, 120],
        ],
      },
      'statTracks': {'b': _track('b', title: 'dal telefono')},
    };

    final once = SyncService.mergeForTest(local: mac, remote: phone);
    final log = once['log'] as Map;
    expect(log['a'], [
      [100, 200],
      [300, 180],
      [500, 60],
    ]);
    expect(log['b'], [
      [400, 120],
    ]);
    // The Mac now knows which song the one played on the phone is.
    expect((once['statTracks'] as Map).keys, containsAll(['a', 'b']));

    // A second pass with what is already on Drive adds nothing: that is
    // the flaw a sum would have had.
    final twice = SyncService.mergeForTest(local: once, remote: once);
    expect(twice['log'], once['log']);
  });

  test('an old device, with no log, does not delete it', () {
    final withLog = {
      ..._side(),
      'log': {
        'a': [
          [100, 200],
        ],
      },
    };
    final out = SyncService.mergeForTest(local: withLog, remote: _side());
    expect((out['log'] as Map)['a'], [
      [100, 200],
    ]);
  });

  test('hand-set transitions: the newer change wins, a reset included', () {
    final local = _side()
      ..['mixes'] = {
        'a>b': {'k': 'fade', 't': 100},
        'c>d': {'k': 'echo', 't': 500},
      };
    final remote = _side()
      ..['mixes'] = {
        'a>b': {'k': 'filterBuild', 'b': 8, 't': 200},
        // Reset to Auto on the other device, after the local choice.
        'c>d': {'t': 600},
        'e>f': {'k': 'cut', 't': 50},
      };
    final out = SyncService.mergeForTest(local: local, remote: remote);
    final mixes = out['mixes'] as Map;
    expect(mixes['a>b'], {'k': 'filterBuild', 'b': 8, 't': 200});
    expect(mixes['c>d'], {'t': 600});
    expect(mixes['e>f'], {'k': 'cut', 't': 50});
  });

  test('a device without mixes yet keeps the other one\'s', () {
    final remote = _side()
      ..['mixes'] = {
        'a>b': {'k': 'fade', 't': 100},
      };
    final out = SyncService.mergeForTest(local: _side(), remote: remote);
    expect((out['mixes'] as Map).keys, ['a>b']);
  });
}
