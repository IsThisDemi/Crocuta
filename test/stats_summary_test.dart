import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/screens/stats_screen.dart';

void main() {
  test('listening time reads as hours, no mental conversion needed', () {
    // "188 minutes" is a raw unit: it is three hours and eight minutes.
    expect(listeningTime(188), '3 h 8 min');
    expect(listeningTime(45), '45 min');
    expect(listeningTime(60), '1 h');
    expect(listeningTime(120), '2 h');
    expect(listeningTime(0), '0 min');
    expect(listeningTime(59), '59 min');
    expect(listeningTime(61), '1 h 1 min');
  });
}
