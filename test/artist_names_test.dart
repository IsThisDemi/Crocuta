import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/models/artist_names.dart';

void main() {
  group('dedupeFeatGroups', () {
    test('removes the repeated group that comes from YouTube Music', () {
      // Real titles: the group is written twice, the second time with "e"
      // instead of the comma.
      expect(
        ArtistNames.dedupeFeatGroups(
          'CLUB TEST (con IvanBi, Diss Gacha) (con IvanBi e Diss Gacha)',
        ),
        'CLUB TEST (con IvanBi, Diss Gacha)',
      );
      expect(
        ArtistNames.dedupeFeatGroups(
          'A.D.H.D. (con Datkid, Melons) (con Datkid e Melons)',
        ),
        'A.D.H.D. (con Datkid, Melons)',
      );
    });

    test('leaves a title with a single group alone', () {
      const one = 'Pura Purissima (con Nerissima Serpe)';
      expect(ArtistNames.dedupeFeatGroups(one), one);
      expect(ArtistNames.dedupeFeatGroups('MUSICA TRAP'), 'MUSICA TRAP');
    });

    test('loses no name', () {
      // The second group names someone the first doesn't: it must be
      // kept, otherwise an artist would vanish from the title.
      const both = 'Brano (con Tizio, Caio) (feat. Sempronio)';
      expect(ArtistNames.dedupeFeatGroups(both), both);
    });

    test('also removes a group contained in an earlier one', () {
      expect(
        ArtistNames.dedupeFeatGroups('Brano (con Tizio, Caio) (feat. Tizio)'),
        'Brano (con Tizio, Caio)',
      );
    });

    test('ignores case and separator form', () {
      expect(
        ArtistNames.dedupeFeatGroups(
          'Brano (feat. Tizio & Caio) (CON caio, TIZIO)',
        ),
        'Brano (feat. Tizio & Caio)',
      );
    });

    test('leaves no double spaces', () {
      final out = ArtistNames.dedupeFeatGroups(
        'Brano (con Tizio) (con Tizio) finale',
      );
      expect(out, 'Brano (con Tizio) finale');
      expect(out.contains('  '), isFalse);
    });

    test('guests stay readable after cleanup', () {
      // Deduplication must not make an artist invisible to whoever reads
      // the title to build the links.
      final clean = ArtistNames.dedupeFeatGroups(
        'CLUB TEST (con IvanBi, Diss Gacha) (con IvanBi e Diss Gacha)',
      );
      expect(ArtistNames.featuredFromTitle(clean), ['IvanBi', 'Diss Gacha']);
    });
  });
}
