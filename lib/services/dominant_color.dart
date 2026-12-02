import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

/// The two colors derived from a cover.
///
/// They serve two opposite jobs, and using only one for both was why some
/// covers ended up on the brand purple.
class ArtworkPalette {
  /// Dark and saturated: it sits behind the content, blurred, and must stay
  /// in the background.
  final Color? backdrop;

  /// The most vivid color of the cover, ignoring near-black and
  /// near-white. On a dark cover the dominant mass is the background,
  /// so [backdrop] came out black and the accent had no hue to start
  /// from.
  final Color? vivid;

  /// The lightest horizontal band of the cover, as an sRGB average.
  ///
  /// It serves to predict how light the blurred background under the text
  /// will be. Not the average of the whole image: the blur spreads the
  /// cover over the whole screen, and at the top of the page is the upper
  /// part of the artwork. On "early life crisis" the average mixed the blue
  /// wall at the top with the dark sweatshirt at the bottom, and estimated a
  /// background six times darker than the one measured under the title. The
  /// worst case instead holds wherever the text sits.
  ///
  /// In sRGB because that's where Flutter blurs and blends. [backdrop] isn't
  /// needed, it's deliberately chosen dark.
  final Color? lightest;

  /// Up to four different hues of the cover, from the most present.
  ///
  /// They're the "satellite" blotches around the cover in the player: they
  /// must look like they fell from the cover itself, so colors of its own
  /// and different from each other, not four shades of the same pink.
  final List<Color> swatches;

  const ArtworkPalette({
    this.backdrop,
    this.vivid,
    this.lightest,
    this.swatches = const [],
  });

  static const empty = ArtworkPalette();
}

/// The dominant color of a cover, tuned for the blurred background.
Future<Color?> dominantColorOf(String url) async =>
    (await paletteOf(url)).backdrop;

/// Extracts both colors in a single pass.
///
/// A single download: the cover changes with every song and this sits on
/// the hot path, so two separate extractions would mean two HTTP requests
/// for every track.
Future<ArtworkPalette> paletteOf(String url) async {
  try {
    final resp = await http
        .get(Uri.parse(url))
        .timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) return ArtworkPalette.empty;

    final codec = await ui.instantiateImageCodec(
      resp.bodyBytes,
      targetWidth: 48,
      targetHeight: 48,
    );
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    frame.image.dispose();
    if (data == null) return ArtworkPalette.empty;

    // Bucket histogram: 4 bits per channel → 4096 buckets.
    const shift = 4;
    final weights = <int, double>{};
    final vividWeights = <int, double>{};
    final counts = <int, int>{};
    final sums = <int, List<double>>{};

    final bytes = data.buffer.asUint8List();
    // Six horizontal bands of eight rows: the image comes in at 48x48.
    const bands = 6, side = 48;
    final br = List.filled(bands, 0), bg = List.filled(bands, 0);
    final bb = List.filled(bands, 0), bn = List.filled(bands, 0);
    for (var i = 0; i + 3 < bytes.length; i += 4) {
      final r = bytes[i].toDouble();
      final g = bytes[i + 1].toDouble();
      final b = bytes[i + 2].toDouble();
      final band = ((i ~/ 4) ~/ side * bands ~/ side).clamp(0, bands - 1);
      br[band] += bytes[i];
      bg[band] += bytes[i + 1];
      bb[band] += bytes[i + 2];
      bn[band]++;
      final key =
          ((r.toInt() >> (8 - shift)) << (shift * 2)) |
          ((g.toInt() >> (8 - shift)) << shift) |
          (b.toInt() >> (8 - shift));

      final lightness = (0.299 * r + 0.587 * g + 0.114 * b) / 255;
      final maxC = [r, g, b].reduce((a, b) => a > b ? a : b) / 255;
      final minC = [r, g, b].reduce((a, b) => a < b ? a : b) / 255;
      final saturation = maxC == 0 ? 0.0 : (maxC - minC) / maxC;
      // Prefer darker, saturated buckets so the backdrop looks rich.
      final w = (1 - lightness) * (0.35 + saturation);

      // For the accent the color counts, not the mass: near-black and
      // near-white aren't hues, and must be excluded instead of winning
      // because they fill half the image.
      if (lightness > 0.15 && lightness < 0.95 && saturation > 0.25) {
        vividWeights[key] = (vividWeights[key] ?? 0) + saturation * saturation;
      }

      weights[key] = (weights[key] ?? 0) + w;
      counts[key] = (counts[key] ?? 0) + 1;
      final s = sums.putIfAbsent(key, () => [0, 0, 0]);
      s[0] += r;
      s[1] += g;
      s[2] += b;
    }

    Color? pick(Map<int, double> scores) {
      int? bestKey;
      var bestW = -1.0;
      scores.forEach((k, v) {
        if (v > bestW) {
          bestW = v;
          bestKey = k;
        }
      });
      if (bestKey == null) return null;
      final sum = sums[bestKey]!;
      final n = counts[bestKey]!;
      return Color.fromARGB(
        255,
        (sum[0] / n).round().clamp(0, 255),
        (sum[1] / n).round().clamp(0, 255),
        (sum[2] / n).round().clamp(0, 255),
      );
    }

    Color average(int key) {
      final sum = sums[key]!;
      final n = counts[key]!;
      return Color.fromARGB(
        255,
        (sum[0] / n).round().clamp(0, 255),
        (sum[1] / n).round().clamp(0, 255),
        (sum[2] / n).round().clamp(0, 255),
      );
    }

    // The hues: the heaviest buckets among the colored ones, discarding any
    // too close (in hue and lightness) to one already taken.
    final swatches = <Color>[];
    final ranked =
        (vividWeights.entries.toList()
              ..sort((a, b) => b.value.compareTo(a.value)))
            .map((e) => average(e.key));
    for (final c in ranked) {
      final h = HSLColor.fromColor(c);
      final close = swatches.any((o) {
        final ho = HSLColor.fromColor(o);
        final dh = (h.hue - ho.hue).abs();
        final hue = dh > 180 ? 360 - dh : dh;
        return hue < 28 && (h.lightness - ho.lightness).abs() < 0.22;
      });
      if (!close) swatches.add(c);
      if (swatches.length == 4) break;
    }

    return ArtworkPalette(
      swatches: swatches,
      backdrop: pick(weights),
      vivid: pick(vividWeights),
      lightest: () {
        Color? best;
        var bestLum = -1.0;
        for (var k = 0; k < bands; k++) {
          if (bn[k] == 0) continue;
          final c = Color.fromARGB(
            255,
            br[k] ~/ bn[k],
            bg[k] ~/ bn[k],
            bb[k] ~/ bn[k],
          );
          final l = c.computeLuminance();
          if (l > bestLum) {
            bestLum = l;
            best = c;
          }
        }
        return best;
      }(),
    );
  } catch (_) {
    return ArtworkPalette.empty;
  }
}
