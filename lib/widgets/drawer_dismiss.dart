import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../design/motion.dart';

/// The now-playing screen as a drawer: pulling it down closes it.
///
/// Like Apple Music: from the handle at the top it always drags; from the
/// content only when it has already reached the top, and from there a finger
/// that keeps going down no longer scrolls the list but detaches the drawer.
/// On release, it goes back up — unless it went down far enough, or was
/// flung hard enough, and then it closes.
///
/// Phones only: a screen isn't dragged with a mouse. On desktop
/// the little bar at the top is clicked, and Esc closes.
class DrawerDismiss extends StatefulWidget {
  final Widget child;

  /// Normally decided by the platform; tests force it.
  final bool? enabled;

  const DrawerDismiss({super.key, required this.child, this.enabled});

  static bool get _isPhone => Platform.isIOS || Platform.isAndroid;

  /// The scroll physics inside the drawer.
  ///
  /// At the top it stops instead of bouncing: the bounce would eat exactly
  /// the gesture that must detach the drawer. At the bottom it bounces as before.
  /// And while the drawer is pulled down, the list doesn't move: a finger
  /// going back up must first bring the drawer up, then scroll.
  static ScrollPhysics physicsOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_DrawerScope>();
    if (scope == null) return const BouncingScrollPhysics();
    return _TopClampedPhysics(pulled: scope.state._isPulled);
  }

  @override
  State<DrawerDismiss> createState() => _DrawerDismissState();
}

/// The handle: from here the drawer drags even when the list isn't at the top.
class DrawerHandle extends StatelessWidget {
  final Widget child;

  const DrawerHandle({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<_DrawerScope>();
    if (scope == null) return child;
    // Listener and not GestureDetector: it doesn't enter the gesture arena, so
    // the bar's buttons keep receiving their taps.
    return Listener(
      onPointerDown: (_) => scope.state._fromHandle = true,
      child: child,
    );
  }
}

class _DrawerScope extends InheritedWidget {
  final _DrawerDismissState state;

  const _DrawerScope({required this.state, required super.child});

