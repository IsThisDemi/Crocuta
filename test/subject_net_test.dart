import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:crocuta/services/subject_net.dart';

/// A fake photo, wider than tall, in JPEG like the covers.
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

/// A fake network that answers with [at] for each point of the square, from
/// 0 to 1, scaled like a real network (which does not already come out
/// between 0 and 1).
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
  test("a compact subject stands out, as big as the image", () {
    // A disc in the center, like a person.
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
    // The colors are those of the photo.
    expect(out.getPixel(150, 110).g, closeTo(90, 6));
  });

  test('a cover with only lettering stays flat', () {
    // Thin lines, like letters: a very long outline for the area.
    final png = liftSubject(
      _photo(),
      _net((x, y) => (x * 120).floor().isEven && y > 0.3 && y < 0.7 ? 1 : 0),
    );
    expect(png, isNull);
  });

  test('an uncertain subject stays flat: it would be a halo', () {
    // A small sure core in a wide fog at half.
    final png = liftSubject(
      _photo(),
      _net((x, y) {
        final d = math.sqrt(math.pow(x - 0.5, 2) + math.pow(y - 0.5, 2));
        return d < 0.08 ? 1 : (d < 0.4 ? 0.5 : 0);
      }),
    );
    expect(png, isNull);
  });

  test("neither too small, nor the whole image", () {
    expect(liftSubject(_photo(), _net((x, y) => 1 - x * 0.01)), isNull);
    expect(
      liftSubject(_photo(), _net((x, y) => x < 0.1 && y < 0.1 ? 1 : 0)),
      isNull,
    );
  });

  test("a large image is processed at 1024 on a side", () {
    final png = liftSubject(
      _photo(width: 2048, height: 1536),
      _net((x, y) => x > 0.3 && x < 0.7 && y > 0.2 ? 1 : 0),
    );
    final out = img.decodePng(png!)!;
    expect(out.width, 1024);
    expect(out.height, 768);
  });

  test('a file that is not an image does not stand out', () {
    expect(
      liftSubject(Uint8List.fromList([1, 2, 3]), (_) => Float32List(0)),
      isNull,
    );
  });
}
