import 'dart:ui';

import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../design/chrome.dart';

/// The large title of a main page, which when scrolling shrinks into a
/// small title at the top — like in iOS 26.
///
/// In iOS 26 there is no longer a panel behind the small title: only a
/// gradient that makes it readable over what scrolls. So no glass here, and
/// no platform view in an area that is redrawn on every scroll frame.
///
/// The gradient also fixes a defect the main pages had: they have no bar at
/// the top, and when scrolling the content passed under the clock with
/// nothing in between.
///
/// Used together with [LargeTitle]: the frame wraps the page, the title
/// sits inside the list, where it should be at rest.
class CollapsingTitleFrame extends StatefulWidget {
  /// The text of the small title.
  final String title;

  final Widget child;

  /// How far down to push the small title row below the safe area.
  ///
  /// Detail pages have the glass back button on the left, which sits
  /// [AppSpacing.xs] lower: the title is centered on it, not a few pixels
  /// above.
  final double barOffset;

  const CollapsingTitleFrame({
    super.key,
    required this.title,
    required this.child,
    this.barOffset = 0,
  });

  @override
  State<CollapsingTitleFrame> createState() => _CollapsingTitleFrameState();
}

class _CollapsingTitleFrameState extends State<CollapsingTitleFrame> {
  final _titleKey = GlobalKey();

  /// From 0 (large title visible) to 1 (large title gone).
  double _progress = 0;

  /// Height of the small title row, below the status bar.
  static const _barHeight = 44.0;

  /// Over how many pixels of scrolling the small title appears.
  static const _fade = 18.0;

  @override
  void initState() {
    super.initState();
    // Even with the page at rest, not only on scroll: a list that returns
    // to a saved position starts already scrolled, and the small title must
    // be there right away rather than at the first movement.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measure();
    });
  }

  bool _scheduled = false;

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    // After the frame, not right away. The notification fires when the list
    // has changed position but before it has been laid out again, so
    // measuring here makes the title appear where it was in the previous
    // frame: during a drag it stayed still, and after the last movement no
    // further measurement arrived to correct it — the small title got stuck
    // halfway. One measurement per frame, even if there are more
    // notifications.
    if (!_scheduled) {
      _scheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scheduled = false;
        if (mounted) _measure();
      });
    }
    return false;
  }

  /// The large title is measured instead of deduced from the position of
  /// the list: each page has its own top margin, and a hand count for each
  /// would go wrong at the first change.
  void _measure() {
    final frame = context.findRenderObject() as RenderBox?;
    final title = _titleKey.currentContext?.findRenderObject() as RenderBox?;
    if (frame == null || title == null || !title.attached) {
      // The title left the list (rebuilt elsewhere): it is well beyond.
      if (_progress != 1 && title == null && mounted) {
        setState(() => _progress = 1);
      }
      return;
    }
    final titleBottom = title
        .localToGlobal(Offset(0, title.size.height), ancestor: frame)
        .dy;
    final barBottom = topContentInset(context) + widget.barOffset + _barHeight;
    // Zero while the bottom of the large title is below the small one's row;
    // full once it has passed under by [_fade] pixels. Counting from
    // earlier — as in the first draft — the small one was already visible
    // with the page at rest, because at rest the large one sits just below
    // the row.
    final p = ((barBottom - titleBottom) / _fade).clamp(0.0, 1.0);
    if (p != _progress) setState(() => _progress = p);
  }

  @override
  Widget build(BuildContext context) {
    final top = topContentInset(context) + widget.barOffset;
    return _LargeTitleScope(
      titleKey: _titleKey,
      child: Stack(
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: widget.child,
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: top + _barHeight + AppSpacing.lg,
            child: IgnorePointer(
              child: Opacity(
                opacity: _progress,
                child: _ScrollEdge(
                  // Solid black down to the bottom of the title row, and only
                  // under the gradient: before, the solid part ended at two
                  // thirds, and the list rows could be read behind the letters.
                  solid:
                      (top + _barHeight) / (top + _barHeight + AppSpacing.lg),
                  child: Padding(
                    padding: EdgeInsets.only(top: top),
                    child: SizedBox(
                      height: _barHeight,
                      // Side margin as wide as the back button and its
                      // border, on both sides to stay centered: a long
                      // title is truncated instead of passing under it.
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 72),
                        child: Center(
                          child: Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.texts.headlineSmall?.copyWith(
                              fontSize: 22,
                            ),
                          ),
                        ),
                      ),
                    ),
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

class _LargeTitleScope extends InheritedWidget {
  final GlobalKey titleKey;

  const _LargeTitleScope({required this.titleKey, required super.child});

  @override
  bool updateShouldNotify(_LargeTitleScope old) => false;
}

/// The large title, to put at the top of the page's list.
class LargeTitle extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;

  const LargeTitle(
    this.text, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
  });

  @override
  Widget build(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<_LargeTitleScope>();
    return Text(
      text,
      key: scope?.titleKey,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      // Blob: the page title is the largest thing on the screen after the
      // covers, tight and heavy. On the phone a little less, so that
      // "Library" fits on one line next to the controls.
      style:
          style ??
          context.texts.displayLarge?.copyWith(
            fontSize: MediaQuery.sizeOf(context).width >= 700 ? 64 : 46,
            height: 1.0,
          ),
    );
  }
}

/// The iOS 26 scroll edge behind the small title.
///
/// It used to be a black curtain from 90% to zero: the title was readable,
/// but the top of the page became a dark band that cut away the album's
/// color. iOS 26 blurs there, and blurs less and less going down.
///
/// A fading blur doesn't exist ready-made: it is obtained by stacking
/// ever shorter layers, each with a light blur. At the top they all add up,
/// at the bottom one remains, and the sharp edge of such a faint layer
/// isn't visible. On top, a barely-there dark veil, so that the title stays
/// readable even over a light cover.
class _ScrollEdge extends StatelessWidget {
  final Widget child;

  /// How far, as a fraction of the height, the black is solid.
  final double solid;

  const _ScrollEdge({required this.child, this.solid = 0.66});

  @override
  Widget build(BuildContext context) {
    // Blob: no blur, just the page's black rising. On the black base a
    // blurred band looked like a milky stripe; the solid black that fades
    // is the same treatment as the bottom bar.
    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: const [
                AppColors.ink900,
                AppColors.ink900,
                Color(0x00000000),
              ],
              stops: [0, solid.clamp(0.0, 1.0), 1],
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// The largest size, between [largest] and [smallest], at which [text] fits
/// in [lines] lines of width [maxWidth]. If it doesn't fit even at the
/// smallest, that one: the caller decides whether to cut it or let it
/// wrap.
double fitTitleSize(
  String text,
  TextStyle style, {
  required double maxWidth,
  required double largest,
  required double smallest,
  int lines = 2,
  TextDirection direction = TextDirection.ltr,
  TextScaler scaler = TextScaler.noScaling,
}) {
  if (!maxWidth.isFinite || maxWidth <= 0) return largest;
  for (var size = largest; size > smallest; size -= 1) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: style.copyWith(fontSize: size),
      ),
      maxLines: lines,
      textDirection: direction,
      textScaler: scaler,
    )..layout(maxWidth: maxWidth);
    final fits = !tp.didExceedMaxLines;
    tp.dispose();
    if (fits) return size;
  }
  return smallest;
}
