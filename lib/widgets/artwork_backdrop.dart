import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import '../design/accent.dart';
import '../design/tokens.dart';
import '../services/dominant_color.dart';
import 'accent_glow.dart';

/// The background of a page that takes its color from a cover.
///
/// It used to be the full-screen blurred cover, Apple Music style; in Blob it is
/// black with the cover's light ([AccentGlow]). The name and the
/// parameters stay because several pages use it.
///
/// [baseColor] is the cover's dominant color and fills the areas the
/// image doesn't cover; the dark gradient below is for text
/// legibility, and the whole thing fades when the track changes (the key is [trackId]).
///
/// It lives in its own file because two screens use it: the player and the lyrics.
/// They were two pages of the same track and only one had the background.
class ArtworkBackdrop extends StatelessWidget {
  final String artUrl;
  final Color baseColor;
  final String trackId;

  /// The cover analysis: average brightness and average color. Null
  /// until it is ready, and then no extra scrim.
  final ArtworkPalette? palette;

  /// The live version, for the player only: the cover colors
  /// saturated and slowly moving, instead of the nearly black blurred
  /// cover. The other pages (album, equalizer, Connect, lyrics) stay
  /// on the quiet background: there the content is a list to read, and a
  /// moving background would disturb it.
  final bool vivid;

  /// Only for [vivid]: whether the background moves. When paused it stops where it is,
  /// like the cover that shrinks: the background also says the music
  /// is stopped, and no frame is spent for nothing.
  final bool animate;

  const ArtworkBackdrop({
    super.key,
    required this.artUrl,
    required this.baseColor,
    required this.trackId,
    this.palette,
    this.vivid = false,
    this.animate = true,
  });

  /// The minimum contrast of the metadata gray (`AppColors.text2`) against the
  /// background. A touch above the 4.5:1 of small text: the blur is not
  /// uniform, and where it is lighter than average the margin keeps it above.
  static const double targetContrast = 4.8;

  /// How much black is already there, at the height of the metadata, from the gradient
  /// below (0 at the top, 22% at the middle).
  static const double _gradientAtText = 0.18;

  /// The background color where the text sits, estimated.
  ///
  /// The lightest band of the cover, darkened by the gradient, which at
  /// that height is worth about 18%. The dominant color's scrim (55%) is left out
  /// here, on purpose: measured on a screenshot of the real page,
  /// the background under the title had luminance 0.14-0.21, and an estimate
  /// that includes the dark dominant gave 0.044 — three to five times less. Without it,
  /// the estimate gives 0.16, within that range. It is also the cautious estimate:
  /// if it is wrong, it is wrong toward a slightly stronger scrim, never toward
  /// unreadable text.
  ///
  /// The calculations are in sRGB, and it is verified: in the real app, on the Mac, a
  /// white with 50% black over it comes out #7f7f7f. In linear light
  /// it would have been #bcbcbc.
  static Color predictedBackground(Color lightest) =>
      Color.lerp(lightest, Colors.black, _gradientAtText)!;

  static double _contrast(Color a, Color b) {
    final la = a.computeLuminance(), lb = b.computeLuminance();
    final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }

  /// The minimum black scrim for the metadata to stay legible.
  ///
  /// Black and not another tint: computed correctly, a 45-55% black scrim
  /// leaves the page its color, just deeper — lavender stays
  /// lavender. It was the wrong calculation, not the black, that dulled it. And an
  /// already dark cover gives zero: the page stays as it was.
  static double scrimFor(Color lightest) {
    final bg = predictedBackground(lightest);
    if (_contrast(AppColors.text2, bg) >= targetContrast) return 0;
    var lo = 0.0, hi = 1.0;
    for (var i = 0; i < 24; i++) {
      final mid = (lo + hi) / 2;
      final veiled = Color.lerp(bg, Colors.black, mid)!;
      if (_contrast(AppColors.text2, veiled) >= targetContrast) {
        hi = mid;
      } else {
        lo = mid;
      }
    }
    return hi;
  }

  /// How much black the live version's gradient adds, at the height of the
  /// metadata. Never less than [_gradientAtText]: [scrimFor] does its
  /// calculations on that value, and if there were less here the calculated
  /// scrim would no longer be enough.
  static const double vividGradientAtText = 0.26;

  /// The maximum luminance of a mesh color.
  static const double _meshMaxLuminance = 0.07;

  /// The uniform scrim of the live version: what the metadata need,
  /// with a minimum. Without a minimum a dark, saturated cover (an electric
  /// blue) left the grays at the limit; a 12% doesn't read as
  /// "dark", but keeps the white crisp.
  static double vividScrimFor(Color? lightest) =>
      math.max(0.12, lightest == null ? 0 : scrimFor(lightest));

  /// The live mesh colors, from the dominant color and the analysis.
  ///
  /// Hue and saturation come from the cover, lightness doesn't: it is
  /// what decides whether the text is readable. Each color has an
  /// indicative HSL lightness, but the real ceiling is luminance
  /// ([_meshMaxLuminance]): at equal HSL lightness a saturated green or cyan
  /// is twice as light as a blue, and an HSL-only ceiling
  /// left the metadata grays under 4.5:1 (verified by
  /// backdrop_scrim_test). A gray cover stays gray: forcing
  /// saturation on it tinted it with the red of hue zero.
  static List<Color> vividColors(Color base, ArtworkPalette? palette) {
    final vivid = palette?.vivid ?? base;
    final light = palette?.lightest ?? vivid;
    Color tone(Color c, double lightness, [double shift = 0]) {
      final h = HSLColor.fromColor(c);
      final sat = h.saturation < 0.08
          ? h.saturation
          : (h.saturation * 1.4).clamp(0.5, 0.9);
      final hue = h.withHue((h.hue + shift) % 360).withSaturation(sat);
      var l = lightness;
      // Darken until the luminance is back in range: the hue stays.
      while (l > 0.05 &&
          hue.withLightness(l).toColor().computeLuminance() >
              _meshMaxLuminance) {
        l -= 0.01;
      }
      return hue.withLightness(l).toColor();
    }

    return [
      tone(base, 0.16),
      tone(vivid, 0.30),
      tone(base, 0.26, -25),
      tone(vivid, 0.24, 30),
      tone(light, 0.28, 12),
    ];
  }

  @override
  Widget build(BuildContext context) {
    // In Blob the background of a page with its own color is black with
    // the cover's light: the same as the player. The helpers above
    // (scrim, expected background) stay for those who use them from outside.
    return AccentGlow(
      color: toneMapAccent(palette?.vivid ?? baseColor),
      second: palette?.swatches.skip(1).firstOrNull,
    );
  }
}
