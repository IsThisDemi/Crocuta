import 'package:flutter_test/flutter_test.dart';
import 'package:crocuta/models/track.dart';

Track _t(String? plays) =>
    Track(id: 'x', title: 't', author: 'a', thumbnailUrl: '', plays: plays);

void main() {
  test('the final word disappears, the number stays', () {
    // Real strings returned by YouTube Music with hl=it.
    expect(_t('3,8 Mln riproduzioni').playsShort, '3,8 Mln');
    expect(_t('12 Mln riproduzioni').playsShort, '12 Mln');
    expect(_t('1,2 Mln di riproduzioni').playsShort, '1,2 Mln');
    expect(_t('987 mila riproduzioni').playsShort, '987 mila');
    expect(_t('4.1M plays').playsShort, '4.1M');
  });

  test('without data nothing is shown', () {
    expect(_t(null).playsShort, isNull);
    expect(_t('').playsShort, isNull);
  });

  test('a string without the word stays whole', () {
    // Better to show it as it is than to return nothing.
    expect(_t('7 Mln').playsShort, '7 Mln');
  });
}
