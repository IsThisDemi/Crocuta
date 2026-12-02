import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/design/accent.dart';
import 'package:crocuta/design/app_theme.dart';

// Colours have 8-bit channels, so the Color -> HSL -> Color -> HSL round trip
// never gives back the exact clamp value: 0.72 comes back as 0.7216.
// The limit is checked with a tolerance of one quantization step.
const _eps = 1 / 255;

void main() {
  test('without a cover the brand purple stays', () {
    expect(toneMapAccent(null), AppColors.irisBright);
  });

  test('a dark, saturated tint is lightened until it reads', () {
    // Typical output of dominantColorOf: dark and saturated, unusable
    // in the foreground on an almost black background.
    const darkTeal = Color(0xFF0A3D3A);
    final mapped = HSLColor.fromColor(toneMapAccent(darkTeal));

    expect(mapped.lightness, greaterThanOrEqualTo(0.55 - _eps));
    expect(mapped.lightness, lessThanOrEqualTo(0.72 + _eps));
    // The tint must not change: it is still the cover's colour.
    expect(mapped.hue, closeTo(HSLColor.fromColor(darkTeal).hue, 1.0));
  });

  test('a beige cover stays muted but readable', () {
    // Saturation 0.24: little, but there is a tint. It must be kept, not
    // replaced.
    const beige = Color(0xFFD8CFC0);
    final mapped = HSLColor.fromColor(toneMapAccent(beige));
    expect(mapped.lightness, lessThanOrEqualTo(0.72 + _eps));
    expect(toneMapAccent(beige), isNot(AppColors.irisBright));
  });

  test('saturation is held in the useful band', () {
    const neon = Color(0xFF00FF66);
    final mapped = HSLColor.fromColor(toneMapAccent(neon));
    expect(mapped.saturation, lessThanOrEqualTo(0.85 + _eps));
    expect(mapped.saturation, greaterThanOrEqualTo(0.35 - _eps));
  });

  test('a greyscale cover does not invent a tint', () {
    // Without the check on the original saturation, the clamp to 0.35
    // turned a neutral grey into a dusty pink. The result must
    // have no tint: saturation is checked, not a specific colour.
    for (final grey in [
      const Color(0xFF4A4A4A),
      const Color(0xFF000000),
      const Color(0xFFFFFFFF),
      const Color(0xFF808080),
    ]) {
      final out = HSLColor.fromColor(toneMapAccent(grey));
      expect(
        out.saturation,
        lessThan(0.15),
        reason: 'grey ${grey.toARGB32().toRadixString(16)} produced a tint',
      );
    }
  });

  test('a blue tint is lightened, not replaced with the purple', () {
    // A dark blue at the same lightness as a red has a much lower relative
    // luminance: it failed the contrast check and was discarded,
    // and the page went back to the brand purple.
    const darkBlue = Color(0xFF151928);
    final out = toneMapAccent(darkBlue);
    expect(out, isNot(AppColors.irisBright));
    expect(
      HSLColor.fromColor(out).hue,
      closeTo(HSLColor.fromColor(darkBlue).hue, 2.0),
    );
  });

  test("every accent reads on the app's canvas", () {
    // The rule that matters: whatever cover comes in, what comes out must
    // be at 4.5:1 on ink800. All tints are passed in steps of 15
    // degrees, at various saturations and lightness values.
    for (var h = 0.0; h < 360; h += 15) {
      for (final s in [0.2, 0.4, 0.7, 1.0]) {
        for (final l in [0.05, 0.15, 0.4, 0.75, 0.95]) {
          final raw = HSLColor.fromAHSL(1, h, s, l).toColor();
          final out = toneMapAccent(raw);
          expect(
            contrastOnCanvas(out),
            greaterThanOrEqualTo(4.5),
            reason: 'H=$h S=$s L=$l -> #${out.toARGB32().toRadixString(16)}',
          );
        }
      }
    }
  });
}
