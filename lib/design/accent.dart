import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';
import 'app_theme.dart';

/// Turns a raw artwork colour into one that is safe to use in the foreground.
///
/// `dominantColorOf` deliberately biases towards dark, saturated tones,
/// which is right for a blurred backdrop and wrong for an accent that has to
/// sit on text, sliders and icons. This pulls it into a usable band and then
/// refuses it outright if it still would not read.
Color toneMapAccent(Color? raw) {
  if (raw == null) return AppColors.irisBright;

  final hsl = HSLColor.fromColor(raw);

  // A cover without a tint has none to lend: raising the
  // saturation to 0.35 on a grey invents one, and a neutral grey
  // came out dusty pink. A light grey is returned, which says
  // "this cover has no colour" instead of the brand purple, which says
  // "random colour".
  if (hsl.saturation < 0.15) return _neutralAccent;

  final mapped = hsl
      .withSaturation(hsl.saturation.clamp(0.35, 0.85))
      .withLightness(hsl.lightness.clamp(0.55, 0.72));

  // Lighten, do not discard. At the same HSL lightness a blue has a
  // much lower relative luminance than a red (0.0722 versus
  // 0.2126), so it did not reach 4.5:1 and got thrown away: a
  // blue cover ended up on the brand purple despite having a
  // perfectly usable tint. Raising the lightness always raises the contrast.
  var out = mapped;
  while (_contrast(out.toColor(), AppColors.ink800) < 4.5 &&
      out.lightness < 0.92) {
    out = out.withLightness((out.lightness + 0.03).clamp(0.0, 0.92));
  }

  return _contrast(out.toColor(), AppColors.ink800) >= 4.5
      ? out.toColor()
      : _neutralAccent;
}

/// The accent for a cover that has no colour.
const _neutralAccent = Color(0xFFD5D5DE);

double _luminance(Color c) {
  double channel(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();

  // Color.r/g/b are already 0-1 in the current Flutter API.
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

/// The contrast of a colour against the app's canvas. Exposed for tests:
/// it is the invariant the tone mapping must guarantee.
double contrastOnCanvas(Color c) => _contrast(c, AppColors.ink800);

/// WCAG contrast ratio between two opaque colours.
double _contrast(Color a, Color b) {
  final la = _luminance(a), lb = _luminance(b);
  final hi = math.max(la, lb), lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

/// The accent for a specific piece of artwork.
final artworkAccentProvider = FutureProvider.autoDispose.family<Color, String>((
  ref,
  url,
) async {
  if (url.isEmpty) return AppColors.irisBright;
  final raw = await ref.watch(vividColorProvider(url).future);
  return toneMapAccent(raw);
});

/// Re-themes its subtree around the colour of [artworkUrl].
///
/// Apple Music lets an artist or album page take its colour from its own
/// image rather than from whatever happens to be playing, so this is scoped
/// per page instead of being global. It sits below `MaterialApp`: putting it
/// above would rebuild every route on each track change.
class AccentScope extends ConsumerStatefulWidget {
  final String? artworkUrl;
  final Widget child;

  /// An accent decided by the caller, in place of the cover's:
  /// it serves collections that do not have a real cover.
  final Color? color;

  const AccentScope({
    super.key,
    required this.artworkUrl,
    required this.child,
    this.color,
  });

  @override
  ConsumerState<AccentScope> createState() => _AccentScopeState();
}

class _AccentScopeState extends ConsumerState<AccentScope> {
  /// The last real colour. While the new cover is being read it stays on
  /// that one: falling back to the brand purple made the whole app flash
  /// purple at every track change.
  Color? _last;

  @override
  Widget build(BuildContext context) {
    final url = widget.artworkUrl;
    final Color? found = widget.color != null
        ? widget.color!
        : (url == null || url.isEmpty)
        ? null
        : ref.watch(artworkAccentProvider(url)).valueOrNull;
    if (found != null) _last = found;
    // Before having one (a page just opened): that of whoever is
    // underneath, the colour of the track being played; purple only if there is
    // nothing else.
    final accent =
        _last ??
        Theme.of(context).extension<AppColorsExt>()?.accent ??
        AppColors.irisBright;
    final child = widget.child;

    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: accent),
      duration: AppMotion.slow,
      curve: AppMotion.standard,
      builder: (context, value, child) {
        final c = value ?? accent;
        // The whole theme is rebuilt instead of patching colorScheme.
        // Sub-themes like filledButtonTheme carry the colour baked
        // in: with copyWith alone the buttons stayed the starting purple
        // while the rest of the page turned to the cover's colour,
        // leaving two different accents on the same screen.
        return Theme(
          data: buildAppTheme(accent: c),
          child: child!,
        );
      },
      child: child,
    );
  }
}
