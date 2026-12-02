import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/design/tokens.dart';
import 'package:crocuta/widgets/artwork_backdrop.dart';

/// The WCAG contrast between two colors.
double contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

/// The background under the metadata after the scrim, blended in sRGB as the
/// real app does.
Color veiled(Color lightest) => Color.lerp(
  ArtworkBackdrop.predictedBackground(lightest),
  Colors.black,
  ArtworkBackdrop.scrimFor(lightest),
)!;

void main() {
  test('a dark cover stays as it was', () {
    expect(ArtworkBackdrop.scrimFor(const Color(0xFF1A1A2E)), 0);
  });

  test('on a light cover the metadata become readable again', () {
    // The lightest band of "early life crisis", read from the cover.
    const lightest = Color(0xFF8C8C7D);
    final before = ArtworkBackdrop.predictedBackground(lightest);
    expect(contrast(AppColors.text2, before), lessThan(2.5));
    expect(
      contrast(AppColors.text2, veiled(lightest)),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('even on an almost white cover', () {
    expect(
      contrast(AppColors.text2, veiled(const Color(0xFFF4F4F4))),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('the scrim is what is needed, no more', () {
    // The rejected attempt dimmed the page almost to black. On that
    // cover the right scrim sits around half: enough to read,
    // little enough to leave the color.
    final a = ArtworkBackdrop.scrimFor(const Color(0xFF8C8C7D));
    expect(a, inInclusiveRange(0.4, 0.6));
  });

  test("the page's tint stays its own", () {
    const lilac = Color(0xFFB4A0D2);
    final src = HSVColor.fromColor(ArtworkBackdrop.predictedBackground(lilac));
    final out = HSVColor.fromColor(veiled(lilac));
    expect((out.hue - src.hue).abs(), lessThan(3));
    expect(out.saturation, closeTo(src.saturation, 0.03));
  });

  test('the scrim grows with brightness, without jumps', () {
    var last = -1.0;
    for (var v = 0; v <= 255; v += 5) {
      final a = ArtworkBackdrop.scrimFor(Color.fromARGB(255, v, v, v));
      expect(a, greaterThanOrEqualTo(last));
      last = a;
    }
  });

  // The player's live background: more color, but the metadata must stay
  // as readable as on the quiet background.
  group('live background', () {
    test('the scrim is never less than the quiet one', () {
      for (var v = 0; v <= 255; v += 15) {
        final c = Color.fromARGB(255, v, v, v);
        expect(
          ArtworkBackdrop.vividScrimFor(c),
          greaterThanOrEqualTo(ArtworkBackdrop.scrimFor(c)),
        );
      }
      // And the gradient at text height is no lighter than
      // the one scrimFor counts on (18%).
      expect(ArtworkBackdrop.vividGradientAtText, greaterThanOrEqualTo(0.18));
    });

    test('the texture colors hold up the metadata', () {
      for (final base in const [
        Color(0xFF1E4D6B),
        Color(0xFFE8D020), // yellow: the lightest case at equal HSL
        Color(0xFFFF2D55),
        Color(0xFF30D158),
      ]) {
        for (final c in ArtworkBackdrop.vividColors(base, null)) {
          // Under the text the texture has on top the minimum scrim and the
          // gradient, blended in sRGB as the app does.
          final under = Color.lerp(
            Color.lerp(c, Colors.black, ArtworkBackdrop.vividScrimFor(null))!,
            Colors.black,
            ArtworkBackdrop.vividGradientAtText,
          )!;
          expect(
            contrast(AppColors.text2, under),
            greaterThanOrEqualTo(4.5),
            reason: '$c over $base',
          );
        }
      }
    });

    test('a gray cover is not tinted', () {
      for (final c in ArtworkBackdrop.vividColors(
        const Color(0xFF6E6E6E),
        null,
      )) {
        expect(HSLColor.fromColor(c).saturation, lessThan(0.08));
      }
    });
  });
}
