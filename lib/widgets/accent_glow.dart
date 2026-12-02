import 'package:flutter/material.dart';

import '../design/app_theme.dart';

/// The track's light on the black background: Macchia does not spread the
/// blurred cover behind the pages, the base stays black and the colour
/// rises from a corner like a light. The player, the album and playlist
/// pages, the lyrics and the equalizer all use it, so "a page with a
/// colour of its own" has a single look.
class AccentGlow extends StatelessWidget {
  /// The main colour, at the top left.
  final Color color;

  /// A second colour from the cover, at the bottom right.
  final Color? second;

  const AccentGlow({super.key, required this.color, this.second});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: second ?? color),
      duration: AppMotion.backdrop,
      builder: (context, other, _) => DecoratedBox(
        decoration: const BoxDecoration(color: AppColors.ink900),
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-0.25, -0.55),
                  radius: 1.05,
                  colors: [
                    color.withValues(alpha: 0.30),
                    color.withValues(alpha: 0.08),
                    Colors.transparent,
                  ],
                  stops: const [0, 0.45, 1],
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0.9, 1.0),
                  radius: 0.9,
                  colors: [
                    (other ?? color).withValues(alpha: 0.16),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
