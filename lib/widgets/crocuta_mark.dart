import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../design/app_theme.dart';

/// The app icon, drawn here: the C made of spots.
///
/// It's the same drawing as tool/make_icons.py — three rings of spots on
/// the same thirteen rays, big on the back of the C and small at the tips,
/// with the same numbers — but without the icon's background, and with the
/// spots in the track's color. This way the mark too, next to the name in
/// the den, changes with the music like everything else.
class CrocutaMark extends StatelessWidget {
  final double size;

  const CrocutaMark({super.key, this.size = 34});

  @override
  Widget build(BuildContext context) {
    final accent = context.colors.accent;
    return Semantics(
      label: 'Crocuta',
      child: CustomPaint(
        size: Size.square(size),
        painter: _MarkPainter(accent),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  final Color accent;

  _MarkPainter(this.accent);

  // The same numbers as tool/make_icons.py.
  static const _rings = [0.335, 0.255, 0.175];
  static const _rays = 13;
  static const _gap = 58 * math.pi / 180;
  static const _shift = 0.055;
  static const _spotMax = 0.038;
  static const _spotMin = 0.013;

  @override
  void paint(Canvas canvas, Size size) {
    final n = size.width;

    // Only the spots, no background: they are what takes the track's
    // color, and next to the name they're enough to say it's Crocuta.
    final spot = Paint()..color = accent;
    final cx = n * (0.5 + _shift), cy = n * 0.5;
    for (var ring = 0; ring < _rings.length; ring++) {
      final radius = _rings[ring] * n;
      final weight = 1 - ring / _rings.length * 0.55;
      for (var k = 0; k < _rays; k++) {
        final a = _gap + (2 * math.pi - 2 * _gap) * k / (_rays - 1);
        final back = math.cos((a - math.pi) / (math.pi - _gap) * math.pi / 2);
        final s =
            (_spotMin +
                (_spotMax - _spotMin) *
                    math.pow(back.clamp(0.0, 1.0), 1.1) *
                    weight) *
            n;
        canvas.drawCircle(
          Offset(cx + radius * math.cos(a), cy - radius * math.sin(a)),
          s,
          spot,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.accent != accent;
}
