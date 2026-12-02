import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import 'spot.dart';

/// The app's motion, modeled on Apple's.
///
/// Apple animates almost everything with springs, not with fixed-duration
/// curves: a spring starts with the gesture's velocity, slows like a real
/// object and settles. The earlier fixed curves — 400 ms to open the player,
/// 220 to close it, whatever the gesture — were the reason everything
/// felt wooden.

/// A spring like SwiftUI's `spring(duration:bounce:)`, used as a
/// curve: for route transitions, which want a curve and a
/// duration. [settle] is the time at which the spring really settles.
class SpringCurve extends Curve {
  final SpringSimulation _sim;
  final double _settle;

  // ignore: prefer_const_constructors_in_immutables
  SpringCurve._(this._sim, this._settle);

  factory SpringCurve({
    Duration duration = const Duration(milliseconds: 500),
    double bounce = 0,
  }) {
    final spring = SpringDescription.withDurationAndBounce(
      duration: duration,
      bounce: bounce,
    );
    final sim = SpringSimulation(
      spring,
      0,
      1,
      0,
      tolerance: const Tolerance(distance: 0.001, velocity: 0.01),
    );
    var t = 0.0;
    while (!sim.isDone(t) && t < 3) {
      t += 1 / 240;
    }
    return SpringCurve._(sim, t);
  }

  /// How long the transition using this curve lasts.
  Duration get settle => Duration(microseconds: (_settle * 1e6).round());

  @override
  double transformInternal(double t) => _sim.x(t * _settle);
}

/// The app's springs.
abstract final class AppSprings {
  /// The player rising, a sheet opening: fast, no bounce,
  /// like iOS modal sheets.
  static final present = SpringCurve(
    duration: const Duration(milliseconds: 460),
  );

  /// When closing: a touch faster, as in iOS.
  static final dismiss = SpringCurve(
    duration: const Duration(milliseconds: 380),
  );

  /// The spring of a panel released by the finger: starts from its velocity.
  static final drag = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 420),
  );
}

/// How open the player is (0-1), for the app underneath: on iPhone it
/// recedes as in Apple Music, shrunk and with rounded corners.
final sheetRouteProgress = ValueNotifier<double>(0);

/// How far the player has been pulled down by the finger (0-1).
final sheetDragFraction = ValueNotifier<double>(0);

bool get _isPhone => Platform.isIOS || Platform.isAndroid;

/// The opening of the full-screen player.
///
/// On iPhone it rises with a spring, as in Apple Music, and the app below
/// recedes. On Mac and Windows it appears with a fade and a slight
/// zoom: a screen sliding up from the bottom in a wide window
/// is a heavy movement, and Apple's Mac apps don't do it.
///
/// It is a full-screen dialog: the page below doesn't slide sideways
/// as for a following page, which it used to do.
class PlayerRoute<T> extends PageRoute<T> {
  final WidgetBuilder builder;

  PlayerRoute({required this.builder}) : super(fullscreenDialog: true);

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  bool get opaque => true;

  @override
  Duration get transitionDuration =>
      _isPhone ? AppSprings.present.settle : const Duration(milliseconds: 280);

  @override
  Duration get reverseTransitionDuration =>
      _isPhone ? AppSprings.dismiss.settle : const Duration(milliseconds: 200);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => builder(context);

  @override
  TickerFuture didPush() {
    animation?.addListener(_report);
    return super.didPush();
  }

  @override
  void dispose() {
    animation?.removeListener(_report);
    sheetRouteProgress.value = 0;
    super.dispose();
  }

  void _report() => sheetRouteProgress.value = animation?.value ?? 0;

  /// Where it opens from: the tapped point (usually the cover of the playing
  /// track), taken at opening and kept for closing.
  final Offset? _origin = lastTapPosition;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // Blob: the player opens inside a blob that starts from the
    // tapped cover and widens until it covers the screen; when closing,
    // or pulling it down on the phone, the blob shrinks back.
    return SpotReveal(
      animation: animation,
      origin: _origin,
      seed: 'player-reveal',
      child: child,
    );
  }
}

/// The app under the player, on iPhone: it recedes as the player rises, and
/// comes forward again as it is pulled down. Off the phone it does nothing.
class SheetUnderlay extends StatelessWidget {
  final Widget child;