  @override
  bool updateShouldNotify(_DrawerScope old) => false;
}

class _DrawerDismissState extends State<DrawerDismiss>
    with SingleTickerProviderStateMixin {
  /// Past this descent, releasing closes.
  static const _dismissDistance = 140.0;

  /// Or with a downward fling at least this fast, even if short.
  static const _dismissVelocity = 700.0;

  double _offset = 0;

  /// Where the inner list is. At zero, pulling down detaches the drawer.
  double _pixels = 0;

  bool _fromHandle = false;
  bool _closing = false;

  /// The drag hasn't started yet: we wait for the finger to have
  /// moved enough, and vertically, so as not to mistake a tap or a
  /// sideways gesture (the progress bar) for a close.
  Offset _pending = Offset.zero;

  VelocityTracker _velocity = VelocityTracker.withKind(PointerDeviceKind.touch);

  /// Created in initState and not lazy. Lazy, with the drawer off — on Mac
  /// and in tests — nobody ever touched it, and the first access ended up in
  /// dispose: an AnimationController born on an already deactivated element,
  /// which on closing the player triggered an assertion.
  late final AnimationController _settle;

  ModalRoute<Object?>? _route;

  bool get _enabled => widget.enabled ?? DrawerDismiss._isPhone;

  bool _isPulled() => _offset > 0;

  @override
  void initState() {
    super.initState();
    _settle = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        setState(() => _offset = math.max(0, _settle.value));
        _reportDrag();
      });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    _settle.dispose();
    sheetDragFraction.value = 0;
    super.dispose();
  }

  /// Shows or hides the app under the drawer.
  ///
  /// At rest the route stays opaque: the shell below is off stage, and with
  /// it its system glass — which would otherwise stay composited
  /// under the player the whole time it's open. Only while it's
  /// dragged does it become transparent, so going down shows what's underneath.
  ///
  /// It's the same swap Flutter does by itself during a route's
  /// transitions: here dragging counts as a transition in progress.
  void _showUnderlay(bool visible) {
    final route = _route;
    if (route == null || route.overlayEntries.isEmpty) return;
    // In the middle of a real transition the route already takes care of it.
    if (!(route.animation?.isCompleted ?? false)) return;
    route.overlayEntries.first.opaque = visible ? false : route.opaque;
  }

  void _setOffset(double value) {
    final wasPulled = _offset > 0;
    setState(() => _offset = math.max(0, value));
    _reportDrag();
    if (!wasPulled && _offset > 0) _showUnderlay(true);
  }

  /// How far down it is, for the app below coming forward as it descends.
  void _reportDrag() {
    final height = MediaQuery.sizeOf(context).height;
    sheetDragFraction.value = height <= 0
        ? 0
        : (_offset / height).clamp(0.0, 1.0);
  }

  void _down(PointerDownEvent e) {
    if (_closing) return;
    _settle.stop();
    _pending = Offset.zero;
    _velocity = VelocityTracker.withKind(e.kind)
      ..addPosition(e.timeStamp, e.position);
  }

  void _move(PointerMoveEvent e) {
    if (_closing) return;
    _velocity.addPosition(e.timeStamp, e.position);
    final dy = e.delta.dy;

    if (_offset > 0) {
      _setOffset(_offset + dy);
      return;
    }

    final canPull = _fromHandle || _pixels <= 0;
    if (!canPull) {
      _pending = Offset.zero;
      return;
    }
    _pending += e.delta;
    final vertical =
        _pending.dy > kTouchSlop && _pending.dy > _pending.dx.abs();
    if (vertical) _setOffset(_pending.dy - kTouchSlop);
  }

  void _up(PointerEvent e) {
    _fromHandle = false;
    _pending = Offset.zero;
    if (_closing || _offset <= 0) return;

    final v = _velocity.getVelocity().pixelsPerSecond.dy;
    final height = MediaQuery.sizeOf(context).height;
    _settle.value = _offset;

    // A spring starting with the finger's velocity, like iOS: before
    // it was a fixed 220 or 280 ms whatever the gesture, and that's what
    // felt wooden.
    if (_offset > _dismissDistance || v > _dismissVelocity) {
      _closing = true;
      // It brings itself down and only then closes the route: its
      // exit animation would start from the top, and the player would go back
      // up for an instant before going down.
      _settle
          .animateWith(
            SpringSimulation(
              AppSprings.drag,
              _offset,
              height,
              math.max(v, 800),
            ),
          )
          .whenComplete(() {
            if (mounted) Navigator.of(context).maybePop();
          });
    } else {
      _settle
          .animateWith(SpringSimulation(AppSprings.drag, _offset, 0, v))
          .whenComplete(() {
            // The spring settles a whisker from zero, not on zero.
            if (!mounted || _closing || _offset > 1) return;
            setState(() => _offset = 0);
            _reportDrag();
            _showUnderlay(false);
          });
    }
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth == 0 && n.metrics.axis == Axis.vertical) {
      _pixels = n.metrics.pixels - n.metrics.minScrollExtent;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (!_enabled) return widget.child;

    // The corners round while it descends, and only then: at rest the
    // player is a screen, not a card. The structure stays the same
    // even at zero — changing it would tear down the content, and with it the
    // list's position.
    final radius = math.min(_offset / 5, 28.0);

    return _DrawerScope(
      state: this,
      child: Listener(
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          // Closing by dragging, the cover doesn't fly toward the
          // mini player: by then it's already off screen, at the bottom, and
          // we'd see it rise from the bottom. The player went down, and that's it.
          child: HeroMode(
            enabled: !_closing,
            child: Transform.translate(
              offset: Offset(0, _offset),
              child: ClipRRect(
                clipBehavior: _offset > 0 ? Clip.antiAlias : Clip.none,
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(radius),
                ),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bounces at the bottom but not at the top, and stays still while the drawer is
/// pulled down.
class _TopClampedPhysics extends BouncingScrollPhysics {
  final bool Function() pulled;

  const _TopClampedPhysics({required this.pulled, super.parent});

  @override
  _TopClampedPhysics applyTo(ScrollPhysics? ancestor) =>
      _TopClampedPhysics(pulled: pulled, parent: buildParent(ancestor));

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) =>
      pulled() ? 0 : super.applyPhysicsToUserOffset(position, offset);

  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    // At the top like ClampingScrollPhysics: no bounce, so the finger
    // that keeps going down is free to detach the drawer.
    if (value < position.pixels &&
        position.pixels <= position.minScrollExtent) {
      return value - position.pixels;
    }
    if (value < position.minScrollExtent &&
        position.minScrollExtent < position.pixels) {
      return value - position.minScrollExtent;
    }
    return super.applyBoundaryConditions(position, value);
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) => pulled() ? null : super.createBallisticSimulation(position, velocity);
}
