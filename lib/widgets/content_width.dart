import 'package:flutter/material.dart';

/// Centers the content and limits its width.
///
/// The layout was born for the phone: on a 1600px window without a
/// constraint the buttons become half a screen wide and the rows leave a
/// huge gap on the right. Apple's music apps keep the content in
/// a centered column and let the margins breathe.
class ContentWidth extends StatelessWidget {
  final Widget child;

  /// Maximum width. The default suits lists and the player;
  /// grids may ask for more.
  final double maxWidth;

  const ContentWidth({super.key, required this.child, this.maxWidth = 620});

  /// More generous, for grids and carousels.
  static const double wide = 1100;

  /// The space between the column and the edge, per side, for an
  /// available width of [available].
  static double inset(double available, {double maxWidth = wide}) =>
      available > maxWidth ? (available - maxWidth) / 2 : 0;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}

/// How far a carousel can extend beyond the column, per side.
///
/// Apple Music starts carousels aligned with the text but lets them
/// run to the window edge: you can see they continue. Enclosed
/// in the 1100 px column, on a wide monitor they stopped with a sharp cut
/// in the middle of a cover and half a screen empty beside them.
///
/// It works only if the vertical list is as wide as the window and the
/// column is made by the individual blocks (see [ContentWidth.inset]): a
/// carousel that overflows a narrower parent would be visible, but could not
/// be tapped or scrolled outside the parent.
class RailBleed extends InheritedWidget {
  final double inset;

  const RailBleed({super.key, required this.inset, required super.child});

  /// Zero outside a page that supports it: the carousel stays as it was.
  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RailBleed>()?.inset ?? 0;

  @override
  bool updateShouldNotify(RailBleed old) => old.inset != inset;
}

/// A vertical list as wide as the window, with the blocks centered
/// in the column and the carousels free to reach the edges.
///
/// Full window width for another reason too: with the column
/// around the list, the mouse wheel over the side margins did not
/// scroll the page, because the list was not there.
///
/// [builder] receives a function that wraps a block in the column: carousels
/// don't go in it, the rest do.
class BleedListFrame extends StatelessWidget {
  final double maxWidth;
  final Widget Function(BuildContext context, Widget Function(Widget) column)
  builder;

  const BleedListFrame({
    super.key,
    required this.builder,
    this.maxWidth = ContentWidth.wide,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final inset = ContentWidth.inset(box.maxWidth, maxWidth: maxWidth);
        // Full column width, not just the block's: ContentWidth centers,
        // and a title left at its own size ended up in the middle of the
        // page instead of at the left edge of the text.
        Widget column(Widget child) => ContentWidth(
          maxWidth: maxWidth,
          child: SizedBox(width: double.infinity, child: child),
        );
        return RailBleed(
          inset: inset,
          child: Builder(builder: (context) => builder(context, column)),
        );
      },
    );
  }
}
