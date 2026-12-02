import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/services/stem_separator.dart';

/// A network that separates nothing: it returns the whole mix as "vocals".
class _Identity implements SpectrogramNet {
  int calls = 0;
  @override
  Float32List run(Float32List spec) {
    calls++;
    return Float32List.fromList(spec);
  }
}

Float32List _tone(int n, double hz, {double phase = 0}) =>
    Float32List.fromList([
      for (var i = 0; i < n; i++)
        0.5 * math.sin(2 * math.pi * hz * i / 44100 + phase),
    ]);

double _maxErr(Float32List a, Float32List b) {
  var m = 0.0;
  for (var i = 0; i < a.length; i++) {
    m = math.max(m, (a[i] - b[i]).abs());
  }
  return m;
}

void main() {
  // Tiny but with all the bands going to the network: the reconstruction
  // must be exact, and with a signal many blocks long you can see whether
  // the edges between one block and the next line up.
  const tiny = MdxConfig(nFft: 64, hop: 16, dimF: 33, dimT: 16, compensate: 1);

  test(
    'with the identity network the vocals are the mix, even across blocks',
    () {
      final l = Float32List.fromList([
        for (var i = 0; i < 1000; i++)
          math.sin(i * 0.37) + 0.3 * math.cos(i * 1.9),
      ]);
      final r = Float32List.fromList([
        for (var i = 0; i < 1000; i++) math.sin(i * 0.11),
      ]);
      final net = _Identity();
      final s = StemSeparator(net, tiny).separate(l, r);
      expect(net.calls, greaterThan(5)); // really several blocks
      expect(_maxErr(s.vocalsL, l), lessThan(1e-5));
      expect(_maxErr(s.vocalsR, r), lessThan(1e-5));
      for (final x in [...s.baseL, ...s.baseR]) {
        expect(x.abs(), lessThan(1e-5));
      }
    },
  );

  test('vocals plus instrumental always rebuild the song', () {
    final l = _tone(700, 440);
    final r = _tone(700, 660);
    final s = StemSeparator(_Identity(), tiny).separate(l, r);
    for (var i = 0; i < l.length; i++) {
      expect(s.vocalsL[i] + s.baseL[i], closeTo(l[i], 1e-6));
      expect(s.vocalsR[i] + s.baseR[i], closeTo(r[i], 1e-6));
    }
  });

  test('with the real model the vocals come out compensated and without the '
      'high bands', () {
    // An A at 440 Hz is below the 3072 bands: it passes, boosted by 1.021.
    final l = _tone(44100, 440);
    final r = _tone(44100, 440, phase: 1);
    final s = StemSeparator(_Identity()).separate(l, r);
    for (var i = 1000; i < 43000; i += 997) {
      expect(s.vocalsL[i], closeTo(l[i] * 1.021, 1e-3));
      expect(s.vocalsR[i], closeTo(r[i] * 1.021, 1e-3));
    }
  });
}
