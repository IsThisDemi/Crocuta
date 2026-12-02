import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../design/spot.dart';
import 'airplay_button.dart';

// The player's controls, shared with the music video
// (screens/video_screen.dart): the little blobs of the bottom row and the
// big glyphs next to play.

/// A control of the bottom row of the player: a little living blob.
class PlayerKey extends StatefulWidget {
  final IconData? icon;
  final String label;
  final String? tooltip;
  final bool active;
  final VoidCallback? onTap;
  final bool airplay;

  const PlayerKey({
    super.key,
    required IconData this.icon,
    required this.label,
    required VoidCallback this.onTap,
    this.active = false,
    this.tooltip,
  }) : airplay = false;

  /// The audio output: the button is the system one, which opens its
  /// own picker; here it is given the same blob and the same name.
  const PlayerKey.airplay({super.key})
    : icon = null,
      label = 'AirPlay',
      tooltip = null,
      active = false,
      onTap = null,
      airplay = true;

  @override
  State<PlayerKey> createState() => _PlayerKeyState();
}

class _PlayerKeyState extends State<PlayerKey> {
  bool _hover = false;
  bool _down = false;

  static const double _size = 42;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final w = widget;
    final lit = w.active;
    final iconColor = lit ? AppColors.ink900 : colors.accent;
    final fill = lit
        ? colors.accent
        : Colors.white.withValues(alpha: _hover ? 0.12 : 0.07);

    final spot = SpotMotionBuilder(
      builder: (context, t) => AnimatedContainer(
        duration: AppMotion.fast,
        width: _size,
        height: _size,
        decoration: ShapeDecoration(
          color: fill,
          shape: SpotBorder(
            seed: 'pane-${w.label}',
            wobble: 0.8,
            time: t,
            music: SpotMotion.musicOf(context),
          ),
        ),
        alignment: Alignment.center,
        child: w.airplay
            ? AirPlayButton(size: _size, bare: true, tint: colors.accent)
            : Icon(w.icon, size: 22, color: iconColor),
      ),
    );

    // Only the blob: the name is in the tooltip on mouse hover.
    final body = AnimatedScale(
      scale: _down ? 0.9 : (_hover ? 1.06 : 1),
      duration: AppMotion.fast,
      child: spot,
    );

    return Tooltip(
      message: w.tooltip ?? w.label,
      child: Semantics(
        button: true,
        selected: lit,
        label: w.label,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: SizedBox(
            width: 52,
            // AirPlay: the tap is taken by the system view inside the
            // blob, not a GestureDetector above it.
            child: w.airplay
                ? body
                : GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (_) => setState(() => _down = true),
                    onTapCancel: () => setState(() => _down = false),
                    onTapUp: (_) => setState(() => _down = false),
                    onTap: w.onTap,
                    child: body,
                  ),
          ),
        ),
      ),
    );
  }
}

/// Previous and next: a big, bare glyph, as in Apple Music.
/// When pressed it shrinks a little; with the mouse over it, the same
/// halo as the toggles appears behind it.
class PlayerGlyph extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const PlayerGlyph({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  State<PlayerGlyph> createState() => _PlayerGlyphState();
}

class _PlayerGlyphState extends State<PlayerGlyph> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        label: widget.tooltip,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _down = true),
            onTapCancel: () => setState(() => _down = false),
            onTapUp: (_) => setState(() => _down = false),
            onTap: widget.onTap,
            child: AnimatedScale(
              scale: _down ? 0.86 : 1,
              duration: AppMotion.fast,
              child: AnimatedContainer(
                duration: AppMotion.fast,
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: _hover ? 0.08 : 0),
                ),
                child: Icon(widget.icon, size: 44, color: Colors.white),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
