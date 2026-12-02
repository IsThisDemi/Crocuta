import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fftea/fftea.dart';

/// The network that separates: it receives the spectrogram of a block of the
/// mix and returns the vocals-only one, same shape.
///
/// An interface rather than ONNX Runtime directly: the surrounding math (FFT,
/// blocks, reconstruction) is where it's easy to be off by one sample, so
/// this lets it be verified with a fake network, without the model.
abstract interface class SpectrogramNet {
  /// [spec] is `[4, dimF, dimT]` in C order: real and imaginary of the
  /// left channel, then of the right.
  Float32List run(Float32List spec);
}

/// The parameters of a UVR MDX-Net model. They must match the shape of the
/// .onnx file: get one wrong and the network rejects the input.
class MdxConfig {
  final int nFft;
  final int hop;
  final int dimF;
  final int dimT;

  /// How much to boost the estimated vocals: the model returns them slightly
  /// lower than the real ones, and without the boost it would keep an echo.
  final double compensate;

  const MdxConfig({
    required this.nFft,
    required this.hop,
    required this.dimF,
    required this.dimT,
    required this.compensate,
  });

  /// UVR-MDX-NET Voc_FT: vocals, 3072 bands over a window of 7680.
  static const vocFt = MdxConfig(
    nFft: 7680,
    hop: 1024,
    dimF: 3072,
    dimT: 256,
    compensate: 1.021,
  );

  /// The samples in a block: as many as [dimT] windows cover.
  int get chunk => hop * (dimT - 1);

  /// How much is discarded at both edges of each block, where the window
  /// doesn't have enough context and the estimate gets worse.
  int get trim => nFft ~/ 2;

  /// The good samples in each block: blocks overlap by [trim] on each side
  /// and only the center is kept.
  int get step => chunk - 2 * trim;
}

/// Vocals and instrumental of a stretch of song, stereo with separate channels.
typedef Stems = ({
  Float32List vocalsL,
  Float32List vocalsR,
  Float32List baseL,
  Float32List baseR,
});

/// Separates vocals and instrumental the way UVR does with MDX-Net models.
///
/// For each block: spectrogram (periodic Hann, reflection at the edges),
/// only the first [MdxConfig.dimF] bands go to the network, vocals rebuilt
/// with the overlap-add of the windows. The instrumental is the mix minus
/// the vocals: so vocals plus instrumental rebuild the exact song, and where
/// the network is wrong the error ends up in one of the two instead of
/// vanishing.
class StemSeparator {
  final SpectrogramNet net;
  final MdxConfig cfg;

  late final FFT _fft = FFT(cfg.nFft);
  late final Float64List _window = _hann(cfg.nFft);

  StemSeparator(this.net, [this.cfg = MdxConfig.vocFt]);

  static Float64List _hann(int n) => Float64List.fromList([
    for (var i = 0; i < n; i++) 0.5 - 0.5 * math.cos(2 * math.pi * i / n),
  ]);

  /// [onBlock], if given, receives progress from 0 to 1 after each block:
  /// on a whole song the separation takes tens of seconds.
  Stems separate(
    Float32List left,
    Float32List right, {
    void Function(double progress)? onBlock,
  }) {
    final n = left.length;
    final c = cfg;
    // [trim] of silence at the front and back, and at the end enough to
    // close the last block: every real sample falls in the good center of
    // some block.
    final pad = c.step - n % c.step;
    final total = c.trim + n + pad + c.trim;
    // Single precision like the input, which has no more: in double, a whole
    // song took hundreds of MB for nothing.
    final l = Float32List(total)..setRange(c.trim, c.trim + n, left);
    final r = Float32List(total)..setRange(c.trim, c.trim + n, right);

    final vl = Float32List(n);
    final vr = Float32List(n);
    for (var start = 0; start < n + pad; start += c.step) {
      final spec = Float32List(4 * c.dimF * c.dimT);
      _stft(l, start, spec, 0);
      _stft(r, start, spec, 2);
      final out = net.run(spec);
      final ol = _istft(out, 0);
      final or = _istft(out, 2);
      // The center of the block, [trim, chunk - trim), goes to [start, ...).
      for (var i = 0; i < c.step; i++) {
        final at = start + i;
        if (at >= n) break;
        vl[at] = ol[c.trim + i] * c.compensate;
        vr[at] = or[c.trim + i] * c.compensate;
      }
      onBlock?.call(math.min(1.0, (start + c.step) / (n + pad)));
    }
    // By hand and not with an intermediate list: that kept an object per
    // sample, and on a whole song that was millions.
    final bl = Float32List(n);
    final br = Float32List(n);
    for (var i = 0; i < n; i++) {
      bl[i] = left[i] - vl[i];
      br[i] = right[i] - vr[i];
    }
    return (vocalsL: vl, vocalsR: vr, baseL: bl, baseR: br);
  }

  /// The spectrogram of the block starting at [start], in the channels
  /// [channel] (real) and [channel] + 1 (imaginary) of [spec].
  void _stft(Float32List x, int start, Float32List spec, int channel) {
    final c = cfg;
    final half = c.nFft ~/ 2;
    final frame = Float64List(c.nFft);
    final plane = c.dimF * c.dimT;
    for (var t = 0; t < c.dimT; t++) {
      // Window centered on sample t*hop of the block, reflecting at the
      // block edges like torch.stft(center=True, pad_mode=reflect).
      for (var k = 0; k < c.nFft; k++) {
        final at = _reflect(t * c.hop + k - half, c.chunk);
        frame[k] = x[start + at] * _window[k];
      }
      final bins = _fft.realFft(frame);
      for (var f = 0; f < c.dimF; f++) {
        final z = bins[f];
        spec[channel * plane + f * c.dimT + t] = z.x;
        spec[(channel + 1) * plane + f * c.dimT + t] = z.y;
      }
    }
  }

  /// The index [i] reflected into [0, n), without repeating the edge.
  static int _reflect(int i, int n) {
    if (i < 0) return -i;
    if (i >= n) return 2 * (n - 1) - i;
    return i;
  }

  /// The block rebuilt from channels [channel]/[channel] + 1 of [spec].
  Float64List _istft(Float32List spec, int channel) {
    final c = cfg;
    final half = c.nFft ~/ 2;
    final bins = half + 1;
    final plane = c.dimF * c.dimT;
    final length = c.nFft + c.hop * (c.dimT - 1);
    final y = Float64List(length);
    final norm = Float64List(length);
    final halfSpec = Float64x2List(bins);
    for (var t = 0; t < c.dimT; t++) {
      // The bands beyond dimF the network doesn't see: they stay at zero, i.e.
      // the vocals have nothing above ~22 kHz.
      for (var f = 0; f < bins; f++) {
        halfSpec[f] = f < c.dimF
            ? Float64x2(
                spec[channel * plane + f * c.dimT + t],
                spec[(channel + 1) * plane + f * c.dimT + t],
              )
            : Float64x2.zero();
      }
      final frame = _fft.realInverseFft(halfSpec.createConjugates(c.nFft));
      final at = t * c.hop;
      for (var k = 0; k < c.nFft; k++) {
        final w = _window[k];
        y[at + k] += frame[k] * w;
        norm[at + k] += w * w;
      }
    }
    // Remove the half window added at the front by the centering, and divide
    // by the sum of the windows: without it, the volume would ripple at the hop rate.
    final out = Float64List(c.chunk);
    for (var i = 0; i < c.chunk; i++) {
      final w = norm[half + i];
      out[i] = w > 1e-8 ? y[half + i] / w : 0;
    }
    return out;
  }
}