  const SheetUnderlay({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    if (!_isPhone) return child;
    return ColoredBox(
      color: Colors.black,
      child: ListenableBuilder(
        listenable: Listenable.merge([sheetRouteProgress, sheetDragFraction]),
        builder: (context, child) {
          final p = (sheetRouteProgress.value * (1 - sheetDragFraction.value))
              .clamp(0.0, 1.0);
          if (p == 0) return child!;
          final top = MediaQuery.paddingOf(context).top;
          return Transform.scale(
            scale: 1 - 0.07 * p,
            alignment: Alignment.center,
            child: ClipRRect(
              borderRadius: BorderRadius.circular((top > 20 ? 38 : 12) * p),
              child: ColorFiltered(
                colorFilter: ColorFilter.mode(
                  Colors.black.withValues(alpha: 0.25 * p),
                  BlendMode.srcATop,
                ),
                child: child,
              ),
            ),
          );
        },
        child: child,
      ),
    );
  }
}

/// The page change in Blob, on all platforms: the new
/// page appears inside a blob that starts from the tapped point and widens
/// like ink; going back it shrinks toward the same point.
/// On the phone a drag from the left edge goes back, like the
/// iOS gesture.
class SpotPageTransitionsBuilder extends PageTransitionsBuilder {
  const SpotPageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 420);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 300);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final origin = _origins[route] ??= lastTapPosition ?? _noOrigin;
    Widget page = SpotReveal(
      animation: animation,
      origin: identical(origin, _noOrigin) ? null : origin,
      seed: 'page-reveal',
      child: child,
    );
    if (_isPhone && !route.isFirst) page = _EdgeSwipeBack(child: page);
    return page;
  }

  /// The origin point of each page, decided when it opens: closing
  /// must shrink toward the same point, not toward the last tap.
  static final _origins = Expando<Offset>('spotRevealOrigin');
  static const _noOrigin = Offset(-1e9, -1e9);
}

/// The last point tapped on screen, in global coordinates: the blob of the
/// page that tap opens starts from there. Updated by
/// [TapOriginTracker] at the top of the app.
Offset? lastTapPosition;

/// Records where the tap lands, without taking the tap.
class TapOriginTracker extends StatelessWidget {
  final Widget child;

  const TapOriginTracker({super.key, required this.child});

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (e) => lastTapPosition = e.position,
    child: child,
  );
}

/// Shows [child] inside a blob that grows with [animation] from
/// [origin] (global) until it covers everything. Without an origin it starts from the center
/// bottom, where the controls are.
class SpotReveal extends StatefulWidget {
  final Animation<double> animation;
  final Offset? origin;
  final String seed;
  final Widget child;

  const SpotReveal({
    super.key,
    required this.animation,
    required this.origin,
    required this.seed,
    required this.child,
  });

  @override
  State<SpotReveal> createState() => _SpotRevealState();
}

class _SpotRevealState extends State<SpotReveal> {
  /// The clip itself: from its rectangle on screen we work out where
  /// the tapped point falls. During build the page doesn't have a
  /// position yet, at clip time it does.
  final _clipKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(
      parent: widget.animation,
      curve: Curves.easeInOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return AnimatedBuilder(
      animation: curved,
      child: widget.child,
      builder: (context, child) {
        final t = curved.value;
        if (t >= 0.999) return KeyedSubtree(key: _clipKey, child: child!);
        return ClipPath(
          key: _clipKey,
          clipper: _RevealClipper(
            t: t,
            origin: widget.origin,
            seed: widget.seed,
            clipKey: _clipKey,
          ),
          child: child,
        );
      },
    );
  }
}

class _RevealClipper extends CustomClipper<Path> {
  final double t;
  final Offset? origin;
  final String seed;
  final GlobalKey clipKey;

  _RevealClipper({
    required this.t,
    required this.origin,
    required this.seed,
    required this.clipKey,
  });

  @override
  Path getClip(Size size) {
    var o = Offset(size.width / 2, size.height * 0.85);
    final box = clipKey.currentContext?.findRenderObject();
    if (origin != null && box is RenderBox && box.attached) {
      final local = box.globalToLocal(origin!);
      if ((Offset.zero & size).inflate(40).contains(local)) o = local;
    }
    // The radius that suffices to cover the farthest corner, with margin:
    // the blob has indentations, and at the end of the run it must not leave any.
    final far = [
      Offset.zero,
      Offset(size.width, 0),
      Offset(0, size.height),
      Offset(size.width, size.height),
    ].map((c) => (c - o).distance).reduce((a, b) => a > b ? a : b);
    final r = far * 1.35 * t;
    // The blob sways as it grows: it looks like ink spreading,
    // not a circle inflating.
    return spotPath(
      Rect.fromCircle(center: o, radius: r),
      seed,
      wobble: 0.9,
      time: t * 3,
    );
  }

  @override
  bool shouldReclip(_RevealClipper old) => old.t != t || old.origin != origin;
}

/// On the phone, dragging from the left edge to the right goes back.
class _EdgeSwipeBack extends StatefulWidget {
  final Widget child;

  const _EdgeSwipeBack({required this.child});

  @override
  State<_EdgeSwipeBack> createState() => _EdgeSwipeBackState();
}

class _EdgeSwipeBackState extends State<_EdgeSwipeBack> {
  double _dx = 0;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: 22,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragStart: (_) => _dx = 0,
            onHorizontalDragUpdate: (d) => _dx += d.delta.dx,
            onHorizontalDragEnd: (d) {
              if (_dx > 70 || (d.primaryVelocity ?? 0) > 500) {
                lastTapPosition = Offset(
                  0,
                  MediaQuery.sizeOf(context).height / 2,
                );
                Navigator.of(context).maybePop();
              }
            },
          ),
        ),
      ],
    );
  }
}
