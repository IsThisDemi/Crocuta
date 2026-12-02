import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Apple's Liquid Glass, inside a platform view.
///
/// `NSGlassEffectView` su macOS 26, `UIGlassEffect` su iOS 26.
///
/// The open question this answers is whether `NSGlassEffectView` refracts the
/// Flutter content behind it or only the window background: the system glass
/// samples the native view hierarchy, and Flutter draws into its own surface.
/// [fallback] is used wherever the native view is unavailable, so callers can
/// swap the two and compare.
class NativeGlass extends StatelessWidget {
  static const _viewType = 'crocuta/native_glass';

  final double radius;
  final Color? tint;

  /// How much material shows. Lower = more transparent.
  final double opacity;

  /// The system "clear" glass: almost no material, for the lens that
  /// slides under the finger.
  final bool clear;

  /// Capsule corners that follow the height, for a view that changes
  /// size while animating. With this, [radius] doesn't matter.
  final bool capsule;

  /// Drawn instead of the platform view off macOS.
  final Widget fallback;

  const NativeGlass({
    super.key,
    required this.fallback,
    this.radius = 20,
    this.tint,
    this.opacity = 1.0,
    this.clear = false,
    this.capsule = false,
  });

  /// Macchia doesn't use glass: the chrome is solid black and the color comes
  /// from the song. The system glass stays here behind this switch, so it
  /// can be turned back on without rewriting its users; when off, every caller
  /// draws its own [fallback], which is already a solid dark surface.
  static const bool enabled = false;

  static bool get isAvailable {
    if (!enabled) return false;
    if (!Platform.isMacOS && !Platform.isIOS) return false;
    // In widget tests there is no host for platform views: AppKitView
    // fails with MissingPluginException and takes the screen down. Flutter
    // sets this variable when `flutter test` runs.
    if (Platform.environment.containsKey('FLUTTER_TEST')) return false;
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (!isAvailable) return fallback;

    final params = <String, dynamic>{
      'radius': radius,
      'alpha': opacity,
      'clear': clear,
      'capsule': capsule,
      if (tint != null) 'tintArgb': tint!.toARGB32(),
    };

    // IgnorePointer because a platform view takes part in the gesture
    // arena and, being drawn full-surface under the content, it
    // swallowed the tap: on iPhone pressing the now-playing bar no longer
    // opened the player. The glass is a background, not a control, so it
    // must be removed from hit testing entirely: here and, on the native
    // side, with `isUserInteractionEnabled = false`.
    return IgnorePointer(
      child: Platform.isIOS
          ? UiKitView(
              viewType: _viewType,
              creationParams: params,
              creationParamsCodec: const StandardMessageCodec(),
            )
          : AppKitView(
              viewType: _viewType,
              creationParams: params,
              creationParamsCodec: const StandardMessageCodec(),
            ),
    );
  }
}
