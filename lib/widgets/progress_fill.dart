import 'package:flutter/material.dart';

import '../design/app_theme.dart';

/// The button itself as a progress bar: its background fills
/// with the track's colour, from the left, as the work goes on.
///
/// In place of separate sheets and bars: you asked for the work by pressing
/// here, and here you see how far along it is. With a null [progress] it
/// draws nothing.
class ProgressFill extends StatelessWidget {
  final double? progress;
  final ShapeBorder shape;
  final Widget child;

  /// Over the child instead of under it: for glass buttons, which draw their
  /// own background themselves and would cover it.
  final bool over;

  const ProgressFill({
    super.key,
    required this.progress,
    required this.child,
    this.shape = const StadiumBorder(),
    this.over = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = progress;
    if (p == null) return child;
    final fill = Positioned.fill(
      child: IgnorePointer(
        child: ClipPath(
          clipper: ShapeBorderClipper(shape: shape),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: p.clamp(0.0, 1.0)),
              duration: AppMotion.base,
              curve: Curves.easeOutCubic,
              builder: (context, v, _) => FractionallySizedBox(
                widthFactor: v,
                heightFactor: 1,
                child: ColoredBox(
                  color: context.colors.accent.withValues(
                    alpha: over ? 0.35 : 0.28,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return Stack(
      alignment: Alignment.center,
      children: over ? [child, fill] : [fill, child],
    );
  }
}

/// The work of a button that fills up: it reports how many steps it has
/// done out of how many, and stops if [cancelled] becomes true.
typedef FillJob<T> =
    Future<T?> Function(
      void Function(int done, int total) onProgress,
      bool Function() cancelled,
    );

/// A button that starts a long job and fills up as it goes. Pressed
/// again, it cancels it.
class FillJobButton<T> extends StatefulWidget {
  final FillJob<T> job;
  final void Function(T result) onDone;

  /// The real button: it receives the progress (null at rest) and what to do
  /// on tap.
  final Widget Function(
    BuildContext context,
    double? progress,
    VoidCallback onTap,
  )
  builder;

  const FillJobButton({
    super.key,
    required this.job,
    required this.onDone,
    required this.builder,
  });

  @override
  State<FillJobButton<T>> createState() => _FillJobButtonState<T>();
}

class _FillJobButtonState<T> extends State<FillJobButton<T>> {
  double? _progress;
  bool _cancelled = false;

  @override
  void dispose() {
    _cancelled = true;
    super.dispose();
  }

  Future<void> _tap() async {
    if (_progress != null) {
      // Again during the work: cancel.
      _cancelled = true;
      setState(() => _progress = null);
      return;
    }
    _cancelled = false;
    setState(() => _progress = 0);
    final result = await widget.job((done, total) {
      if (mounted && !_cancelled && total > 0) {
        setState(() => _progress = done / total);
      }
    }, () => _cancelled);
    if (!mounted || _cancelled) return;
    setState(() => _progress = null);
    if (result != null) widget.onDone(result);
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _progress, _tap);
}
