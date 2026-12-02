import 'package:flutter/material.dart';

import 'spot.dart';

/// All the app's texts growing on the music's beats, like the
/// blobs: a just-for-fun option, off by default (Settings → Pulsing
/// Text).
///
/// It changes the text scale of the [MediaQuery] below it, so every
/// text is laid out again on every beat and the lines really widen: that's the
/// point. Only the widgets that read the text scale are rebuilt,
/// and only when it changes by at least half a percentage point.
class TextPulse extends StatelessWidget {
  final bool enabled;
  final Widget child;

  const TextPulse({super.key, required this.enabled, required this.child});

  /// How much the text grows at a full bass hit, and at a
  /// snare one.
  static const double bass = 0.14, snap = 0.04;

  static double factorFor(SpotMusic m) {
    final k =
        1 + bass * m.pulse.clamp(0.0, 2.0) + snap * m.snap.clamp(0.0, 2.0);
    return (k * 200).round() / 200;
  }

  @override
  Widget build(BuildContext context) {
    // Always the same widgets, on or off: one level more or
    // less would recreate everything below it, navigator included, and
    // turning it on in Settings would take you out of the page.
    final music = SpotMotion.musicListenableOf(context) ?? _silence;
    return ValueListenableBuilder<SpotMusic>(
      valueListenable: music,
      child: child,
      builder: (context, m, child) {
        final mq = MediaQuery.of(context);
        final k = enabled ? factorFor(m) : 1.0;
        return MediaQuery(
          data: k == 1
              ? mq
              : mq.copyWith(textScaler: _PulseScaler(mq.textScaler, k)),
          child: child!,
        );
      },
    );
  }

  static final _silence = ValueNotifier<SpotMusic>(silentMusic);
}

class _PulseScaler extends TextScaler {
  final TextScaler base;
  final double k;

  const _PulseScaler(this.base, this.k);

  @override
  double scale(double fontSize) => base.scale(fontSize) * k;

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => base.textScaleFactor * k;

  @override
  bool operator ==(Object other) =>
      other is _PulseScaler && other.base == base && other.k == k;

  @override
  int get hashCode => Object.hash(base, k);
}
