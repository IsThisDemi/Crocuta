import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Il soggetto di una copertina con una rete di scontorno, dove il sistema
/// non lo fa da se' (Windows): il gemello di SubjectLifter.swift, che su
/// Mac e iPhone usa Vision.
///
/// La rete e' IS-Net (DIS, "general use", licenza Apache 2.0): un'immagine
/// quadrata di [subjectNetSize] lati, e per ogni pixel quanto e' soggetto.
/// Qui solo quello che le sta intorno, senza ONNX Runtime: preparare
/// l'immagine, decidere se il ritaglio vale, e comporre il PNG. La rete
/// vera e' in onnx_net.dart.
const subjectNetSize = 1024;

/// Il lato piu' lungo con cui si lavora, come su Mac e iPhone.
const subjectMaxSide = 1024;

/// L'immagine per la rete: [subjectNetSize] al quadrato, i canali in fila
/// (RGB), da -0,5 a 0,5.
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

/// Quello che la rete dice di un'immagine, riportato da 0 a 1 (la rete non
/// esce gia' cosi').
Float32List normalizeMask(Float32List raw) {
  var lo = double.infinity, hi = -double.infinity;
  for (final v in raw) {
    if (v < lo) lo = v;
    if (v > hi) hi = v;
  }
  final span = math.max(hi - lo, 1e-6);
  return Float32List.fromList([for (final v in raw) (v - lo) / span]);
}

/// Se un ritaglio merita il rilievo.
///
/// Vision un soggetto lo trova o non lo trova; una rete di scontorno
/// risponde sempre, anche su una copertina fatta di sole scritte. Oltre
/// alla stessa misura del Mac (ne' troppo piccolo ne' quasi tutta
/// l'immagine), due segni di un ritaglio sbagliato, misurati sulle
/// copertine di una libreria vera contro il ritaglio di Vision:
/// - molti pixel incerti: la rete non sa dove finisce il soggetto, e
///   sollevato mostrerebbe un alone dello sfondo;
/// - un contorno lunghissimo per la sua area: lettere, scritte, frammenti
///   sparsi, non una persona.
bool maskWorthLifting(Float32List mask, int width, int height) =>
    maskRejection(mask, width, height) == null;

/// Perche' un ritaglio non merita il rilievo, con i numeri, o null se lo
/// merita: per il log, dove si capisce quale soglia ha tenuto piatta una
/// copertina.
String? maskRejection(Float32List mask, int width, int height) {
  // Su una griglia piccola: bastano le proporzioni.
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
  final cov = 'copertura ${coverage.toStringAsFixed(2)}';
  if (coverage <= 0.05) return '$cov: soggetto troppo piccolo';
  if (coverage >= 0.8) return "$cov: quasi tutta l'immagine";
  final unsureShare = seen == 0 ? 1.0 : unsure / seen;
  if (unsureShare > 0.5) {
    return '$cov, incerti ${unsureShare.toStringAsFixed(2)}: bordo incerto';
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
    return '$cov, contorno ${ragged.toStringAsFixed(1)}: frammenti o scritte';
  }
  return null;
}

/// L'immagine da cui si parte: decodificata, girata come va, e non piu'
/// grande di [subjectMaxSide].
img.Image? subjectSource(Uint8List bytes) {
  final img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } catch (_) {
    return null; // non e' un'immagine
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

/// Il soggetto di [bytes] come PNG grande quanto l'immagine, trasparente
/// fuori dal soggetto, o null se non c'e' o non vale. [net] e' la rete: da
/// [subjectNetInput] alla sua uscita, [subjectNetSize] al quadrato.
Uint8List? liftSubject(
  Uint8List bytes,
  Float32List Function(Float32List input) net, {
  void Function(String reason)? onReject,
}) {
  final image = subjectSource(bytes);
  if (image == null) {
    onReject?.call("non e' un'immagine");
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
    // Il bordo un po' piu' netto di come esce dalla rete: le mezze tinte
    // larghe, sollevate, sono un alone dello sfondo.
    final a = _smoothstep(0.2, 0.8, mask[p.y * w + p.x]);
    out.setPixelRgba(p.x, p.y, p.r, p.g, p.b, (a * 255).round());
  }
  return img.encodePng(out, level: 4);
}

double _smoothstep(double a, double b, double v) {
  final t = ((v - a) / (b - a)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

/// La maschera quadrata della rete riportata alle misure dell'immagine,
/// interpolando.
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
