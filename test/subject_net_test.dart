import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:crocuta/services/subject_net.dart';

/// Una foto finta, piu' larga che alta, in JPEG come le copertine.
Uint8List _photo({int width = 300, int height = 200}) {
  final image = img.Image(width: width, height: height);
  for (final p in image) {
    p
      ..r = 40 + p.x % 200
      ..g = 90
      ..b = 160 + p.y % 90;
  }
  return img.encodeJpg(image);
}

/// Una rete finta che risponde con [at] per ogni punto del quadrato, da 0
/// a 1, scalato come una rete vera (che non esce gia' tra 0 e 1).
Float32List Function(Float32List) _net(double Function(double x, double y) at) {
  return (input) {
    expect(input.length, 3 * subjectNetSize * subjectNetSize);
    const n = subjectNetSize;
    return Float32List.fromList([
      for (var y = 0; y < n; y++)
        for (var x = 0; x < n; x++) at(x / n, y / n) * 7 - 3,
    ]);
  };
}

void main() {
  test("un soggetto compatto si stacca, grande quanto l'immagine", () {
    // Un disco al centro, come una persona.
    final png = liftSubject(
      _photo(),
      _net((x, y) {
        final d = math.sqrt(math.pow(x - 0.5, 2) + math.pow(y - 0.55, 2));
        return d < 0.3 ? 1 : 0;
      }),
    );
    expect(png, isNotNull);
    final out = img.decodePng(png!)!;
    expect(out.width, 300);
    expect(out.height, 200);
    expect(out.numChannels, 4);
    expect(out.getPixel(150, 110).a, 255);
    expect(out.getPixel(3, 3).a, 0);
    // I colori sono quelli della foto.
    expect(out.getPixel(150, 110).g, closeTo(90, 6));
  });

  test('una copertina di sole scritte resta piatta', () {
    // Righe sottili, come lettere: un contorno lunghissimo per l'area.
    final png = liftSubject(
      _photo(),
      _net((x, y) => (x * 120).floor().isEven && y > 0.3 && y < 0.7 ? 1 : 0),
    );
    expect(png, isNull);
  });

  test('un soggetto incerto resta piatto: sarebbe un alone', () {
    // Un nucleo sicuro piccolo in una nebbia larga a meta'.
    final png = liftSubject(
      _photo(),
      _net((x, y) {
        final d = math.sqrt(math.pow(x - 0.5, 2) + math.pow(y - 0.5, 2));
        return d < 0.08 ? 1 : (d < 0.4 ? 0.5 : 0);
      }),
    );
    expect(png, isNull);
  });

  test("ne' troppo piccolo, ne' tutta l'immagine", () {
    expect(liftSubject(_photo(), _net((x, y) => 1 - x * 0.01)), isNull);
    expect(
      liftSubject(_photo(), _net((x, y) => x < 0.1 && y < 0.1 ? 1 : 0)),
      isNull,
    );
  });

  test("un'immagine grande si lavora a 1024 di lato", () {
    final png = liftSubject(
      _photo(width: 2048, height: 1536),
      _net((x, y) => x > 0.3 && x < 0.7 && y > 0.2 ? 1 : 0),
    );
    final out = img.decodePng(png!)!;
    expect(out.width, 1024);
    expect(out.height, 768);
  });

  test('un file che non e\' un\'immagine non si stacca', () {
    expect(
      liftSubject(Uint8List.fromList([1, 2, 3]), (_) => Float32List(0)),
      isNull,
    );
  });
}
