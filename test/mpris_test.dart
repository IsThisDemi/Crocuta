import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/services/mpris.dart';

void main() {
  test('the track id becomes a valid D-Bus path', () {
    final p = mprisTrackPath('aB3-x_Z9');
    expect(p.value, '/dev/riccardo/crocuta/track/taB3_2dx_5fZ9');
    expect(
      mprisTrackPath(null).value,
      '/org/mpris/MediaPlayer2/TrackList/NoTrack',
    );
  });

  test('metadata: title, artists, duration in microseconds, cover', () {
    final m = mprisMetadata(
      const MprisState(
        trackId: 'abc',
        title: 'Song',
        artist: 'Artist',
        artworkUrl: 'https://example.com/a.jpg',
        playing: true,
        position: Duration(seconds: 3),
        duration: Duration(minutes: 3),
        hasNext: true,
        hasPrevious: true,
      ),
    );
    expect(m['xesam:title'], const DBusString('Song'));
    expect(m['xesam:artist'], DBusArray.string(['Artist']));
    expect(m['mpris:length'], const DBusInt64(180000000));
    expect(m['mpris:artUrl'], const DBusString('https://example.com/a.jpg'));
    expect(m['mpris:trackid'], mprisTrackPath('abc'));
  });

  test('without a track: stopped, and only the placeholder', () {
    const s = MprisState.stopped();
    expect(s.status, 'Stopped');
    expect(mprisMetadata(s).keys, ['mpris:trackid']);
  });
}
