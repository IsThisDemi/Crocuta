import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/services/mpris.dart';

void main() {
  test("l'id del brano diventa un percorso D-Bus valido", () {
    final p = mprisTrackPath('aB3-x_Z9');
    expect(p.value, '/dev/riccardo/crocuta/track/taB3_2dx_5fZ9');
    expect(
      mprisTrackPath(null).value,
      '/org/mpris/MediaPlayer2/TrackList/NoTrack',
    );
  });

  test('i metadati: titolo, artisti, durata in microsecondi, copertina', () {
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

  test('senza brano: fermo, e solo il segnaposto', () {
    const s = MprisState.stopped();
    expect(s.status, 'Stopped');
    expect(mprisMetadata(s).keys, ['mpris:trackid']);
  });
}
