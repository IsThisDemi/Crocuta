import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../design/app_theme.dart';
import '../design/chrome.dart';
import 'liquid.dart';

/// The frame of the pages of an album or a playlist.
///
/// No bar at the top, as on the artist page and as in Apple Music: a bar,
/// even a glass one, is a row laid over the cover that repeated "Album"
/// above an album. Only the back button remains, and the title appears in
/// the top row when the cover has scrolled away; that is drawn by
/// [MediaDetailPage], which knows where the big title is.
class DetailScaffold extends StatelessWidget {
  final Widget body;

  /// Glass buttons at the top right, opposite the back button.
  final List<Widget> actions;

  const DetailScaffold({
    super.key,
    required this.body,
    this.actions = const [],
  });

  /// How far the back button sits below the safe area.
  static const double backButtonOffset = AppSpacing.xs;

  @override
  Widget build(BuildContext context) {
    return GlassScaffold(
      background: const Wallpaper(),
      statusBarStyle: GlassStatusBarStyle.light,
      topEdgeFade: false,
      bodyOverlays: [
        Positioned(
          left: AppSpacing.gutter,
          top:
              MediaQuery.paddingOf(context).top +
              backButtonOffset +
              topWindowInset(context),
          child: GlassCircleIconButton(
            icon: Icons.arrow_back_ios_new_rounded,
            tooltip: 'Back',
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ),
        if (actions.isNotEmpty)
          Positioned(
            right: AppSpacing.gutter,
            top:
                MediaQuery.paddingOf(context).top +
                backButtonOffset +
                topWindowInset(context),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: AppSpacing.xs,
              children: actions,
            ),
          ),
      ],
      body: Material(
        type: MaterialType.transparency,
        child: StatusBarScrim(child: body),
      ),
    );
  }
}

/// The black under the clock, which appears when the page scrolls.
///
/// With the page still it is not there: the headers (the artist's photo,
/// the cover) must reach the edge of the screen. As soon as it scrolls, the
/// page's black rises under the status bar, as under small titles, and the
/// rows no longer pass under the time. Only where there is a status bar
/// ([hasStatusBarFade]).
class StatusBarScrim extends StatefulWidget {
  final Widget child;

  const StatusBarScrim({super.key, required this.child});

  @override
  State<StatusBarScrim> createState() => _StatusBarScrimState();
}

class _StatusBarScrimState extends State<StatusBarScrim> {
  final _shown = ValueNotifier(0.0);

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification n) {
    if (n.metrics.axis == Axis.vertical && n.depth == 0) {
      _shown.value = (n.metrics.pixels / 40).clamp(0.0, 1.0);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (!hasStatusBarFade) return widget.child;
    return Stack(
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: widget.child,
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: MediaQuery.paddingOf(context).top + AppSpacing.lg,
          child: IgnorePointer(
            child: ValueListenableBuilder<double>(
              valueListenable: _shown,
              builder: (context, v, child) => Opacity(opacity: v, child: child),
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      AppColors.ink900,
                      Color(0xE6000000),
                      Color(0x00000000),
                    ],
                    stops: [0, 0.6, 1],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
