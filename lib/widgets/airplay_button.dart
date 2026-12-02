import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/app_theme.dart';
import 'liquid.dart';
import '../dev/readme_shots.dart';

/// The system AirPlay button, dressed like the player's other circles.
///
/// The background is drawn by Flutter, same as the neighbors; on top sits
/// `AVRoutePickerView`, Apple's button, which opens its panel to
/// choose where to play. It changes the whole app's audio output, so
/// libmpv's too, and asks for no authorization.
///
/// iOS and macOS only: elsewhere there's no AirPlay, and the button doesn't appear.
class AirPlayButton extends StatelessWidget {
  final double size;

  /// Without the glass circle: in the player's bottom row the neighbors
  /// are bare icons, and a lone circle stood out.
  final bool bare;

  /// The symbol's color at rest; usually muted white.
  final Color? tint;

  const AirPlayButton({
    super.key,
    this.size = 38,
    this.bare = false,
    this.tint,
  });

  static const _viewType = 'crocuta/route_picker';

  static bool get isAvailable {
    if (!Platform.isIOS && !Platform.isMacOS) return false;
    // In tests nobody hosts the platform view; in the README photos
    // the system view wouldn't be photographed, and the button would come out
    // empty: in both cases the icon is drawn.
    if (readmeShotsEnabled) return false;
    return !Platform.environment.containsKey('FLUTTER_TEST');
  }

  /// Whether the platform has AirPlay. Whoever lays out the button uses it to avoid
  /// leaving an empty space where the button isn't.
  static bool get isSupported => Platform.isIOS || Platform.isMacOS;

  @override
  Widget build(BuildContext context) {
    if (!isSupported) return const SizedBox.shrink();

    final params = <String, dynamic>{
      'tint': (tint ?? Colors.white.withValues(alpha: 0.7)).toARGB32(),
      'activeTint': context.colors.accent.toARGB32(),
    };
    final icon = size * 0.62;

    return Tooltip(
      message: 'AirPlay',
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // The circle, like the neighbors. Without touch: the touch is taken by the
            // system button on top.
            if (!bare)
              IgnorePointer(
                child: GlassCircleIconButton(
                  native: false,
                  size: size,
                  icon: Icons.circle,
                  iconColor: Colors.transparent,
                ),
              ),
            SizedBox.square(
              dimension: icon,
              child: isAvailable
                  ? (Platform.isIOS
                        ? UiKitView(
                            viewType: _viewType,
                            creationParams: params,
                            creationParamsCodec: const StandardMessageCodec(),
                          )
                        : AppKitView(
                            viewType: _viewType,
                            creationParams: params,
                            creationParamsCodec: const StandardMessageCodec(),
                          ))
                  : Icon(
                      Icons.airplay_rounded,
                      size: icon,
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
