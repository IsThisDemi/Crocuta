import 'package:flutter_test/flutter_test.dart';
import 'package:crocuta/screens/artist_screen.dart';

void main() {
  test('one column on a phone', () {
    expect(topSongColumns(430, 5), 1);
  });
  test('five songs on a wide window: two columns, not three', () {
    expect(topSongColumns(1100, 5), 2);
  });
  test('many songs on a wide window: three columns', () {
    expect(topSongColumns(1100, 10), 3);
  });
  test('two columns halfway', () {
    expect(topSongColumns(800, 10), 2);
  });
}
