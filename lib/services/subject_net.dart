import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// The subject of a cover with a cut-out network, where the system does
/// not do it by itself (Windows): the twin of SubjectLifter.swift, which on
/// Mac and iPhone uses Vision.
///
/// The network is IS-Net (DIS, "general use", Apache 2.0 license): a square
/// image with [subjectNetSize] sides, and for each pixel how much it is
/// subject. Here only what surrounds it, without ONNX Runtime: preparing
/// the image, deciding whether the crop is worth it, and composing the PNG.
/// The real network is in onnx_net.dart.
const subjectNetSize = 1024;

/// The longest side to work with, as on Mac and iPhone.
const subjectMaxSide = 1024;

/// The image for the network: [subjectNetSize] squared, the channels in a
/// row (RGB), from -0.5 to 0.5.
Float32List subjectNetInput(img.Image image) {
  const n = subjectNetSize;
  final square = img.copyResize(
    image,
    width: n,
    height: n,
    interpolation: img.Interpolation.linear,
  );
  final out = Float32List(3 * n * n);
  for (final p in square) {
    final i = p.y * n + p.x;
    out[i] = p.rNormalized - 0.5;
    out[n * n + i] = p.gNormalized - 0.5;
    out[2 * n * n + i] = p.bNormalized - 0.5;
  }
  return out;
}

/// What the network says about an image, brought to 0-1 (the network does
/// not already come out that way).
Float32List normalizeMask(Float32List raw) {
  var lo = double.infinity, hi = -double.infinity;
  for (final v in raw) {
    if (v < lo) lo = v;
    if (v > hi) hi = v;
  }
  final span = math.max(hi - lo, 1e-6);
  return Float32List.fromList([for (final v in raw) (v - lo) / span]);
}

/// Whether a crop deserves the emboss.
///
/// Vision either finds a subject or it does not; a cut-out network
/// always answers, even on a cover made only of lettering. Besides
/// the same size check as on the Mac (neither too small nor almost the
/// whole image), two signs of a wrong crop, measured on the covers of a
/// real library against Vision's crop:
/// - many uncertain pixels: the network does not know where the subject
///   ends, and lifted it would show a halo of the background;
/// - a very long outline for its area: letters, lettering, scattered
///   fragments, not a person.
bool maskWorthLifting(Float32List mask, int width, int height) =>
    maskRejection(mask, width, height) == null;

/// Why a crop does not deserve the emboss, with the numbers, or null if it
/// does: for the log, where you can tell which threshold kept a cover
/// flat.
String? maskRejection(Float32List mask, int width, int height) {
  // On a small grid: the proportions are enough.
  const g = 256;
  final cells = Uint8List(g * g);
  var sum = 0.0, area = 0, unsure = 0, seen = 0;
  for (var y = 0; y < g; y++) {
    final sy = (y * height / g).floor();
    for (var x = 0; x < g; x++) {
      final v = mask[sy * width + (x * width / g).floor()];
      sum += v;
      if (v > 0.5) {
        cells[y * g + x] = 1;
        area++;
      }
      if (v > 0.1) {
        seen++;
        if (v < 0.9) unsure++;
      }
    }
  }
  final coverage = sum / (g * g);
  final cov = 'coverage ${coverage.toStringAsFixed(2)}';
  if (coverage <= 0.05) return '$cov: subject too small';
  if (coverage >= 0.8) return "$cov: almost the whole image";
  final unsureShare = seen == 0 ? 1.0 : unsure / seen;
  if (unsureShare > 0.5) {
    return '$cov, unsure ${unsureShare.toStringAsFixed(2)}: uncertain edge';
  }
  var edges = 0;
  for (var y = 0; y < g; y++) {
    for (var x = 0; x < g; x++) {
      final c = cells[y * g + x];
      if (x + 1 < g && cells[y * g + x + 1] != c) edges++;
      if (y + 1 < g && cells[(y + 1) * g + x] != c) edges++;
    }
  }
  final ragged = edges / math.sqrt(area);
  if (ragged > 30) {
    return '$cov, outline ${ragged.toStringAsFixed(1)}: fragments or lettering';
  }
  return null;
}

/// The image to start from: decoded, rotated as it should be, and no larger
/// than [subjectMaxSide].
img.Image? subjectSource(Uint8List bytes) {
  final img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } catch (_) {
    return null; // it is not an image
  }
  if (decoded == null) return null;
  var image = img.bakeOrientation(decoded);
  final side = math.max(image.width, image.height);
  if (side > subjectMaxSide) {
    final k = subjectMaxSide / side;
    image = img.copyResize(
      image,
      width: (image.width * k).round(),
      height: (image.height * k).round(),
      interpolation: img.Interpolation.average,
    );
  }
  return image.convert(format: img.Format.uint8, numChannels: 3);
}

/// The subject of [bytes] as a PNG as large as the image, transparent
/// outside the subject, or null if there is none or it is not worth it. [net]
/// is the network: from [subjectNetInput] to its output, [subjectNetSize]
/// squared.
Uint8List? liftSubject(
  Uint8List bytes,
  Float32List Function(Float32List input) net, {
  void Function(String reason)? onReject,
}) {
  final image = subjectSource(bytes);
  if (image == null) {
    onReject?.call("not an image");
    return null;
  }
  final raw = net(subjectNetInput(image));
  final square = normalizeMask(raw);
  final w = image.width, h = image.height;
  final mask = _resize(square, subjectNetSize, w, h);
  final rejection = maskRejection(mask, w, h);
  if (rejection != null) {
    onReject?.call(rejection);
    return null;
  }
  final out = img.Image(width: w, height: h, numChannels: 4);
  for (final p in image) {
    // The edge a bit sharper than it comes out of the network: wide
    // half-tones, lifted, are a halo of the background.
    final a = _smoothstep(0.2, 0.8, mask[p.y * w + p.x]);
    out.setPixelRgba(p.x, p.y, p.r, p.g, p.b, (a * 255).round());
  }
  return img.encodePng(out, level: 4);
}

double _smoothstep(double a, double b, double v) {
  final t = ((v - a) / (b - a)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

/// The network's square mask brought back to the image's size,
/// interpolating.
Float32List _resize(Float32List src, int n, int w, int h) {
  final out = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    final fy = ((y + 0.5) * n / h - 0.5).clamp(0.0, n - 1.0);
    final y0 = fy.floor(), y1 = math.min(y0 + 1, n - 1);
    final ty = fy - y0;
    for (var x = 0; x < w; x++) {
      final fx = ((x + 0.5) * n / w - 0.5).clamp(0.0, n - 1.0);
      final x0 = fx.floor(), x1 = math.min(x0 + 1, n - 1);
      final tx = fx - x0;
      final top = src[y0 * n + x0] * (1 - tx) + src[y0 * n + x1] * tx;
      final bottom = src[y1 * n + x0] * (1 - tx) + src[y1 * n + x1] * tx;
      out[y * w + x] = top * (1 - ty) + bottom * ty;
    }
  }
  return out;
}
