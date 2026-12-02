import 'package:flutter/material.dart';

import '../design/spot.dart';
import '../design/tokens.dart';

/// A card with a cover that reacts to the mouse and to touch on the cover
/// alone, not on a box around everything.
///
/// Before, cards used `InkWell`: on mouse hover a rounded rectangle lit up
/// as big as cover and title together. Under a round artist photo a gray
/// square showed that had nothing to do with the circle, and under a cover the box
/// spilled around the text. Apple Music on Mac makes only the cover react: a
/// touch bigger and brighter on hover, a touch smaller on
/// press.
///
/// [builder] receives the state and decides how to draw it, because only
/// whoever draws the cover knows its shape; the rest of the card stays
/// still.
class ArtworkPressable extends StatefulWidget {
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget Function(BuildContext context, ArtworkPressState state) builder;

  const ArtworkPressable({
    super.key,
    required this.builder,
    this.onTap,
    this.onLongPress,
  });

  @override
  State<ArtworkPressable> createState() => _ArtworkPressableState();
}

/// What is happening to the card.
@immutable
class ArtworkPressState {
  final bool hovered;
  final bool pressed;

  const ArtworkPressState({required this.hovered, required this.pressed});

  /// The scale to give the cover.
  double get scale => pressed ? 0.97 : (hovered ? 1.025 : 1.0);

  /// The light veil to lay over the cover, clipped to its
  /// shape.
  double get highlight => hovered && !pressed ? 0.08 : 0.0;
}

class _ArtworkPressableState extends State<ArtworkPressable> {
  bool _hovered = false;
  bool _pressed = false;

  void _setPressed(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => _setPressed(true) : null,
        onTapUp: enabled ? (_) => _setPressed(false) : null,
        onTapCancel: enabled ? () => _setPressed(false) : null,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: widget.builder(
          context,
          ArtworkPressState(hovered: _hovered, pressed: _pressed),
        ),
      ),
    );
  }
}

/// The cover inside an [ArtworkPressable]: scale and veil animated, on the
/// shape passed to it.
class PressableArtwork extends StatelessWidget {
  final ArtworkPressState state;

  /// The cover's shape, usually a [SpotBorder] with the same
  /// seed as the blob: the light hover veil must
  /// cover the blob and nothing else. With a corner radius, as before, a
  /// rounded square lit up around a shape that isn't
  /// square.
  final ShapeBorder shape;
  final Widget child;

  const PressableArtwork({
    super.key,
    required this.state,
    required this.shape,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: state.scale,
      duration: AppMotion.fast,
      curve: Curves.easeOutCubic,
      child: Stack(
        children: [
          child,
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: state.highlight == 0 ? 0 : 1,
                duration: AppMotion.fast,
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    shape: shape,
                    color: Colors.white.withValues(alpha: state.highlight),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
