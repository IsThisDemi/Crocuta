import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/track.dart';
import 'package:crocuta/widgets/artist_links.dart';

Track t(String title, String author) =>
    Track(id: 'x', title: title, author: author, thumbnailUrl: '');

void main() {
  test('splits artists on the separators used by YouTube Music', () {
    expect(ArtistLinks.splitArtists('Tizio, Caio & Sempronio'), [
      'Tizio',
      'Caio',
      'Sempronio',
    ]);
    expect(ArtistLinks.splitArtists('Tizio feat. Caio'), ['Tizio', 'Caio']);
    expect(ArtistLinks.splitArtists('Tizio ft Caio'), ['Tizio', 'Caio']);
  });

  test('does not split names containing x or and', () {
    // "x" and "and" only separate when surrounded by spaces.
    expect(ArtistLinks.splitArtists('Maxwell'), ['Maxwell']);
    expect(ArtistLinks.splitArtists('Portishead'), ['Portishead']);
    expect(ArtistLinks.splitArtists('Tizio x Caio'), ['Tizio', 'Caio']);
  });

  test('finds the guests in the title', () {
    // Real case: the artist field only has the main performer, the guests
    // are in parentheses in the title.
    expect(
      ArtistLinks.featuredFromTitle('CLUB TEST (con IvanBi, Diss Gacha)'),
      ['IvanBi', 'Diss Gacha'],
    );
    expect(ArtistLinks.featuredFromTitle('Brano (feat. Tizio)'), ['Tizio']);
  });

  test('merges artist and guests without repetitions', () {
    // The title of this track repeats the same group twice: the names
    // must appear only once.
    final names = ArtistLinks.allArtists(
      t('CLUB TEST (con IvanBi, Diss Gacha) (con IvanBi e Diss Gacha)', 'Sala'),
    );
    expect(names, ['Sala', 'IvanBi', 'Diss Gacha']);
  });

  test('a title without parentheses adds nothing', () {
    expect(ArtistLinks.allArtists(t('Brano semplice', 'Tizio')), ['Tizio']);
  });
}
